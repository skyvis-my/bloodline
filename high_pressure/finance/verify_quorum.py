"""Force concurrent checker decisions and a policy change during approval."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import os
import subprocess
import time

PSQL = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", "quorum_test"]


def query(statement, name="quorum_control"):
    return subprocess.check_output(PSQL + ["-c", statement], text=True, timeout=15,
                                   env=dict(os.environ, PGAPPNAME=name)).strip()


@contextmanager
def hold(statement, expected):
    with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as db:
        db.stdin.write(f"BEGIN; {statement};\n")
        db.stdin.flush()
        try:
            if db.stdout.readline().strip() != expected:
                raise RuntimeError("failed to stage quorum race")
            yield
        finally:
            db.communicate("COMMIT;\n", timeout=10)
            if db.returncode:
                raise RuntimeError("quorum fixture did not commit")


def wait_for_lock(count):
    deadline = time.monotonic() + 8
    while query("""SELECT count(*) FROM pg_stat_activity WHERE datname=current_database()
                   AND application_name='quorum_vote' AND wait_event_type='Lock'""") != str(count):
        if time.monotonic() > deadline:
            raise RuntimeError("concurrent votes did not contend on the expected locks")
        time.sleep(0.02)


def vote(instruction, actor):
    return query(f"SET ROLE hp_checker; SELECT hp.approve('t','{instruction}','{actor}')",
                 "quorum_vote")


query("""
INSERT INTO hp.members (tenant,actor,principal,can_approve) VALUES ('t','third','c3',true);
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','version','maker','a','b','MYR',100), ('t','expire','maker','a','b','MYR',100);
INSERT INTO hp.approval_policies VALUES ('t','MYR',1,400,2,3600);
""")
with ThreadPoolExecutor(max_workers=2) as workers:
    with hold("SET ROLE hp_checker; SELECT hp.approve('t','i','checker')", "pending"):
        votes = [workers.submit(vote, "i", who) for who in ("other", "third")]
        wait_for_lock(2)
    if sorted(v.result() for v in votes) != ["approved", "denied"]:
        raise RuntimeError("simultaneous final votes did not settle once")
    if query("""SELECT (SELECT count(*) FROM hp.approval_votes),
             (SELECT count(*) FROM hp.approval_decisions),
             (SELECT count(*) FROM hp.audit WHERE event='approved')""") != "2|1|1":
        raise RuntimeError("unexpected quorum evidence")
    with hold("INSERT INTO hp.approval_policies VALUES ('t','MYR',2,100,2,1) RETURNING version", "2"):
        waiting = workers.submit(vote, "version", "checker")
        wait_for_lock(1)
    if waiting.result() != "pending":
        raise RuntimeError("a waiting voter used the superseded policy")
if vote("expire", "checker") != "pending":
    raise RuntimeError("failed to stage expiry")
query("""SELECT pg_sleep(greatest(0, extract(epoch FROM expires_at-clock_timestamp())))
         FROM hp.approval_votes WHERE instruction='expire'""")
if vote("expire", "other") != "pending":
    raise RuntimeError("an expired vote counted toward quorum")
if query("SELECT state,live_votes FROM hp.pending_review WHERE id='expire'") != "pending|1":
    raise RuntimeError("pending review included an expired vote")
print("Concurrent quorum, policy activation and vote expiry verified")
