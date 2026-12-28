"""Real compiler integration in a disposable workspace."""

import http.client
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def wait_for(name):
    end = time.monotonic() + 45
    while time.monotonic() < end and proc.poll() is None:
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
        try:
            conn.request("GET", "/items/42")
            if (
                conn.getresponse().read()
                == ('{"id":42,"name":"' + name + '"}').encode()
            ):
                return
        except OSError:
            pass
        finally:
            conn.close()
        time.sleep(0.1)
    raise RuntimeError("missing expected response " + name)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    for folder in ["bloodline", "sample", "plain"]:
        shutil.copytree(folder, root / folder)
    for file in ["workspace.blood", "package.lock"]:
        shutil.copy(file, root)
    subprocess.run(["blood", "pkg", "fetch"], cwd=root, check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    proc = subprocess.Popen(
        [sys.executable, Path("tools/reload.py").resolve(), "--port", str(port)],
        cwd=root,
    )
    try:
        wait_for("Ada")
        src = root / "sample/catalog.blood"
        original = src.read_text()
        src.write_text(original + "\nnot valid Blood\n")
        time.sleep(2)
        wait_for("Ada")
        src.write_text(original.replace('"Ada"', '"Eve"'))
        wait_for("Eve")
    finally:
        proc.terminate()
        proc.wait(20)
print("Working response retained across failed build and replaced after edit")
