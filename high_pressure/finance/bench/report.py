"""Reject incomplete JSONL runs before producing a per-trial median report."""
import json
from statistics import median
import sys

manifest = json.loads(next(sys.stdin))
workers, trials = manifest["workers"], manifest["trials"]
groups = {}
loads = ("independent", "hot", "duplicate", "backlog")
modes = ("borm", "http") if "paths" in manifest else ("pg", "borm", "http")
missing = {(load, mode, trial) for load in loads for mode in modes for trial in range(trials)}
for line in sys.stdin:
    row = json.loads(line)
    load, mode, trial = row["load"], row["mode"], row["trial"]
    key = (load, mode, trial)
    if key not in missing:
        sys.exit(f"Unexpected or repeated trial {key}")
    missing.remove(key)
    samples = row["samples_ns"]
    count = workers * 100
    posts = 1 if load == "duplicate" else count
    total = workers * manifest["warmup"] + posts + (1000 if load == "backlog" else 0)
    expected = dict(posted=total, receipts=total, legs=2*total, audit=total,
                    pending=total, credited=total, debited=total, drift=0, deadlocks=0)
    if (len(samples) != workers or any(len(batch) != 100 for batch in samples)
            or row["posted"] != posts or row["replayed"] != count - posts
            or any(row["ledger"][k] != v for k, v in expected.items())):
        sys.exit(f"Invalid outcomes or evidence for {key}")
    ns = sorted(n for batch in samples for n in batch)
    if ns[0] <= 0 or row["seconds"] <= 0:
        sys.exit(f"Invalid timing for {key}")
    groups.setdefault((load, mode), []).append([
        count / row["seconds"], posts / row["seconds"], ns[count//2-1]/1e6,
        ns[count*95//100-1]/1e6, row["lock_waits_over_5ms"], row["ledger"]["oldest_ms"]])
if missing:
    sys.exit(f"Missing {len(missing)} trials")
print(f"PostgreSQL {manifest['settings']['server_version']}, {workers} clients, {trials} trials per cell")
print()
print("| Load | Path | Requests/s | Postings/s | p50 ms | p95 ms | Waits >5 ms | Oldest pending ms |")
print("|---|---|---:|---:|---:|---:|---:|---:|")
for load in loads:
    for mode in modes:
        rate, posted, p50, p95, waits, age = map(median, zip(*groups[load, mode]))
        print(f"| {load} | {mode} | {rate:.0f} | {posted:.1f} | {p50:.3f} | {p95:.3f} | {waits:g} | {age:g} |")
