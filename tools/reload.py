"""Build on edit. Leave the last working binary running on compiler errors."""

import argparse
import os
import signal
import subprocess as sp
import tempfile
import time
from pathlib import Path


def snapshot():
    files = [Path("workspace.blood"), Path("package.lock")]
    files += [
        p
        for root in Path(".").iterdir()
        if root.is_dir()
        and not root.name.startswith(".")
        and root.name != "bin"
        and (root / "package.blood").exists()
        for p in root.rglob("*.blood")
    ]
    versions = []
    for p in files:
        try:
            stat = p.stat()
        except FileNotFoundError:
            continue
        versions.append((p, stat.st_mtime_ns, stat.st_size))
    return sorted(versions)


def stop(proc):
    if proc is not None and proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(6)
        except sp.TimeoutExpired:
            proc.kill()
            proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("entry", nargs="?", default="sample.catalog.main")
    parser.add_argument("--port", type=int)
    args = parser.parse_args()
    if not Path("workspace.blood").is_file():
        parser.error("run at the workspace root")
    if args.port is not None and not 0 < args.port < 65536:
        parser.error("invalid port")
    requested = False

    def shutdown(*_):
        nonlocal requested
        requested = True

    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, shutdown)
    previous = proc = None
    with tempfile.TemporaryDirectory() as tmp:
        try:
            while not requested:
                state = snapshot()
                if state != previous:
                    time.sleep(0.12)
                    if snapshot() != state:
                        continue
                    previous = state
                    path = Path(tmp) / "candidate"
                    result = sp.run(
                        ["blood", "build", args.entry, "--dev", "-o", path], check=False
                    )
                    if result.returncode == 0 and not requested and state == snapshot():
                        stop(proc)
                        active = Path(tmp) / "active"
                        os.replace(path, active)
                        proc = sp.Popen(
                            [active] + ([str(args.port)] if args.port else [])
                        )
                        print("Started", args.entry, proc.pid, flush=True)
                if proc and proc.poll() is not None:
                    print(
                        "Server exited",
                        proc.returncode,
                        "waiting for another edit",
                        flush=True,
                    )
                    proc = None
                time.sleep(0.25)
        finally:
            stop(proc)


if __name__ == "__main__":
    main()
