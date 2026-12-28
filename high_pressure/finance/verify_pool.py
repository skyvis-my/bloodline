"""Exercise a single shared pool through the loopback HTTP test executable."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import http.client
import os
import socket
import subprocess
import sys
import time

PSQL = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"]


def query(sql):
    return subprocess.check_output(PSQL + ["-c", sql], text=True, timeout=5).strip()


def call(port, path, method="POST", fixture="yes"):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=6)
    try:
        conn.request(method, path, headers={"X-Fixture": fixture, "Idempotency-Key": "pool"})
        response = conn.getresponse()
        return response.status, response.read().decode()
    finally:
        conn.close()


@contextmanager
def server(wait):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    url = os.environ["HP_TEST_URL"].replace("hp_test:", "hp_load:")
    env = dict(os.environ, HP_POOL_SIZE="1", HP_POOL_WAIT_MS=str(wait),
               HP_DATABASE_URL=url, HP_PORT=str(port), HP_HTTP_WORKERS="6")
    process = subprocess.Popen([sys.argv[1]], env=env)
    try:
        for _ in range(100):
            if process.poll() is not None:
                raise RuntimeError("server exited during startup")
            try:
                if call(port, "/health", "GET")[0] == 200:
                    break
            except ConnectionRefusedError:
                pass
            time.sleep(0.03)
        else:
            raise RuntimeError("health check failed")
        yield port
    finally:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def drill(wait, expected):
    with server(wait) as port, ThreadPoolExecutor(max_workers=5) as clients:
        with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as lock:
            lock.stdin.write("BEGIN; SELECT id FROM hp.instructions WHERE id='i' FOR UPDATE;\n")
            lock.stdin.flush()
            if lock.stdout.readline().strip() != "i":
                raise RuntimeError("failed to hold instruction lock")
            first = clients.submit(call, port, "/transfers/i/post")
            try:
                for _ in range(80):
                    if query("""SELECT count(*) FROM pg_stat_activity WHERE usename='hp_load'
                                AND wait_event_type='Lock'""") == "1":
                        break
                    time.sleep(0.02)
                else:
                    raise RuntimeError("first request did not hold a pool lease")
                start = time.monotonic()
                pending = [clients.submit(call, port, "/transfers/other/post") for _ in range(4)]
                responses = [job.result(timeout=3) for job in pending]
                elapsed = time.monotonic() - start
                if responses != [(503, "outcome_unknown")] * 4:
                    raise RuntimeError(f"unexpected overload results {responses}")
                if elapsed < wait/1000 or elapsed >= 2:
                    raise RuntimeError(f"unexpected pool wait {elapsed}s")
                if query("SELECT count(*) FROM pg_stat_activity WHERE usename='hp_load'") != "1":
                    raise RuntimeError("pool exceeded its connection budget")
                if call(port, "/health", "GET")[0] != 200:
                    raise RuntimeError("health endpoint blocked by pool exhaustion")
            finally:
                lock.communicate("ROLLBACK;\n", timeout=5)
        result = first.result(timeout=5)
        status = call(port, "/transfers/i/status", "GET")
        if result != (200, expected) or status != (200, "confirmed"):
            raise RuntimeError(f"pool did not recover: {result}, {status}")
        print(f"Pool size 1, wait {wait}ms: four refusals in {elapsed*1000:.1f}ms, recovered {expected}")


drill(0, "posted")
drill(40, "replayed")
state = query("""SELECT (SELECT count(*) FROM hp.receipts), (SELECT count(*) FROM hp.journal),
    (SELECT count(*) FROM hp.outbox), (SELECT balance FROM hp.accounts WHERE id='a'),
    (SELECT posted FROM hp.instructions WHERE id='other'), (SELECT count(*) FROM hp.reconciliation)""")
if state != "1|2|1|600|f|0":
    raise RuntimeError(f"unexpected ledger after saturation {state}")


# The same subject, request key and local instruction ID have independent
# authority and balances in two tenants. Reuse the single pooled connection.
query("""
INSERT INTO hp.accounts VALUES ('u','a','MYR',700,0),('u','b','MYR',0,0);
INSERT INTO hp.instructions VALUES ('u','i','maker','a','b','MYR',200,null,false);
SELECT hp.approve('u','i','checker');
""")
with server(100) as port:
    def expect(identity, operation, code, expected_body=None):
        method = "GET" if operation == "status" else "POST"
        actual, body = call(port, f"/transfers/i/{operation}", method, identity)
        if actual != code or (expected_body is not None and body != expected_body):
            raise RuntimeError(f"{identity}/{operation}: expected {code}, got {actual} {body}")

    for denied in ("wrong-issuer", "read-only", "second"):
        expect(denied, "post", 403)
        expect(denied, "status", 403)
    expect("yes", "status", 200, "confirmed")
    query("""INSERT INTO hp.identity_bindings (tenant,issuer,subject,actor,principal)
             VALUES ('u','fixture','subject-1','maker','m')""")
    expect("second", "status", 503, "outcome_unknown")
    expect("second", "post", 200, "posted")
    expect("yes", "post", 200, "replayed")
    # The revocation takes the row lock first. A request already accepted by
    # the guard must wait for the decision, then see the newly committed state.
    with ThreadPoolExecutor(max_workers=1) as client, subprocess.Popen(
            PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as revoke:
        revoke.stdin.write("BEGIN; UPDATE hp.identity_bindings SET active=false WHERE tenant='t' RETURNING tenant;\n")
        revoke.stdin.flush()
        if revoke.stdout.readline().strip() != "t":
            raise RuntimeError("missing binding to revoke")
        in_flight = client.submit(call, port, "/transfers/i/post")
        try:
            for _ in range(80):
                if query("""SELECT count(*) FROM pg_stat_activity WHERE usename='hp_load'
                            AND wait_event_type='Lock'""") == "1":
                    break
                if in_flight.done():
                    raise RuntimeError("replay returned before the revocation decision")
                time.sleep(0.02)
            else:
                raise RuntimeError("replay never waited on the binding")
        finally:
            revoke.communicate("COMMIT;\n", timeout=5)
        if revoke.returncode or in_flight.result(timeout=5)[0] != 403:
            raise RuntimeError("in-flight replay did not honor revocation")
    expect("yes", "post", 403)
    expect("yes", "status", 403)
    expect("second", "status", 200, "confirmed")
    expect("second", "post", 200, "replayed")
    query("UPDATE hp.members SET can_post=false WHERE tenant='u' AND actor='maker'")
    expect("second", "post", 403)
    expect("second", "status", 403)
    state = query("""SELECT (SELECT string_agg(balance::text,',' ORDER BY tenant,id) FROM hp.accounts),
        (SELECT count(*) FROM hp.receipts WHERE request_id='pool'),
        (SELECT count(*) FROM hp.journal), (SELECT count(*) FROM hp.outbox),
        (SELECT count(*) FROM hp.reconciliation)""")
    if state != "600,400,500,200|2|4|2|0":
        raise RuntimeError(f"unexpected ledger after tenant switch {state}")
    print("Two tenants, one pooled connection, independent receipts and live revocation verified")
