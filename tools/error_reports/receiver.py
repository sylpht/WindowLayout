#!/usr/bin/env python3
"""Small local receiver for WindowLayout's opt-in error counts."""

from __future__ import annotations

import argparse
from contextlib import closing
import http.server
import json
import os
from pathlib import Path
import re
import sqlite3
import stat
import sys
import threading
import time
import uuid


ERRORS = frozenset({
    "accessibility_denied", "save_no_windows", "save_ax_failed",
    "restore_incomplete", "restore_ax_failed", "profile_read_failed",
    "profile_write_failed", "sync_failed", "hotkey_failed", "update_failed",
    "unexpected_exit",
})

FIELDS = frozenset({"schema", "id", "appVersion", "build", "osVersion", "errors"})
MAX_BYTES = 4096
DEFAULT_RETENTION_DAYS = 30
DEFAULT_MAX_BATCHES = 20_000
PARSER_VERSION = re.compile(
    r"(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]{0,3})){2}"
    r"(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"
)
PARSER_BUILD = re.compile(r"[0-9]{1,9}")
PARSER_OS = re.compile(r"(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]{0,3})){2}")
PARSER_UUID = re.compile(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")


def unique_object(items: list[tuple[str, object]]) -> dict[str, object]:
    result: dict[str, object] = {}
    for key, value in items:
        if key in result:
            raise ValueError("duplicate key")
        result[key] = value
    return result


def parse_report(body: bytes) -> tuple[bytes, str, str, str, dict[str, int]]:
    if not 0 < len(body) <= MAX_BYTES:
        raise ValueError("invalid body size")
    report = json.loads(body.decode("utf-8"), object_pairs_hook=unique_object)
    if type(report) is not dict or report.keys() != FIELDS:
        raise ValueError("unexpected fields")
    if type(report["schema"]) is not int or report["schema"] != 1:
        raise ValueError("unsupported schema")

    identifier = report["id"]
    if not isinstance(identifier, str) or not PARSER_UUID.fullmatch(identifier):
        raise ValueError("invalid UUID")
    batch_id = uuid.UUID(identifier)
    if batch_id.version != 4 or batch_id.variant != uuid.RFC_4122:
        raise ValueError("expected random UUID")

    version, build, os_version = report["appVersion"], report["build"], report["osVersion"]
    if not isinstance(version, str) or len(version) > 40 or not PARSER_VERSION.fullmatch(version):
        raise ValueError("invalid app version")
    if not isinstance(build, str) or not PARSER_BUILD.fullmatch(build) or int(build) < 1:
        raise ValueError("invalid build")
    if not isinstance(os_version, str) or not PARSER_OS.fullmatch(os_version):
        raise ValueError("invalid OS version")

    errors = report["errors"]
    if not isinstance(errors, dict) or not errors or not errors.keys() <= ERRORS:
        raise ValueError("unknown or missing error category")
    if not all(type(count) is int and 1 <= count <= 65535 for count in errors.values()):
        raise ValueError("invalid count")
    return batch_id.bytes, version, str(int(build)), os_version, errors


class Store:
    def __init__(self, path: Path, *, retention_days=DEFAULT_RETENTION_DAYS,
                 max_batches=DEFAULT_MAX_BATCHES, now=time.time):
        self.path = path
        self.retention_days = retention_days
        self.max_batches = max_batches
        self.now = now
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        # SQLite must never create this file with a more permissive umask.
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "rb") as handle:
            info = os.fstat(handle.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise ValueError("database must be a private regular file owned by this user")

        with closing(self.connect()) as connection:
            connection.executescript("""
                CREATE TABLE IF NOT EXISTS seen (
                    id BLOB PRIMARY KEY, day INTEGER NOT NULL
                ) WITHOUT ROWID;
                CREATE INDEX IF NOT EXISTS seen_day ON seen(day);
                CREATE TABLE IF NOT EXISTS totals (
                    day INTEGER NOT NULL, version TEXT NOT NULL, build TEXT NOT NULL,
                    os TEXT NOT NULL, code TEXT NOT NULL, count INTEGER NOT NULL,
                    PRIMARY KEY (day, version, build, os, code)
                ) WITHOUT ROWID;
            """)

    def connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self.path, timeout=3)
        connection.execute("PRAGMA secure_delete = ON")
        return connection

    def day(self) -> int:
        return int(self.now() // 86400)

    def prune(self, connection: sqlite3.Connection, day: int) -> None:
        first_day = day - self.retention_days + 1
        connection.execute("DELETE FROM seen WHERE day < ?", (first_day,))
        connection.execute("DELETE FROM totals WHERE day < ?", (first_day,))

    def maintain(self) -> None:
        with closing(self.connect()) as connection, connection:
            self.prune(connection, self.day())

    def accept(self, report: tuple[bytes, str, str, str, dict[str, int]]) -> bool:
        batch_id, version, build, os_version, errors = report
        day = self.day()
        with closing(self.connect()) as connection, connection:
            connection.execute("BEGIN IMMEDIATE")
            self.prune(connection, day)
            if connection.execute("SELECT 1 FROM seen WHERE id = ?", (batch_id,)).fetchone():
                return True
            if connection.execute("SELECT count(*) FROM seen").fetchone()[0] >= self.max_batches:
                return False
            connection.execute("INSERT INTO seen (id, day) VALUES (?, ?)", (batch_id, day))
            connection.executemany("""
                INSERT INTO totals (day, version, build, os, code, count) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT (day, version, build, os, code) DO UPDATE SET count = count + excluded.count
            """, ((day, version, build, os_version, code, count) for code, count in errors.items()))
        return True

    def summary(self) -> list[dict[str, object]]:
        with closing(self.connect()) as connection, connection:
            self.prune(connection, self.day())
            batches = connection.execute("""
                SELECT version, build, os, code, SUM(count)
                FROM totals GROUP BY version, build, os, code
                ORDER BY CAST(build AS INTEGER), version, os, code
            """).fetchall()
        return [dict(zip(("appVersion", "build", "osVersion", "code", "count"), row)) for row in batches]


class RateLimit:
    def __init__(self, *, burst=20, per_second=4):
        self.lock = threading.Lock()
        self.maximum = burst
        self.tokens = float(burst)
        self.rate = per_second
        self.checked = time.monotonic()

    def accept(self) -> bool:
        with self.lock:
            now = time.monotonic()
            self.tokens = min(self.maximum, self.tokens + (now - self.checked) * self.rate)
            self.checked = now
            if self.tokens < 1:
                return False
            self.tokens -= 1
            return True


class Receiver(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address: tuple[str, int], store: Store):
        self.store = store
        self.limiter = RateLimit()
        self.workers = threading.BoundedSemaphore(8)
        self.last_pruned = store.day()
        self.store.maintain()
        super().__init__(address, Handler)

    def get_request(self):
        connection, address = super().get_request()
        connection.settimeout(5)
        return connection, address

    def process_request(self, request, client_address):
        if not self.workers.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.workers.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.workers.release()

    def service_actions(self):
        day = self.store.day()
        if self.last_pruned != day:
            try:
                self.store.maintain()
            except sqlite3.Error:
                # A following valid request or summary will also prune.
                return
            self.last_pruned = day

    def handle_error(self, request, client_address):
        # Suppress the default traceback, which includes network addresses.
        pass


class Handler(http.server.BaseHTTPRequestHandler):
    server: Receiver
    server_version = "WindowLayoutErrorReceiver"
    sys_version = ""

    def log_message(self, *args):
        # BaseHTTPRequestHandler normally writes an access log with client IPs.
        pass

    def respond(self, status: int) -> None:
        self.send_response(status)
        self.send_header("Connection", "close")
        self.send_header("Cache-Control", "no-store")
        if status != 204:
            self.send_header("Content-Length", "0")
        if status in (429, 503):
            self.send_header("Retry-After", "60")
        self.end_headers()
        self.close_connection = True

    def read_body(self, length: int) -> bytes:
        body = bytearray()
        deadline = time.monotonic() + 5
        while len(body) < length:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError
            self.connection.settimeout(remaining)
            chunk = self.rfile.read1(length - len(body))
            if not chunk:
                raise ValueError("incomplete request")
            body.extend(chunk)
        return bytes(body)

    def do_POST(self):
        if self.path != "/v1/errors":
            return self.respond(404)
        if not self.server.limiter.accept():
            return self.respond(429)
        if self.headers.get_all("Transfer-Encoding"):
            return self.respond(400)
        lengths = self.headers.get_all("Content-Length", [])
        if not lengths:
            return self.respond(411)
        if len(lengths) != 1 or not re.fullmatch(r"[0-9]+", lengths[0]):
            return self.respond(400)
        if len(lengths[0]) > 4 or int(lengths[0]) > MAX_BYTES:
            return self.respond(413)
        if len(self.headers.get_all("Content-Type", [])) != 1 or self.headers.get_content_type() != "application/json":
            return self.respond(415)
        try:
            report = parse_report(self.read_body(int(lengths[0])))
        except TimeoutError:
            return self.respond(408)
        except (ValueError, RecursionError):
            return self.respond(400)
        try:
            accepted = self.server.store.accept(report)
        except sqlite3.Error:
            return self.respond(503)
        self.respond(204 if accepted else 503)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="action", required=True)
    serve = subparsers.add_parser("serve", help="run the HTTP receiver")
    summary = subparsers.add_parser("summary", help="show retained error counts as local JSON")
    for command in (serve, summary):
        command.add_argument("--db", required=True, type=Path, help="path to a private SQLite file")
        command.add_argument("--retention-days", type=int, default=DEFAULT_RETENTION_DAYS)
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8765)
    serve.add_argument("--max-batches", type=int, default=DEFAULT_MAX_BATCHES)
    options = parser.parse_args()
    if not 1 <= options.retention_days <= 30:
        parser.error("--retention-days must be between 1 and 30")
    if options.action == "serve" and (
        not 1 <= options.max_batches <= 50_000 or not 1 <= options.port <= 65535
    ):
        parser.error("--max-batches must be between 1 and 50000 and --port between 1 and 65535")
    try:
        store = Store(options.db, retention_days=options.retention_days,
                      max_batches=getattr(options, "max_batches", DEFAULT_MAX_BATCHES))
        if options.action == "summary":
            print(json.dumps(store.summary(), indent=2))
        else:
            with Receiver((options.host, options.port), store) as receiver:
                print(f"Listening on {receiver.server_address[0]}:{receiver.server_address[1]}", flush=True)
                receiver.serve_forever()
    except KeyboardInterrupt:
        pass
    except (OSError, sqlite3.Error, ValueError):
        print("Could not open the receiver or its database. Check the configured path and port.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
