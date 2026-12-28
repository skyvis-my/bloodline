"""Verify matrix evidence and summarize per-mode medians and weighted operation means."""
import csv
import json
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median

root = Path(sys.argv[1])
groups = defaultdict(list)
with (root/"mixed.csv").open() as src:
    for r in csv.DictReader(src):
        group = groups[r["write_pct"], r["mode"]]
        stem = f"{r['write_pct']}-{r['mode']}-{len(group)+1}"
        metrics = json.loads((root/(stem+".json")).read_text())
        with (root/(stem+"-probes.csv")).open() as pf:
            probes = [p for p in csv.DictReader(pf) if p["observed"]]
        assert len(probes) == int(r["probes"]), stem
        assert sum(p["version"] != p["observed"] for p in probes) == int(r["stale"]), stem
        total, duration, *raw = map(int, (root/(stem+".txt")).read_text().split("RESULT ")[1].split())
        assert raw == [int(r[k]) for k in "p50_us p95_us p99_us reads writes unavailable bad socket_errors".split()], stem
        assert round((raw[3]+raw[4])*1e6/duration) == int(r["good_rps"]), stem
        assert metrics["trial"] == len(group)+1, stem
        assert total == sum(int(r[k]) for k in ("reads","writes","unavailable","bad")), stem
        if r["mode"] in ("pg","local"):
            assert int(r["evals"]) == 0
        if r["mode"] == "redis":
            assert metrics["hits"] == 0
        group.append((r, metrics))

with (root/"summary.csv").open("w") as report, (root/"timings.csv").open("w") as profile:
    write = csv.writer(report, lineterminator="\n").writerow
    timing = csv.writer(profile, lineterminator="\n").writerow
    totals = "reads writes unavailable bad socket_errors evals probes stale probe_errors final_mismatches".split()
    write(["write_pct","mode","trials","median_good_rps","min_rps","max_rps","median_p50_ms","median_p95_ms","median_p99_ms","worst_trial_p99_ms",*totals,"hits","bypass","min_load","max_load"])
    timing(["write_pct","mode","operation","calls","mean_us","total_seconds"])
    for (pct,mode), group in sorted(groups.items()):
        rows, metrics = zip(*group)
        rates = [int(r["good_rps"]) for r in rows]
        loads = [m[k] for m in metrics for k in ("load_before","load_after")]
        def summed(key):
            return sum(m.get(key,0) for m in metrics)
        write([pct, mode, len(rows), median(rates), min(rates), max(rates),
               *[median(int(r[k]) for r in rows)/1000 for k in ("p50_us","p95_us","p99_us")],
               max(int(r["p99_us"]) for r in rows)/1000,
               *[sum(int(r[k]) for r in rows) for k in totals], summed("hits"), summed("bypass"),
               round(min(loads),2),round(max(loads),2)])
        for k in sorted(metrics[0]):
            if not k.endswith("_ns"):
                continue
            op = k[:-3]
            calls = summed(op+"_calls")
            if mode == "local":
                calls = summed("hits")+summed("misses") if op=="lookup" else summed("invalidations")
            if calls:
                timing([pct,mode,op,calls,round(summed(k)/calls/1000,3),round(summed(k)/1e9,3)])
