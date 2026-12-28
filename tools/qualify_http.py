"""Exercise a local release under bounded load. Outputs one JSON record per interval."""

import argparse
import http.client
import json
import math
import re
import socket
import subprocess as sp
import time
from contextlib import contextmanager
from pathlib import Path
from statistics import median


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def call(port, path, data=None):
    client = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        client.request(
            "GET" if data is None else "POST",
            path,
            data,
            {"Content-Type": "application/json"},
        )
        response = client.getresponse()
        return response.status, response.read(), response.headers
    finally:
        client.close()


@contextmanager
def launch(binary, port, path, *args):
    with socket.socket() as s:
        require(s.connect_ex(("127.0.0.1", port)) != 0, "port in use")
    with sp.Popen([binary, *args], stdout=sp.DEVNULL) as process:
        try:
            deadline = time.monotonic() + 10
            while True:
                require(
                    process.poll() is None and time.monotonic() < deadline,
                    "startup failed",
                )
                try:
                    require(call(port, path)[0] == 200, "readiness failed")
                    break
                except ConnectionRefusedError:
                    time.sleep(0.01)
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(5)
                except sp.TimeoutExpired:
                    process.kill()


def allocations(binary):
    draft = {"name": "a" * 1000, "age": 23}
    with launch(binary, 18672, "/users/42"):
        for _ in range(4):
            status, body, headers = call(18672, "/users", json.dumps(draft))
            require(status == 201 and json.loads(body) == draft, "echo parity")
            count, size = int(headers["X-Allocs"]), int(headers["X-Bytes"])
            # The borrowed reader validates duplicate keys before decoding.
            require(0 < count <= 2 and 0 < size <= 2200, (count, size))
    return {"allocations": count, "bytes": size}


def exercise(binary, duration, interval, log):
    # Keep short release checks independent of long-running catalog soaks.
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    with launch(binary, port, "/items/42", str(port)) as p:
        start = time.monotonic()
        while True:
            elapsed = time.monotonic() - start
            if elapsed >= duration:
                return
            seconds = max(1, min(interval, math.ceil(duration - elapsed)))
            raw = sp.check_output(
                [
                    "wrk",
                    "-t2",
                    "-c32",
                    f"-d{seconds}s",
                    "--latency",
                    f"http://127.0.0.1:{port}/items/42",
                ],
                timeout=seconds + 15,
                text=True,
            )
            require("Socket errors" not in raw and "Non-2xx" not in raw, raw)
            status, body, _ = call(port, "/items/42")
            require(
                status == 200 and json.loads(body) == {"id": 42, "name": "Ada"},
                "probe failed",
            )
            match = re.search(r"99%\s+([\d.]+)(us|ms|s)", raw)
            latency = float(match[1]) * {"us": 0.001, "ms": 1, "s": 1000}[match[2]]
            rss = int(sp.check_output(["ps", "-o", "rss=", "-p", str(p.pid)]))
            rate = float(re.search(r"Requests/sec:\s+([\d.]+)", raw)[1])
            record = {
                "elapsed": time.monotonic() - start,
                "rate": rate,
                "p99_ms": latency,
                "rss_kib": rss,
            }
            print(json.dumps(record), file=log, flush=True)
            yield record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("catalog")
    parser.add_argument("allocations")
    parser.add_argument("output", type=Path)
    parser.add_argument("--seconds", type=int, default=15)
    parser.add_argument("--interval", type=int, default=5)
    parser.add_argument(
        "--baseline", type=Path, help="same-machine JSONL run with matching intervals"
    )
    parser.add_argument(
        "--tolerance", type=float, default=0.20, help="fractional regression limit"
    )
    parser.add_argument("--min-rps", type=float, default=1000)
    parser.add_argument("--max-p99-ms", type=float, default=500)
    parser.add_argument("--max-rss-mib", type=float, default=32)
    args = parser.parse_args()
    require(min(args.seconds, args.interval) > 0, "positive duration required")
    require(0 <= args.tolerance < 1, "tolerance must be in [0, 1)")
    baseline = []
    if args.baseline:
        with args.baseline.open() as previous:
            baseline = [json.loads(line) for line in previous if line.strip()][1:]
        require(len(baseline) >= 3, "need at least three baseline intervals")
        require(abs(baseline[0]["elapsed"] - args.interval) < 1, "mismatched intervals")
    with args.output.open("x") as log:
        print(json.dumps(allocations(args.allocations)), file=log, flush=True)
        records = list(exercise(args.catalog, args.seconds, args.interval, log))
    require(
        median(r["rate"] for r in records) >= args.min_rps, "throughput below budget"
    )
    require(max(r["p99_ms"] for r in records) <= args.max_p99_ms, "p99 above budget")
    require(
        max(r["rss_kib"] for r in records) <= 1024 * args.max_rss_mib,
        "RSS above budget",
    )
    if baseline:
        require(len(baseline) == len(records), "mismatched run lengths")
        for key in ("rate", "p99_ms", "rss_kib"):
            before = median(r[key] for r in baseline)
            after = median(r[key] for r in records)
            require(before > 0, "invalid baseline")
            regression = (before - after if key == "rate" else after - before) / before
            print(f"{key} {before:.3f} -> {after:.3f}")
            require(regression <= args.tolerance, f"{key} regression {regression:.1%}")
    print(f"Passed {len(records)} intervals over {records[-1]['elapsed']:.1f}s")


if __name__ == "__main__":
    main()
