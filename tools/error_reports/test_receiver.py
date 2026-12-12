import contextlib
import http.client
import io
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import threading
import unittest
import uuid

from receiver import MAX_BYTES, RateLimit, Receiver, Store, parse_report


def report(**changes):
    return {
        "schema": 1,
        "id": str(uuid.uuid4()),
        "appVersion": "1.1.3-rc.4",
        "build": "8",
        "osVersion": "27.2.1",
        "errors": {"save_ax_failed": 2, "update_failed": 1},
        **changes,
    }


class ValidationTests(unittest.TestCase):
    def test_strict_schema_rejects_extra_keys_and_invalid_values(self):
        for changes in (
            {"schema": True}, {"schema": 2}, {"windowTitle": "sentinel"},
            {"id": "f739f47e-c9da-1000-8000-000000000000"}, {"build": 8}, {"build": "0"},
            {"appVersion": "1.1.3 🚫"}, {"osVersion": "27.2"}, {"errors": {}},
            {"errors": {"path /Users/example": 1}}, {"errors": {"sync_failed": True}},
            {"errors": {"sync_failed": 1.0}}, {"errors": {"sync_failed": 65536}},
            {"errors": {"sync_failed": 0}},
        ):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                parse_report(json.dumps(report(**changes)).encode())

    def test_duplicate_keys_and_invalid_encoding_rejected(self):
        for body in (b'{"schema":1,"schema":1}', b'{"id":"\xff"}', b" " * (MAX_BYTES + 1)):
            with self.subTest(body=body[:40]), self.assertRaises(ValueError):
                parse_report(body)


class StoreTests(unittest.TestCase):
    def test_retention_prunes_counters_and_ids_even_without_a_new_report(self):
        with tempfile.TemporaryDirectory() as directory:
            day = [40]
            file = Path(directory) / "reports.sqlite3"
            store = Store(file, now=lambda: day[0] * 86400)
            first = parse_report(json.dumps(report()).encode())
            self.assertTrue(store.accept(first))
            day[0] = 69
            self.assertEqual(sum(row["count"] for row in store.summary()), 3)
            day[0] = 70
            self.assertEqual(store.summary(), [])
            with contextlib.closing(sqlite3.connect(file)) as connection:
                self.assertEqual(connection.execute("SELECT COUNT(*) FROM seen").fetchone()[0], 0)
            self.assertEqual(file.stat().st_mode & 0o077, 0)


class HTTPTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.db = Path(self.temporary.name) / "reports.sqlite3"
        self.store = Store(self.db, max_batches=2)
        self.server = Receiver(("127.0.0.1", 0), self.store)
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02})
        self.thread.start()
        self.addCleanup(self.close_server)

    def close_server(self):
        self.server.shutdown()
        self.thread.join()
        self.server.server_close()

    def post(self, body, path="/v1/errors", *, content_type="application/json"):
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=2)
        try:
            body = json.dumps(body).encode() if isinstance(body, dict) else body
            connection.request("POST", path, body, {"Content-Type": content_type})
            response = connection.getresponse()
            response.read()
            return response.status
        finally:
            connection.close()

    def test_idempotency_and_summary_via_cli(self):
        first = report()
        second = report(build="9", osVersion="26.2.0", errors={"sync_failed": 3})
        with contextlib.redirect_stderr(io.StringIO()) as captured:
            self.assertEqual(self.post(first), 204)
            self.assertEqual(self.post(first), 204)
            self.assertEqual(self.post(second), 204)
            self.assertEqual(self.post(report()), 503)
            self.assertEqual(self.post(first), 204)
        self.assertEqual(captured.getvalue(), "")
        receiver = Path(__file__).with_name("receiver.py")
        summary = json.loads(subprocess.check_output([
            sys.executable, "-B", str(receiver), "summary", "--db", str(self.db)
        ]))
        self.assertEqual([(x["build"], x["osVersion"], x["code"], x["count"]) for x in summary], [
            ("8", "27.2.1", "save_ax_failed", 2), ("8", "27.2.1", "update_failed", 1),
            ("9", "26.2.0", "sync_failed", 3),
        ])
        with contextlib.closing(sqlite3.connect(self.db)) as connection:
            columns = [row[1] for row in connection.execute("PRAGMA table_info(seen)")]
            self.assertEqual(columns, ["id", "day"])
            self.assertEqual(connection.execute("SELECT count(*) FROM seen").fetchone()[0], 2)

    def test_http_rejects_invalid_payload_type_size_and_path(self):
        self.assertEqual(self.post(report(log="private")), 400)
        self.assertEqual(self.post(report(), path="/v1/errors?unexpected=1"), 404)
        self.assertEqual(self.post(report(), content_type="text/plain"), 415)
        self.assertEqual(self.post(b"x" * (MAX_BYTES + 1)), 413)
        self.assertEqual(self.store.summary(), [])

    def test_global_rate_limit_applies_without_client_identity(self):
        self.server.limiter = RateLimit(burst=1, per_second=0)
        self.assertEqual(self.post(report()), 204)
        self.assertEqual(self.post(report()), 429)

    def test_concurrent_retries_count_once(self):
        payload = report()
        responses = []
        clients = [threading.Thread(target=lambda: responses.append(self.post(payload))) for _ in range(4)]
        for client in clients:
            client.start()
        for client in clients:
            client.join()
        self.assertEqual(responses, [204] * 4)
        self.assertEqual(sum(row["count"] for row in self.store.summary()), 3)


if __name__ == "__main__":
    unittest.main()
