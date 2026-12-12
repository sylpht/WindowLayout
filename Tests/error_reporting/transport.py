import contextlib
import http.server
import json
import subprocess
import sys
import tempfile
import threading
from pathlib import Path
import uuid


@contextlib.contextmanager
def endpoint(responses):
    requests = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            body = self.rfile.read(int(self.headers["Content-Length"]))
            requests.append(json.loads(body))
            status, location = responses.pop(0) if responses else (204, None)
            self.send_response(status)
            if location:
                self.send_header("Location", location)
            self.end_headers()

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    try:
        yield "http://127.0.0.1:{}/v1/errors".format(server.server_address[1]), requests
    finally:
        server.shutdown()
        server.server_close()
        worker.join()


def run(mode, url, suite=None):
    name = suite or "com.windowlayout.tests.reporting." + str(uuid.uuid4())
    subprocess.run([sys.argv[1], mode, url, name], check=True, timeout=10)
    return name


with endpoint([]) as (url, requests):
    run("off", url)
    assert requests == [], requests
    run("cancel", url)
    assert requests == [], requests
    run("invalid", url)
    assert requests == [], requests
print("PASS disabled, cancelled and invalid configurations produce no requests")

with endpoint([(503, None), (204, None)]) as (url, requests):
    previous = run("send", url)
    assert len(requests) == 2 and requests[0] == requests[1], requests
    report = requests[0]
    assert set(report) == {"schema", "id", "appVersion", "build", "osVersion", "errors"}
    assert report["schema"] == 1 and uuid.UUID(report["id"]).version == 4
    assert (report["appVersion"], report["build"], report["osVersion"]) == ("1.1.3", "10", "27.2.1")
    assert report["errors"] == {"accessibility_denied": 2, "update_failed": 1}
print("PASS temporary error retries exactly the same minimal batch")

with endpoint([]) as (url, requests):
    run("off", url, previous)
    assert requests == [], requests
print("PASS consent does not follow the app to a different destination")

with endpoint([]) as (redirect, redirected):
    with endpoint([(307, redirect)]) as (url, requests):
        run("send", url)
        assert len(requests) == 1, requests
    assert redirected == [], redirected
print("PASS redirects cannot relay the report to another address")

with endpoint([]) as (url, requests):
    previous = run("unclean", url)
    run("restart", url, previous)
    assert len(requests) == 1 and requests[0]["errors"] == {"unexpected_exit": 1}, requests
    run("restart", url, previous)
    assert len(requests) == 1, requests
print("PASS an unclean previous session is reported once after the next launch")

# Exercise the actual receiver as well as the controlled failures above.
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "error_reports"))
from receiver import Receiver, Store

with tempfile.TemporaryDirectory() as directory:
    store = Store(Path(directory) / "reports.sqlite3")
    with Receiver(("127.0.0.1", 0), store) as server:
        serving = threading.Thread(target=server.serve_forever, daemon=True)
        serving.start()
        try:
            url = "http://127.0.0.1:{}/v1/errors".format(server.server_address[1])
            run("off", url)
            assert store.summary() == []
            run("send", url)
            rows = store.summary()
            assert {row["code"]: row["count"] for row in rows} == {
                "accessibility_denied": 2,
                "update_failed": 1,
            }, rows
            assert all((r["build"], r["osVersion"]) == ("10", "27.2.1") for r in rows)
        finally:
            server.shutdown()
            serving.join()
print("PASS Swift client opt-in reaches the actual SQLite summary")
