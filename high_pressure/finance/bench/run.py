"""Closed-loop posting comparison on verify.sh's disposable cluster."""
import asyncio
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

work = Path(sys.argv[1])
workers = int(os.getenv("HP_WORKERS", "4"))
trials = int(os.getenv("HP_TRIALS", "3"))
if not 1 <= workers <= 16 or not 1 <= trials <= 30:
    raise ValueError("HP_WORKERS must be 1..16 and HP_TRIALS 1..30")


def sql(db, *args):
    return subprocess.check_output(["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", db,
                                    *args], text=True, timeout=60).strip()


async def measure(mode, load):
    url = f"postgresql://hp_bench:{os.environ['PGPASSWORD']}@127.0.0.1:{os.environ['PGPORT']}/trial?sslmode=disable"
    clients = []
    try:
        for w in range(workers):
            clients.append(await asyncio.create_subprocess_exec(
                work / "run", stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                env=dict(os.environ, HP_TEST_URL=url, HP_WORKER=str(w), HP_MODE=mode, HP_LOAD=load)))
        for client in clients:
            if await client.stdout.readline() != b"ready\n":
                raise RuntimeError(f"{load}/{mode} failed during warm-up")
        offset = (work / "log").stat().st_size
        start = time.monotonic_ns()
        for client in clients:
            client.stdin.write(b"x")
        outputs = await asyncio.gather(*(client.stdout.read() for client in clients))
        elapsed = (time.monotonic_ns() - start) / 1e9
        for client in clients:
            if await client.wait():
                raise RuntimeError(f"{load}/{mode} benchmark aborted")
        with (work / "log").open("rb") as log:
            log.seek(offset)
            waits = log.read().count(b"still waiting for")
        return outputs, elapsed, waits
    finally:
        for client in clients:
            if client.returncode is None:
                client.kill()
                await client.wait()


def trial(mode, load, index):
    subprocess.run(["createdb", "-T", "postgres", "trial"], check=True)
    backlog = 1000 if load == "backlog" else 0
    total = backlog + workers * 12 + (1 if load == "duplicate" else workers * 100)
    approved = sql("trial", "-v", f"workers={workers}", "-v", f"load={load}", "-f", "bench/seed.sql")
    if approved != str(total):
        raise RuntimeError(f"expected {total} approvals, got {approved}")
    sql("trial", "-f", "identity_seed.sql")
    if backlog:
        seeded = sql("trial", "-c", """SELECT count(*) FROM hp.instructions
            WHERE id LIKE 'queue-%' AND hp.post(tenant,id,maker,'k-'||id) = 'posted'""")
        if seeded != str(backlog):
            raise RuntimeError("incomplete outbox backlog")
    outputs, elapsed, waits = asyncio.run(asyncio.wait_for(measure(mode, load), 60))
    samples = []
    posts = replays = 0
    for output in outputs:
        batch = []
        for row in output.decode().splitlines():
            begin, end, result = row.split()
            duration = int(end) - int(begin)
            if result not in ("posted", "replayed") or duration <= 0:
                raise RuntimeError(row)
            posts += result == "posted"
            replays += result == "replayed"
            batch.append(duration)
        if len(batch) != 100:
            raise RuntimeError("missing client samples")
        samples.append(batch)
    evidence = json.loads(sql("trial", "-f", "bench/check.sql"))
    expected = dict(posted=total, receipts=total, legs=2*total, audit=total,
                    pending=total, credited=total, debited=total, drift=0, deadlocks=0)
    if posts != total - backlog - workers * 12 or any(evidence[k] != v for k, v in expected.items()):
        raise RuntimeError(f"{posts} measured postings, ledger mismatch {evidence}")
    durations = sorted(ns for batch in samples for ns in batch)
    quantiles = {f"p{p}_us": durations[len(durations)*p//100 - 1]/1000 for p in (50, 95)}
    subprocess.run(["dropdb", "trial"], check=True)
    return dict(trial=index, mode=mode, load=load, seconds=elapsed, posted=posts,
                replayed=replays, requests_s=round(len(durations)/elapsed, 2),
                postings_s=round(posts/elapsed, 2), lock_waits_over_5ms=waits,
                ledger=evidence, **quantiles, samples_ns=samples)


def main():
    modes = ["borm", "http"]
    settings = sql("postgres", "-c", """SELECT json_object_agg(name,setting) FROM pg_settings
        WHERE name IN ('server_version','fsync','synchronous_commit','full_page_writes',
        'log_lock_waits','deadlock_timeout','default_transaction_isolation')""")
    config = json.loads(settings)
    if any(config[k] != "on" for k in ("fsync", "synchronous_commit", "full_page_writes", "log_lock_waits")):
        raise RuntimeError(config)
    manifest = dict(paths=list(modes), settings=config, workers=workers, trials=trials, warmup=12,
                    borm=Path("../borm.rev").read_text().strip(),
                    binary_sha256=hashlib.sha256((work / "run").read_bytes()).hexdigest())
    print(json.dumps(manifest), flush=True)
    for index in range(trials):
        for load in ("independent", "hot", "duplicate", "backlog"):
            for mode in modes:
                row = trial(mode, load, index)
                print(json.dumps(row), flush=True)
                print(load, mode, row["requests_s"], "requests/s", file=sys.stderr)
        modes = modes[1:] + modes[:1]


if __name__ == "__main__":
    main()
