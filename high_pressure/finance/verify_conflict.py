"""Force a second posting past its initial receipt lookup while the first is uncommitted."""
import os
import subprocess
import time

PSQL = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", "key_race"]


def query(sql):
    return subprocess.check_output(PSQL + ["-c", sql], text=True, timeout=10).strip()


query("""
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','winner','maker','a','b','MYR',700);
SELECT hp.approve('t','winner','checker'), hp.approve('t','i','checker');
""")
with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as first:
    first.stdin.write("BEGIN; SELECT hp.post('t','winner','maker','same');\n")
    first.stdin.flush()
    if first.stdout.readline().strip() != "posted":
        raise RuntimeError("first posting failed")
    with subprocess.Popen(PSQL + ["-c", "SELECT hp.post('t','i','maker','same')"],
                          stdout=subprocess.PIPE, text=True,
                          env=dict(os.environ, PGAPPNAME="waiting_post", PGOPTIONS="-c statement_timeout=15000")) as second:
        deadline = time.monotonic() + 8
        while query("""SELECT count(*) FROM pg_stat_activity WHERE datname=current_database()
                       AND application_name='waiting_post' AND wait_event_type='Lock'""") != "1":
            if second.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("second posting did not wait for the first")
            time.sleep(0.02)
        first.communicate("COMMIT;\n", timeout=10)
        outcome = second.communicate(timeout=10)[0].strip()
        if first.returncode or second.returncode or outcome != "conflict":
            raise RuntimeError(f"expected key conflict, received {outcome!r}")

state = query("""SELECT (SELECT balance FROM hp.accounts WHERE id='a'),
    (SELECT balance FROM hp.accounts WHERE id='b'), (SELECT instruction FROM hp.receipts),
    (SELECT count(*) FROM hp.journal), (SELECT count(*) FROM hp.outbox),
    (SELECT count(*) FROM hp.reconciliation)""")
if state != "300|700|winner|2|1|0":
    raise RuntimeError(f"unexpected conflict state {state}")
print("Competing instructions with the same request key produced one posting and one conflict")
