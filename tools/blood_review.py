"""Check reviewed Blood inputs and optionally refresh upstream notice metadata."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
FEED = "https://api.github.com/repos/anomalyco/blood/security-advisories?per_page=100"


def check_inputs(review, root, version):
    if version != review["toolchain"]:
        raise ValueError("Blood toolchain changed since review")
    if set(review["inputs"]) != {"package.lock", "workspace.blood", "bloodline/package.blood"}:
        raise ValueError("Incomplete dependency inventory")
    for name, digest in review["inputs"].items():
        if hashlib.sha256((root / name).read_bytes()).hexdigest() != digest:
            raise ValueError(f"Dependency review required for {name}")


def check_feed(review, rows):
    if not isinstance(rows, list) or not rows or len(rows) >= 100:
        raise ValueError("Empty or potentially partial upstream feed, review manually")
    current = {r["ghsa_id"]: r["updated_at"] for r in rows}
    if len(current) != len(rows):
        raise ValueError("Duplicate upstream notice")
    previous = review["advisories"]
    changed = sorted(k for k in current.keys() | previous.keys() if current.get(k) != previous.get(k))
    if changed:
        raise ValueError("Review upstream changes before updating the snapshot: " + ", ".join(changed))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="check public Blood advisory metadata")
    parser.add_argument("--notices-only", action="store_true", help="refresh notices without a compiler")
    args = parser.parse_args()
    review = json.loads((ROOT / "security/blood-review.json").read_text())
    if not args.notices_only:
        version = subprocess.check_output(["blood", "--version"], text=True)
        found = re.match(r"blood (\S+)", version)
        check_inputs(review, ROOT, found[1] if found else "")
        print("Reviewed toolchain and dependency files match.")
    if args.live or args.notices_only:
        with urlopen(FEED, timeout=20) as response:
            check_feed(review, json.load(response))
        print(f"Upstream notices match the {len(review['advisories'])} reviewed records.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Blood review incomplete: {error}")
