"""HTTP client probe. Run only in tools/with-postgres's disposable cluster."""
import csv
import http.client
import io
import json
import os
import secrets
import subprocess
import sys
import time

if not os.environ["PGDATA"].startswith("/tmp/borm-pg."):
    raise RuntimeError("requires a disposable PostgreSQL cluster")
subprocess.run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1"], check=True, text=True, input=r"""
CREATE ROLE bf_reader;
CREATE TABLE bf_export (id int primary key, tenant text, label text);
INSERT INTO bf_export SELECT i, 'alpha', E'a,"b"\n雪' FROM generate_series(1, 257) i;
INSERT INTO bf_export VALUES (258, 'beta', 'excluded');
ALTER TABLE bf_export ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant ON bf_export USING (tenant = current_setting('bf.tenant'));
GRANT SELECT ON bf_export TO bf_reader;
""")
token = secrets.token_hex(24)
server = subprocess.Popen(["./export"], stdout=subprocess.PIPE, text=True,
                          env=dict(os.environ, BF_EXPORT_TOKEN=token))
try:
    port = int(server.stdout.readline())

    def get(path, auth=True, method="GET"):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
        conn.request(method, path, headers={"Authorization": "Bearer " + token} if auth else {})
        return conn.getresponse()

    for path, auth, method, status in [("/rows", False, "GET", 403), ("/other", True, "GET", 404),
                                      ("/rows", True, "POST", 405)]:
        with get(path, auth, method) as r:
            assert r.status == status, r.status
    with get("/empty") as r:
        assert r.status == 200 and r.chunked and r.read() == b""
    expected = [{"id": i, "label": 'a,"b"\n雪'} for i in range(1, 258)]
    with get("/rows") as r:
        assert r.status == 200 and r.chunked and r.getheader("Content-Type") == "application/x-ndjson"
        assert [json.loads(line) for line in r] == expected
    with get("/csv") as r:
        assert r.status == 200 and r.chunked and r.getheader("Content-Type").startswith("text/csv")
        assert list(csv.reader(io.StringIO(r.read().decode()))) == [["id", "label"]] + [
            [str(row["id"]), row["label"]] for row in expected]
    start = time.monotonic()
    with get("/timeout") as r:
        assert r.status == 500 and r.read() == b""
    assert time.monotonic() - start < 1.5
    with get("/late") as r:
        assert r.status == 200 and json.loads(r.readline()) == {"v": 0}
        try:
            r.read()
        except http.client.IncompleteRead:
            pass
        else:
            raise AssertionError("late SQL error advertised as complete")
    start = time.monotonic()
    with get("/large") as r:
        assert len(json.loads(r.readline())["label"]) == 32768
        first = time.monotonic() - start
        time.sleep(0.15)
        assert json.loads(r.readline())["n"] == 2
    # The serial listener can only answer once it releases the aborted stream.
    with get("/empty") as r:
        assert r.status == 200 and r.read() == b""
    if "--bench" in sys.argv:
        start = time.monotonic()
        with get("/large") as r:
            assert r.status == 200 and r.chunked
            total = 0
            for i, line in enumerate(r, 1):
                if i == 1:
                    first_full = time.monotonic() - start
                total += len(line)
                row = json.loads(line)
                assert row["n"] == i and len(row["label"]) == 32768
            elapsed = time.monotonic() - start
            assert i == 4096
            print(f"rows={i} bytes={total} first_ms={first_full*1000:.2f} elapsed_ms={elapsed*1000:.2f}")
    reports = [server.stdout.readline() for _ in range(10)]
    assert reports[3].startswith("complete bytes=0 ")
    assert reports[8].startswith("failed cancelled=true "), reports
    print(f"HTTP export passed; first 32 KiB row in {first*1000:.1f} ms; slow reader and disconnect recovered")
finally:
    server.terminate()
    server.wait(timeout=5)
