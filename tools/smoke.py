#!/usr/bin/env python3
"""Build a release Blood binary and smoke it over loopback: readiness, then a short GET sweep.

The gate answers one question about a release artifact: does the compiled server start, stay up,
and serve the same request correctly many times in a row? It builds with ``--release``, launches
the binary in a throwaway directory, waits for the listener, warms it, issues sequential GETs on
one fresh connection each, then terminates the process and removes the temporary tree. Every dial
is made to ``127.0.0.1``, and a listener found on another address is reported as a failure.

Usage
-----
    python3 -B tools/smoke.py --entry sample.main --port 18481 [--path /] [--requests 100] [--json]

Inputs
------
``--entry``     Blood entry point to compile, e.g. ``sample.main``. Required.
``--port``      Loopback port the entry serves (default 18481). Must be free at launch; the port
                is compiled into the entry, so this must match what ``serve()`` was given.
``--path``      Request target, sent verbatim (default ``/``). Must start with ``/`` and hold no
                control characters. Requests are anonymous, so a guarded path reports status errors.
``--requests``  Sequential GETs to measure, excluding warmup (default 100, max 10000). Raise it for
                a soak; this tool is a gate, not a benchmark, and stays single-connection.
``--json``      Write the machine-readable report to stdout instead of the text summary.

Output
------
The report carries ``build``, ``launch`` (readiness and listener audit), ``warmup``, ``throughput``,
``latency_ms``, ``bytes``, ``statuses``, ``errors`` and ``cleanup``. Latency covers connect, request
and the full body read. Throughput is issued requests over the wall clock of the measured loop,
failures included, so a slow failure still shows up as lost throughput.

Exit codes
----------
    0  readiness passed, the listener is loopback only, and every request returned 2xx
    1  the artifact misbehaved: it died before readiness, never answered, or errored or went non-2xx
    2  the gate could not run: bad arguments, no ``blood`` on PATH, or a busy loopback port
"""

import argparse
import http.client
import json
import math
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LOOPBACK = "127.0.0.1"
REPORT_SCHEMA = "bloodline-smoke/1"
USER_AGENT = "bloodline-smoke/1"

DEFAULT_PORT = 18481
DEFAULT_PATH = "/"
DEFAULT_REQUESTS = 100
MAX_REQUESTS = 10000

WARMUP = 5
READY_TIMEOUT = 15.0
REQUEST_TIMEOUT = 5.0
STOP_TIMEOUT = 5.0
PROBE_TIMEOUT = 0.5
POLL_INTERVAL = 0.005
ERROR_SAMPLES = 5
DETAIL_LIMIT = 160
TAIL_BYTES = 800

EXIT_OK = 0
EXIT_FAILED = 1
EXIT_USAGE = 2

ENTRY_SHAPE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*")
# ``address:port`` columns from lsof, e.g. ``127.0.0.1:18481``, ``*:18481``, ``[::]:18481``.
LOOPBACK_HOSTS = frozenset({"localhost", "[::1]"})


class SmokeError(Exception):
    """The gate could not run. Exit 2."""


class NotReady(Exception):
    """The release artifact never served. Exit 1, like any other broken binary."""


def assert_port_free(port):
    """Refuse to smoke-test a listener this run did not start."""
    with socket.socket() as probe:
        probe.settimeout(PROBE_TIMEOUT)
        if probe.connect_ex((LOOPBACK, port)) == 0:
            raise SmokeError("loopback port {0} is busy; free it or pass another --port".format(port))


def get_once(port, path, timeout=REQUEST_TIMEOUT):
    """One anonymous GET on a fresh connection, returning (ms, status, body length)."""
    conn = http.client.HTTPConnection(LOOPBACK, port, timeout=timeout)
    started = time.monotonic()
    try:
        conn.request("GET", path, headers={"connection": "close", "accept": "*/*", "user-agent": USER_AGENT})
        reply = conn.getresponse()
        body = reply.read()
        return (time.monotonic() - started) * 1000.0, reply.status, len(body)
    finally:
        conn.close()


def classify(fault):
    if isinstance(fault, TimeoutError):
        return "timeout"
    if isinstance(fault, http.client.HTTPException):
        return "protocol"
    if isinstance(fault, OSError):
        return "connect"
    return "unknown"


def _detail(fault):
    text = str(fault).strip() or type(fault).__name__
    return text[:DETAIL_LIMIT]


def build_command(entry, binary):
    return ["blood", "build", entry, "--release", "-o", str(binary)]


def _tail(path, limit=TAIL_BYTES):
    """Capped, decoding-safe read of one log file, for failure diagnosis only."""
    try:
        return Path(path).read_bytes()[-limit:].decode("utf-8", "replace")
    except OSError:
        return ""


def build_release(entry, binary, log):
    """Compile a release binary into ``binary``, redirecting compiler output to the ``log`` path."""
    if shutil.which("blood") is None:
        raise SmokeError("blood is not on PATH")
    started = time.monotonic()
    with Path(log).open("wb") as handle:
        done = subprocess.run(build_command(entry, binary), cwd=str(ROOT), stdout=handle, stderr=subprocess.STDOUT)
    if done.returncode:
        raise SmokeError("`blood build {0} --release` exited {1}\n{2}".format(entry, done.returncode, _tail(log)))
    if not binary.is_file():
        raise SmokeError("the release build wrote no binary")
    return {"seconds": round(time.monotonic() - started, 3), "bytes": Path(binary).stat().st_size}


def launch(binary, work, out, err):
    """Start the compiled server inside its own directory, with both streams redirected."""
    return subprocess.Popen([str(binary)], cwd=str(work), stdout=out, stderr=err, close_fds=True)


def stop(proc):
    """Terminate, then escalate to kill. Always returns the recorded exit status."""
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=STOP_TIMEOUT)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=STOP_TIMEOUT)
    return proc.returncode


def wait_ready(proc, port, path, timeout=READY_TIMEOUT):
    """Poll the loopback listener until it answers with a status below 500."""
    deadline = time.monotonic() + timeout
    seen = None
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise NotReady("the release binary exited with {0} before readiness".format(proc.returncode))
        try:
            ms, status, nbytes = get_once(port, path)
        except (OSError, http.client.HTTPException):
            time.sleep(POLL_INTERVAL)
            continue
        if status < 500:
            return {"ready_ms": round(ms, 3), "ready_status": status, "ready_bytes": nbytes}
        seen = status
        time.sleep(POLL_INTERVAL)
    raise NotReady("no sub-500 status on {0}:{1}{2} within {3}s (last status: {4})".format(
        LOOPBACK, port, path, timeout, seen))


def parse_listeners(text):
    """Read the ``NAME`` column of lsof output into listening addresses."""
    found = []
    for line in text.splitlines()[1:]:
        columns = line.split()
        if len(columns) < 9 or "LISTEN" not in line:
            continue
        address = columns[-2].split("%")[0]
        if address not in found:
            found.append(address)
    return found


def _host_of(address):
    """``127.0.0.1:80`` -> ``127.0.0.1``; ``[::]:80`` -> ``[::]``; ``*:80`` -> ``*``."""
    if address.startswith("["):
        return address[:address.find("]") + 1] if "]" in address else address
    return address.rsplit(":", 1)[0] if ":" in address else address


def _loopback(address):
    host = _host_of(address)
    return host.startswith("127.") or host in LOOPBACK_HOSTS


def inspect_listeners(pid):
    """Audit what the child is bound to. Absent or failing lsof is inconclusive, never a failure."""
    if shutil.which("lsof") is None:
        return {"listeners": [], "loopback_only": None, "checked": False}
    try:
        done = subprocess.run(["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-sTCP:LISTEN"],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return {"listeners": [], "loopback_only": None, "checked": False}
    if done.returncode not in (0, 1):
        return {"listeners": [], "loopback_only": None, "checked": False}
    found = parse_listeners(done.stdout)
    if not found:
        return {"listeners": [], "loopback_only": None, "checked": True}
    external = [a for a in found if not _loopback(a)]
    return {"listeners": found, "loopback_only": not external, "checked": True, "external": external}


def measure(port, path, requests, warmup=WARMUP, timeout=REQUEST_TIMEOUT):
    """Warm the listener with untimed GETs, then issue ``requests`` sequential timed GETs."""
    warmed = 0
    for _ in range(warmup):
        try:
            _, status, _ = get_once(port, path, timeout)
            if 200 <= status < 300:
                warmed += 1
        except (OSError, http.client.HTTPException):
            pass
    samples, faults = [], []
    started = time.monotonic()
    for _ in range(requests):
        try:
            ms, status, nbytes = get_once(port, path, timeout)
        except (OSError, http.client.HTTPException) as fault:
            faults.append({"kind": classify(fault), "detail": _detail(fault)})
            continue
        samples.append({"ms": ms, "status": status, "bytes": nbytes})
        if not 200 <= status < 300:
            faults.append({"kind": "status", "detail": _detail("GET {0} -> {1}".format(path, status))})
    return {"samples": samples, "faults": faults, "elapsed": time.monotonic() - started,
            "warmup": {"issued": warmup, "clean": warmed}}


def percentile(sorted_values, share):
    """Nearest-rank percentile over an already sorted list."""
    if not sorted_values:
        return None
    rank = min(max(int(math.ceil(share * len(sorted_values))), 1), len(sorted_values))
    return sorted_values[rank - 1]


def latency(values):
    span = sorted(round(s["ms"], 3) for s in values)
    if not span:
        return {"count": 0}
    return {"count": len(span), "min": span[0], "mean": round(sum(span) / len(span), 3),
            "median": percentile(span, 0.5), "p95": percentile(span, 0.95), "p99": percentile(span, 0.99),
            "max": span[-1]}


def tally(sweep, requests):
    """Fold raw samples into the throughput, latency, byte, status and error sections."""
    samples, faults, elapsed = sweep["samples"], sweep["faults"], max(sweep["elapsed"], 1e-9)
    statuses = {}
    for sample in samples:
        key = str(sample["status"])
        statuses[key] = statuses.get(key, 0) + 1
    kinds = {}
    for fault in faults:
        kinds[fault["kind"]] = kinds.get(fault["kind"], 0) + 1
    body = sum(s["bytes"] for s in samples)
    return {
        "throughput": {"issued": requests, "responses": len(samples), "elapsed_s": round(elapsed, 3),
                       "req_per_s": round(requests / elapsed, 3)},
        "latency_ms": latency(samples),
        "bytes": {"total": body, "per_s": round(body / elapsed),
                  "mean_per_response": round(body / len(samples), 3) if samples else 0,
                  "max_per_response": max((s["bytes"] for s in samples), default=0)},
        "statuses": {key: statuses[key] for key in sorted(statuses)},
        "errors": {"total": len(faults), "kinds": {key: kinds[key] for key in sorted(kinds)},
                   "samples": faults[:ERROR_SAMPLES]},
    }


def _logs(work):
    """Combined child output, capped, for the failure path only."""
    return "\n".join(part for part in (_tail(work / "stderr.log"), _tail(work / "stdout.log")) if part)


def run(entry, port, path, requests, ready_timeout=READY_TIMEOUT):
    """Build, launch, probe and clean up one release binary.

    Raises SmokeError when the gate cannot run. An artifact that misbehaves comes back as a report
    with ``ok`` false; the child is always stopped and the temporary tree always removed.
    """
    report = {"schema": REPORT_SCHEMA, "ok": False, "stage": "setup",
              "target": {"entry": entry, "host": LOOPBACK, "port": port, "path": path,
                         "requests": requests, "warmup": min(WARMUP, requests)}}
    work = Path(tempfile.mkdtemp(prefix="bloodline-smoke-"))
    try:
        assert_port_free(port)
        binary = work / "server"
        report["build"] = build_release(entry, binary, work / "build.log")
        report["stage"] = "launch"
        with (work / "stdout.log").open("wb") as out, (work / "stderr.log").open("wb") as err:
            proc = launch(binary, work, out, err)
            try:
                report["stage"] = "readiness"
                try:
                    ready = wait_ready(proc, port, path, ready_timeout)
                except NotReady as fault:
                    report["error"] = str(fault)
                else:
                    audit = inspect_listeners(proc.pid)
                    report["launch"] = dict({"pid": proc.pid}, **ready, **audit)
                    if audit["loopback_only"] is False:
                        report["error"] = "the release binary listens beyond loopback: {0}".format(
                            ", ".join(audit["external"]))
                    else:
                        report["stage"] = "smoke"
                        sweep = measure(port, path, requests, report["target"]["warmup"])
                        report["warmup"] = sweep["warmup"]
                        report.update(tally(sweep, requests))
            finally:
                report["cleanup"] = {"returncode": stop(proc)}
            tail = _logs(work)
        report["ok"] = "error" not in report and report.get("errors", {}).get("total", 1) == 0
        if not report["ok"]:
            report["log_tail"] = tail
        else:
            report["stage"] = "complete"
    finally:
        shutil.rmtree(work, ignore_errors=True)
        report["cleanup"] = dict(report.get("cleanup", {}), temp_removed=not work.exists())
    return report


def validate(entry, port, path, requests):
    """Boundary checks on user input, before anything is built or launched."""
    if not ENTRY_SHAPE.fullmatch(entry or ""):
        raise SmokeError("--entry must be a dotted Blood entry point such as sample.main")
    if not 1 <= port <= 65535:
        raise SmokeError("--port must be between 1 and 65535")
    if not path.startswith("/"):
        raise SmokeError("--path must start with /")
    if any(ord(char) < 0x21 or ord(char) == 0x7F for char in path):
        raise SmokeError("--path must not contain whitespace or control characters")
    if not 1 <= requests <= MAX_REQUESTS:
        raise SmokeError("--requests must be between 1 and {0}".format(MAX_REQUESTS))


def render(report):
    lines = ["bloodline smoke · {entry} · GET {path} on {host}:{port}".format(**report["target"])]
    build = report.get("build")
    if build:
        lines.append("  build     {0}s release · {1} bytes".format(build["seconds"], build["bytes"]))
    launch = report.get("launch")
    if launch:
        scope = "loopback only" if launch.get("loopback_only") else "listener audit unavailable"
        lines.append("  launch    ready in {0} ms · status {1} · {2} bytes · {3} · pid {4}".format(
            launch["ready_ms"], launch["ready_status"], launch["ready_bytes"], scope, launch["pid"]))
    warmup = report.get("warmup")
    if isinstance(warmup, dict):
        lines.append("  warmup    {0} issued · {1} clean".format(warmup["issued"], warmup["clean"]))
    sweep = report.get("throughput")
    if sweep:
        lines.append("  sweep     {responses}/{issued} responses in {elapsed_s}s · {req_per_s} req/s".format(
            **sweep))
        span = report["latency_ms"]
        lines.append("  latency   min {min} median {median} p95 {p95} p99 {p99} max {max} ms".format(**span))
        body = report["bytes"]
        lines.append("  bytes     {total} total · {per_s} B/s · {mean_per_response} per response".format(**body))
        errors = report["errors"]
        lines.append("  errors    {0}{1}".format(errors["total"],
                     " · " + ", ".join("{0} {1}".format(k, v) for k, v in errors["kinds"].items())
                     if errors["total"] else ""))
        for fault in errors["samples"]:
            lines.append("            {0}: {1}".format(fault["kind"], fault["detail"]))
    cleanup = report.get("cleanup", {})
    lines.append("  cleanup   exit {0} · temp removed {1}".format(
        cleanup.get("returncode"), cleanup.get("temp_removed")))
    if "error" in report:
        lines.append("  failed at {0}: {1}".format(report["stage"], report["error"]))
    if report.get("log_tail"):
        lines.append("  last output:")
        lines.extend("            {0}".format(line) for line in report["log_tail"].splitlines())
    lines.append("{0} {1}".format("PASS" if report["ok"] else "FAIL", report["target"]["entry"]))
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="smoke.py", description="Build a release Blood binary and smoke one loopback GET path.",
        epilog="Exit codes: 0 passed, 1 the artifact misbehaved, 2 the gate could not run.",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--entry", required=True, help="Blood entry point to build, such as sample.main.")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT,
                        help="loopback port the entry serves (default {0}).".format(DEFAULT_PORT))
    parser.add_argument("--path", default=DEFAULT_PATH, help="request target (default {0}).".format(DEFAULT_PATH))
    parser.add_argument("--requests", type=int, default=DEFAULT_REQUESTS,
                        help="sequential GETs to measure, excluding warmup (default {0}).".format(DEFAULT_REQUESTS))
    parser.add_argument("--json", action="store_true", help="write the JSON report to stdout.")
    args = parser.parse_args(argv)
    try:
        validate(args.entry, args.port, args.path, args.requests)
        report = run(args.entry, args.port, args.path, args.requests)
    except SmokeError as fault:
        sys.stderr.write("smoke.py: {0}\n".format(fault))
        return EXIT_USAGE
    if args.json:
        sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
    else:
        sys.stdout.write(render(report) + "\n")
    return EXIT_OK if report["ok"] else EXIT_FAILED


if __name__ == "__main__":
    raise SystemExit(main())
