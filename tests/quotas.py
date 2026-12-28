"""Check a shared mTLS admission window with two independent gateway processes."""

import http.client
import os
import secrets
import socket
import subprocess as sp
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path


def sign(*args):
    sp.run(["openssl", *args], cwd=folder, check=True, capture_output=True)


def launch(binary, env, *args):
    proc = sp.Popen([binary, *args], env=env)

    def stop():
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()

    stack.callback(stop)
    return proc


def call(port, path):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=4)
    try:
        conn.request("GET", path, headers={"X-Api-Key": key})
        res = conn.getresponse()
        res.read()
        return res.status
    finally:
        conn.close()


with ExitStack() as stack:
    folder = Path(stack.enter_context(tempfile.TemporaryDirectory()))
    with ExitStack() as reserved:
        sockets = [reserved.enter_context(socket.socket()) for _ in range(4)]
        for s in sockets:
            s.bind(("127.0.0.1", 0))
        worker, quota, a, b = [s.getsockname()[1] for s in sockets]
    sign(
        "req",
        "-x509",
        "-newkey",
        "rsa:2048",
        "-nodes",
        "-subj",
        "/CN=Test CA",
        "-keyout",
        "ca.key",
        "-out",
        "ca.crt",
        "-days",
        "1",
        "-addext",
        "basicConstraints=critical,CA:TRUE",
    )
    for role, usage in (("quota", "serverAuth"), ("gateway", "clientAuth")):
        sign(
            "req",
            "-new",
            "-newkey",
            "rsa:2048",
            "-nodes",
            "-subj",
            "/CN=" + role,
            "-keyout",
            role + ".key",
            "-out",
            role + ".csr",
        )
        (folder / "ext").write_text(
            f"subjectAltName=IP:127.0.0.1\nextendedKeyUsage={usage}\n"
        )
        sign(
            "x509",
            "-req",
            "-in",
            role + ".csr",
            "-CA",
            "ca.crt",
            "-CAkey",
            "ca.key",
            "-CAcreateserial",
            "-out",
            role + ".crt",
            "-days",
            "1",
            "-extfile",
            "ext",
        )
    key = secrets.token_hex(32)
    (folder / "api").write_text(key)
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLOODLINE_")}
    env.update(BLOODLINE_TENANT="test", BLOODLINE_QUOTA_CA=str(folder / "ca.crt"))
    address = f"127.0.0.1:{quota}"
    launch(sys.argv[1], env, str(worker))
    authority = launch(
        sys.argv[2],
        dict(
            env,
            BLOODLINE_QUOTA_LISTEN=address,
            BLOODLINE_PER_SECOND="1",
            BLOODLINE_QUOTA_KEY=str(folder / "quota.key"),
            BLOODLINE_QUOTA_CERT=str(folder / "quota.crt"),
        ),
    )
    for port in [a, b]:
        launch(
            sys.argv[2],
            dict(
                env,
                BLOODLINE_QUOTA_URL="https://" + address,
                BLOODLINE_PORT=str(port),
                BLOODLINE_WORKERS=str(worker),
                BLOODLINE_KEY_FILE=str(folder / "api"),
                BLOODLINE_QUOTA_KEY=str(folder / "gateway.key"),
                BLOODLINE_QUOTA_CERT=str(folder / "gateway.crt"),
            ),
        )
    end = time.monotonic() + 10
    while time.monotonic() < end:
        try:
            if all(call(p, "/health/ready") == 200 for p in (a, b)):
                break
        except ConnectionRefusedError:
            pass
        time.sleep(0.05)
    result = [call(p, "/items/42") for p in (a, b)]
    time.sleep(1.05)
    result.append(call(b, "/items/42"))
    authority.terminate()
    authority.wait(5)
    result.append(call(a, "/items/42"))
    if result != [200, 429, 200, 503]:
        raise RuntimeError(result)
    print("Shared mTLS quota, reset and authority loss passed", result)
