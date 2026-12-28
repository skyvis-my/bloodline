#!/usr/bin/env python3
"""Tests for tools/smoke.py. Standard library only, fully offline.

No compiler runs: the release build is replaced with a generated stub binary, and every probe
hits a stdlib loopback server on an ephemeral port. Requests stay tiny (a few GETs) because this
suite checks the gate's arithmetic, lifecycle and exit codes, not throughput.

Run:  python3 -B tests/smoke_test.py
"""

import contextlib
import http.client
import importlib.util
import io
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(os.path.dirname(HERE), "tools", "smoke.py")


def _load():
    spec = importlib.util.spec_from_file_location("bloodline_smoke", TOOL)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


smoke = _load()

STUB = '''#!/usr/bin/env python3
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"{body}"
        self.send_response({status})
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", {port}), Handler).serve_forever()
'''

EXIT_STUB = '#!/bin/sh\nexit 3\n'


def stub_build(status=200, body="hello", port=None):
    """Stand in for tools/smoke.build_release by writing a server where the binary belongs."""
    def build(entry, binary, log):
        target = Path(binary)
        target.write_text(STUB.format(status=status, body=body, port=port))
        target.chmod(0o755)
        return {"seconds": 0.01, "bytes": target.stat().st_size}
    return build


def exit_build():
    def build(entry, binary, log):
        target = Path(binary)
        target.write_text(EXIT_STUB)
        target.chmod(0o755)
        return {"seconds": 0.01, "bytes": 24}
    return build


@contextlib.contextmanager
def server(routes):
    """A loopback stdlib server on an ephemeral port; routes maps a path to (status, body)."""
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            status, body = routes.get(self.path, (404, b"absent"))
            self.send_response(status)
            self.send_header("content-length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    httpd = ThreadingHTTPServer((smoke.LOOPBACK, 0), Handler)
    lane = threading.Thread(target=httpd.serve_forever, daemon=True)
    lane.start()
    try:
        yield httpd.server_address[1]
    finally:
        httpd.shutdown()
        httpd.server_close()
        lane.join(timeout=5)


def sleeping(seconds=30):
    return subprocess.Popen([sys.executable, "-c", "import time; time.sleep({0})".format(seconds)])


def capture(argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = smoke.main(argv)
    return code, out.getvalue(), err.getvalue()


class Arguments(unittest.TestCase):
    def test_build_command_is_a_release_build(self):
        self.assertEqual(smoke.build_command("sample.main", "/tmp/x/server"),
                         ["blood", "build", "sample.main", "--release", "-o", "/tmp/x/server"])

    def test_defaults_match_the_documented_flags(self):
        self.assertEqual((smoke.DEFAULT_PORT, smoke.DEFAULT_PATH, smoke.DEFAULT_REQUESTS), (18481, "/", 100))

    def test_rejects_values_that_could_escape_the_probe(self):
        bad = [("sample.main", 18481, "/", 0), ("sample.main", 18481, "/", smoke.MAX_REQUESTS + 1),
               ("sample.main", 0, "/", 10), ("sample.main", 70000, "/", 10),
               ("-entry", 18481, "/", 10), ("sample main", 18481, "/", 10), ("", 18481, "/", 10),
               ("sample.main", 18481, "health", 10), ("sample.main", 18481, "/ a", 10),
               ("sample.main", 18481, "/\r\nX-Fake: 1", 10)]
        for entry, port, path, requests in bad:
            with self.assertRaises(smoke.SmokeError, msg=(entry, port, path, requests)):
                smoke.validate(entry, port, path, requests)

    def test_accepts_dotted_entries_and_encoded_paths(self):
        smoke.validate("sample.main", 18481, "/", 100)
        smoke.validate("api.contract.main", 1, "/health?probe=1#top", 1)

    def test_usage_failures_exit_two_without_touching_the_network(self):
        code, out, err = capture(["--entry", "not an entry", "--port", "18481"])
        self.assertEqual(code, 2)
        self.assertEqual(out, "")
        self.assertIn("--entry", err)


class Port(unittest.TestCase):
    def test_refuses_a_busy_loopback_port(self):
        with socket.socket() as busy:
            busy.bind((smoke.LOOPBACK, 0))
            busy.listen()
            port = busy.getsockname()[1]
            with self.assertRaises(smoke.SmokeError) as caught:
                smoke.assert_port_free(port)
        self.assertIn("loopback port {0} is busy".format(port), str(caught.exception))

    def test_accepts_a_port_nobody_is_listening_on(self):
        with socket.socket() as probe:
            probe.bind((smoke.LOOPBACK, 0))
            port = probe.getsockname()[1]
        smoke.assert_port_free(port)


class Math(unittest.TestCase):
    def test_percentile_uses_nearest_rank(self):
        span = list(range(1, 101))
        self.assertEqual(smoke.percentile(span, 0.5), 50)
        self.assertEqual(smoke.percentile(span, 0.95), 95)
        self.assertEqual(smoke.percentile(span, 0.99), 99)
        self.assertEqual(smoke.percentile([7], 0.5), 7)
        self.assertIsNone(smoke.percentile([], 0.5))

    def test_latency_reports_the_shape_a_release_gate_reads(self):
        summary = smoke.latency([{"ms": float(i)} for i in range(1, 11)])
        self.assertEqual(summary["count"], 10)
        self.assertEqual((summary["min"], summary["max"]), (1.0, 10.0))
        self.assertEqual(summary["median"], 5.0)
        self.assertEqual(summary["mean"], 5.5)
        self.assertEqual(smoke.latency([]), {"count": 0})

    def test_tally_separates_transport_and_status_errors(self):
        sweep = {"samples": [{"ms": 1.0, "status": 200, "bytes": 5}, {"ms": 3.0, "status": 503, "bytes": 9}],
                 "faults": [{"kind": "status", "detail": "GET / -> 503"},
                            {"kind": "connect", "detail": "[Errno 61] Connection refused"}],
                 "elapsed": 2.0, "warmup": {"issued": 5, "clean": 5}}
        report = smoke.tally(sweep, 10)
        self.assertEqual(report["throughput"], {"issued": 10, "responses": 2, "elapsed_s": 2.0, "req_per_s": 5.0})
        self.assertEqual(report["statuses"], {"200": 1, "503": 1})
        self.assertEqual(report["bytes"], {"total": 14, "per_s": 7, "mean_per_response": 7.0, "max_per_response": 9})
        self.assertEqual(report["errors"]["total"], 2)
        self.assertEqual(report["errors"]["kinds"], {"connect": 1, "status": 1})

    def test_tally_keeps_a_zero_second_loop_finite(self):
        report = smoke.tally({"samples": [], "faults": [], "elapsed": 0.0, "warmup": {"issued": 0, "clean": 0}}, 3)
        self.assertGreater(report["throughput"]["req_per_s"], 0)
        self.assertEqual(report["bytes"]["total"], 0)
        self.assertEqual(report["errors"]["samples"], [])

    def test_error_samples_are_capped(self):
        faults = [{"kind": "connect", "detail": "x" * 400} for _ in range(30)]
        report = smoke.tally({"samples": [], "faults": faults, "elapsed": 1.0, "warmup": {}}, 30)
        self.assertEqual(len(report["errors"]["samples"]), smoke.ERROR_SAMPLES)
        self.assertEqual(report["errors"]["total"], 30)


class Requests(unittest.TestCase):
    def test_get_once_returns_status_and_body_size(self):
        with server({"/": (200, b"hello")}) as port:
            ms, status, size = smoke.get_once(port, "/")
        self.assertEqual((status, size), (200, 5))
        self.assertGreaterEqual(ms, 0)

    def test_warmup_then_sequential_gets(self):
        with server({"/": (200, b"ready")}) as port:
            sweep = smoke.measure(port, "/", 4, warmup=2)
        self.assertEqual(sweep["warmup"], {"issued": 2, "clean": 2})
        self.assertEqual(len(sweep["samples"]), 4)
        self.assertTrue(all(s["status"] == 200 and s["bytes"] == 5 for s in sweep["samples"]))
        report = smoke.tally(sweep, 4)
        self.assertEqual(report["errors"]["total"], 0)
        self.assertEqual(report["latency_ms"]["count"], 4)

    def test_non_2xx_counts_as_an_error(self):
        with server({"/": (500, b"boom")}) as port:
            sweep = smoke.measure(port, "/", 3, warmup=0)
        self.assertEqual(len(sweep["samples"]), 3)
        errors = smoke.tally(sweep, 3)["errors"]
        self.assertEqual((errors["total"], errors["kinds"]), (3, {"status": 3}))
        self.assertEqual([f["detail"] for f in errors["samples"]], ["GET / -> 500"] * 3)

    def test_long_failure_details_are_capped(self):
        with server({"/": (200, b"ok")}) as port:
            sweep = smoke.measure(port, "/" + "x" * 500, 1, warmup=0)
        self.assertEqual(sweep["samples"][0]["status"], 404)
        self.assertEqual(len(sweep["faults"][0]["detail"]), smoke.DETAIL_LIMIT)

    def test_warmup_failures_never_enter_the_measured_errors(self):
        with server({"/": (200, b"ok")}) as port:
            sweep = smoke.measure(port, "/gone", 2, warmup=2)
        self.assertEqual(sweep["warmup"], {"issued": 2, "clean": 0})
        self.assertEqual(smoke.tally(sweep, 2)["errors"]["kinds"], {"status": 2})

    def test_a_dead_listener_is_a_connect_error(self):
        with socket.socket() as probe:
            probe.bind((smoke.LOOPBACK, 0))
            port = probe.getsockname()[1]
        sweep = smoke.measure(port, "/", 2, warmup=1)
        self.assertEqual(sweep["samples"], [])
        tally = smoke.tally(sweep, 2)
        self.assertEqual(tally["errors"]["kinds"], {"connect": 2})
        self.assertIn("Connection refused", tally["errors"]["samples"][0]["detail"])

    def test_classify_names_each_failure_family(self):
        self.assertEqual(smoke.classify(TimeoutError("timed out")), "timeout")
        self.assertEqual(smoke.classify(socket.timeout("timed out")), "timeout")
        self.assertEqual(smoke.classify(http.client.HTTPException("bad head")), "protocol")
        self.assertEqual(smoke.classify(ConnectionRefusedError(61, "Connection refused")), "connect")
        self.assertEqual(smoke.classify(ValueError("shape")), "unknown")


class Readiness(unittest.TestCase):
    def test_first_live_response_is_ready(self):
        with server({"/": (200, b"hello")}) as port:
            proc = sleeping(30)
            try:
                ready = smoke.wait_ready(proc, port, "/")
            finally:
                proc.kill()
                proc.wait()
        self.assertEqual(ready["ready_status"], 200)
        self.assertEqual(ready["ready_bytes"], 5)
        self.assertGreaterEqual(ready["ready_ms"], 0)

    def test_a_server_that_exits_before_answering_is_reported(self):
        with socket.socket() as probe:
            probe.bind((smoke.LOOPBACK, 0))
            port = probe.getsockname()[1]
        proc = subprocess.Popen([sys.executable, "-c", "raise SystemExit(3)"])
        with self.assertRaises(smoke.NotReady) as caught:
            smoke.wait_ready(proc, port, "/", timeout=5)
        self.assertIn("exited with 3 before readiness", str(caught.exception))

    def test_a_silent_listener_times_out(self):
        with socket.socket() as probe:
            probe.bind((smoke.LOOPBACK, 0))
            port = probe.getsockname()[1]
        proc = sleeping(30)
        try:
            with self.assertRaises(smoke.NotReady) as caught:
                smoke.wait_ready(proc, port, "/health", timeout=0.4)
        finally:
            proc.kill()
            proc.wait()
        self.assertIn("no sub-500 status on 127.0.0.1:{0}/health".format(port), str(caught.exception))

    def test_five_hundred_keeps_polling_then_fails(self):
        with server({"/": (503, b"later")}) as port:
            proc = sleeping(30)
            try:
                with self.assertRaises(smoke.NotReady) as caught:
                    smoke.wait_ready(proc, port, "/", timeout=0.4)
            finally:
                proc.kill()
                proc.wait()
        self.assertIn("last status: 503", str(caught.exception))


class Cleanup(unittest.TestCase):
    def test_stop_terminates_then_forgets_the_child(self):
        proc = sleeping(30)
        code = smoke.stop(proc)
        self.assertIsNotNone(proc.poll())
        self.assertEqual(code, proc.returncode)
        self.assertEqual(smoke.stop(proc), code)

    def test_stop_escalates_to_kill_for_a_child_that_ignores_sigterm(self):
        child = "import signal, sys, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); print('armed', flush=True)"
        proc = subprocess.Popen([sys.executable, "-c", child + "; time.sleep(30)"], stdout=subprocess.PIPE, text=True)
        self.assertEqual(proc.stdout.readline().strip(), "armed")
        try:
            code = smoke.stop(proc)
        finally:
            proc.stdout.close()
        self.assertEqual(code, -9)

    def test_listener_audit_reads_lsof_columns(self):
        text = ("COMMAND   PID USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME\n"
                "server  444   me    3u  IPv4 0x0000000000000000      0t0  TCP 127.0.0.1:18481 (LISTEN)\n"
                "server  444   me    4u  IPv4 0x0000000000000000      0t0  TCP 127.0.0.1:18481 (ESTABLISHED)\n"
                "server  444   me    5u  IPv6 0x0000000000000000      0t0  TCP 127.0.0.1:18481 (LISTEN)\n")
        self.assertEqual(smoke.parse_listeners(text), ["127.0.0.1:18481"])
        self.assertTrue(all(smoke._loopback(a) for a in smoke.parse_listeners(text)))

    def test_wildcard_and_public_addresses_are_not_loopback(self):
        for address, expected in (("*:18481", False), ("[::]:18481", False), ("0.0.0.0:18481", False),
                                  ("127.0.0.1:80", True), ("127.9.9.9:80", True), ("[::1]:80", True)):
            self.assertEqual(smoke._loopback(address), expected, address)


class Report(unittest.TestCase):
    def render(self, **overrides):
        report = {"schema": smoke.REPORT_SCHEMA, "ok": True, "stage": "complete",
                  "target": {"entry": "sample.main", "host": "127.0.0.1", "port": 18481, "path": "/",
                             "requests": 100, "warmup": 5},
                  "build": {"seconds": 1.5, "bytes": 1249571},
                  "launch": {"pid": 444, "ready_ms": 12.0, "ready_status": 200, "ready_bytes": 5,
                             "listeners": ["127.0.0.1:18481"], "loopback_only": True, "checked": True},
                  "warmup": {"issued": 5, "clean": 5},
                  "throughput": {"issued": 100, "responses": 100, "elapsed_s": 2.0, "req_per_s": 50.0},
                  "latency_ms": {"count": 100, "min": 0.5, "mean": 1.2, "median": 1.0, "p95": 2.0,
                                 "p99": 4.0, "max": 9.0},
                  "bytes": {"total": 500, "per_s": 250, "mean_per_response": 5.0, "max_per_response": 5},
                  "statuses": {"200": 100}, "errors": {"total": 0, "kinds": {}, "samples": []},
                  "cleanup": {"returncode": -15, "temp_removed": True}}
        report.update(overrides)
        return smoke.render(report)

    def test_text_summary_covers_every_measurement(self):
        text = self.render()
        for needle in ["sample.main", "GET / on 127.0.0.1:18481", "build", "1249571 bytes", "ready in 12.0 ms",
                       "loopback only", "warmup", "100/100 responses", "50.0 req/s", "p95 2", "p99 4",
                       "500 total", "errors    0", "temp removed True", "PASS sample.main"]:
            self.assertIn(needle, text, needle)

    def test_text_summary_shows_the_failure_and_its_output(self):
        text = self.render(ok=False, stage="smoke", errors={"total": 2, "kinds": {"status": 1, "connect": 1},
                                                            "samples": [{"kind": "connect", "detail": "refused"}]},
                          log_tail="panic: listener died")
        self.assertIn("errors    2", text)
        self.assertIn("status 1", text)
        self.assertIn("connect: refused", text)
        self.assertIn("panic: listener died", text)
        self.assertIn("FAIL sample.main", text)

    def test_text_summary_survives_a_run_that_never_launched(self):
        self.assertIn("FAIL sample.main", self.render(ok=False, stage="launch", error="binary exited",
                                                      log_tail="", build=None, launch=None, warmup=None,
                                                      throughput=None))


class ReleaseBinary(unittest.TestCase):
    """End to end over a real child process: build step faked, everything else exercised."""

    @unittest.skipUnless(shutil.which("blood"), "the blood toolchain is not on PATH")
    def test_a_failed_build_carries_the_compiler_output(self):
        with tempfile.TemporaryDirectory() as work:
            with self.assertRaises(smoke.SmokeError) as caught:
                smoke.build_release("no.such.entry", Path(work) / "server", Path(work) / "build.log")
            self.assertFalse((Path(work) / "server").exists())
        text = str(caught.exception)
        self.assertIn("exited 1", text)
        self.assertIn("no.such.entry", text)

    def setUp(self):
        self.original = smoke.build_release
        self.addCleanup(setattr, smoke, "build_release", self.original)
        for stale in Path(tempfile.gettempdir()).glob("bloodline-smoke-*"):
            self.fail("a previous smoke run leaked {0}".format(stale))

    def free_port(self):
        with socket.socket() as probe:
            probe.bind((smoke.LOOPBACK, 0))
            return probe.getsockname()[1]

    def test_a_serving_binary_passes_and_leaves_nothing_behind(self):
        port = self.free_port()
        smoke.build_release = stub_build(port=port, status=200, body="hello")
        report = smoke.run("sample.main", port, "/", 4)
        self.assertTrue(report["ok"], report)
        self.assertEqual(report["stage"], "complete")
        self.assertEqual(report["build"]["bytes"] > 0, True)
        self.assertEqual(report["launch"]["ready_status"], 200)
        self.assertEqual(report["statuses"], {"200": 4})
        self.assertEqual(report["errors"]["total"], 0)
        self.assertEqual(report["latency_ms"]["count"], 4)
        self.assertEqual(report["bytes"]["total"], 20)
        self.assertTrue(report["cleanup"]["temp_removed"])
        if report["launch"]["checked"]:
            self.assertTrue(report["launch"]["loopback_only"])
            self.assertEqual(report["launch"]["listeners"], ["127.0.0.1:{0}".format(port)])
        self.assertNotIn(tempfile.gettempdir(), json.dumps(report))
        self.assertEqual(list(Path(tempfile.gettempdir()).glob("bloodline-smoke-*")), [])

    def test_a_guarded_path_fails_with_status_errors(self):
        port = self.free_port()
        smoke.build_release = stub_build(port=port, status=401, body="denied")
        report = smoke.run("sample.main", port, "/", 3)
        self.assertFalse(report["ok"])
        self.assertEqual(report["stage"], "smoke")
        self.assertEqual(report["launch"]["ready_status"], 401)
        self.assertEqual(report["errors"]["kinds"], {"status": 3})
        self.assertTrue(report["cleanup"]["temp_removed"])
        self.assertIn("GET / -> 401", json.dumps(report["errors"]["samples"]))
        self.assertNotIn("ok: built", report["log_tail"])

    def test_a_binary_that_dies_at_startup_fails_readiness(self):
        port = self.free_port()
        smoke.build_release = exit_build()
        report = smoke.run("sample.main", port, "/", 3)
        self.assertFalse(report["ok"])
        self.assertEqual(report["stage"], "readiness")
        self.assertIn("exited with 3 before readiness", report["error"])
        self.assertEqual(report["cleanup"]["returncode"], 3)
        self.assertTrue(report["cleanup"]["temp_removed"])

    def test_main_reports_the_release_run_and_exit_code(self):
        port = self.free_port()
        smoke.build_release = stub_build(port=port, status=200, body="hello")
        code, out, err = capture(["--entry", "sample.main", "--port", str(port), "--path", "/",
                                  "--requests", "3", "--json"])
        self.assertEqual(code, 0, err)
        report = json.loads(out)
        self.assertEqual(report["schema"], smoke.REPORT_SCHEMA)
        self.assertEqual(report["target"], {"entry": "sample.main", "host": "127.0.0.1", "port": port,
                                            "path": "/", "requests": 3, "warmup": 3})
        self.assertTrue(report["ok"])
        code, out, err = capture(["--entry", "sample.main", "--port", str(port), "--requests", "2"])
        self.assertEqual(code, 0)
        self.assertIn("PASS sample.main", out)

    def test_a_busy_port_stops_the_gate_before_any_build(self):
        with socket.socket() as busy:
            busy.bind((smoke.LOOPBACK, 0))
            busy.listen()
            port = busy.getsockname()[1]
            called = []
            smoke.build_release = lambda *args: called.append(args)
            code, out, err = capture(["--entry", "sample.main", "--port", str(port), "--json"])
        self.assertEqual(code, 2)
        self.assertEqual(out, "")
        self.assertIn("is busy", err)
        self.assertEqual(called, [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
