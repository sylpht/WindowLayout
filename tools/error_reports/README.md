# WindowLayout error report receiver

This local tool accepts opt-in error counts. It uses Python 3.9+ and its standard library on macOS or Linux. It does not change any client settings.

```sh
python3 tools/error_reports/receiver.py serve --db /tmp/windowlayout-reports/reports.sqlite3
```

The server listens on `127.0.0.1:8765` by default. Point a local test client to `http://127.0.0.1:8765/v1/errors`. For a remote installation, keep the receiver private behind an HTTPS reverse proxy. The proxy should accept only `POST /v1/errors`, limit request bodies to 4096 bytes, enforce request timeouts and disable access and request-body logging on this route. Use a private database directory. The receiver has no remote summary endpoint.

A request has `Content-Type: application/json` and exactly these fields:

```json
{
  "schema": 1,
  "id": "26127961-77cb-48c2-8fa2-3c8b004526b2",
  "appVersion": "1.1.3",
  "build": "8",
  "osVersion": "27.2.1",
  "errors": { "save_ax_failed": 2, "update_failed": 1 }
}
```

Use a fresh random UUID for each batch and reuse that UUID when retrying the same batch. Accepted batches and retained retries return `204`. Only approved error codes and integer counts from 1 to 65,535 are accepted. Reports with extra fields are rejected. `429` signals temporary rate limiting. `503` signals that the database is unavailable or at capacity.

SQLite stores daily totals by app version, build, macOS version and error code. The deduplication table contains only batch UUIDs and the day they were accepted. The receiver emits no access logs and stores no IP addresses, machine IDs, per-report counter payloads or window information. UUIDs and aggregates are kept for at most 30 UTC calendar days while the service runs. If the service is offline, the next startup or summary prunes older records. The default capacity is 20,000 unique batches across that window. A whole-server limit of four requests per second, with a burst of 20, avoids keeping address-based rate-limit records.

```sh
python3 tools/error_reports/receiver.py summary --db /tmp/windowlayout-reports/reports.sqlite3
python3 -B -m unittest discover -s tools/error_reports -v
```

Summary counts are the totals in submitted reports. They cannot establish the number of people affected, and a public receiver cannot verify that an anonymous report came from an authentic install.
