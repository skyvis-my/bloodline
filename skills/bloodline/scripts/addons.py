"""Install selected Bloodline source modules into a vendored framework snapshot."""
import argparse
from pathlib import Path

NAMES = ("cache", "compression", "observability", "proxy", "receipts", "sensitive", "webhooks", "weighted-quota")
SOURCE = Path(__file__).resolve().parents[3]


def files(name):
    base = "addon_" + name.replace("-", "_")
    return (base + ".blood", base + "_tests.blood")


def validate(names):
    unknown = set(names).difference(NAMES)
    if unknown:
        raise ValueError("Unknown add-on " + ", ".join(sorted(unknown)))
    if "webhooks" in names and "receipts" not in names:
        raise ValueError("webhooks requires receipts. Enable both explicitly or disable webhooks first.")


def sources(source, names):
    result = {}
    for name in sorted(names):
        for filename in files(name):
            path = source / "addons" / name / filename
            if path.is_symlink() or not path.is_file():
                raise ValueError(f"Missing add-on source {path}")
            result[filename] = path.read_bytes()
    return result


def configure(root, action, names, source=SOURCE):
    library = root / "bloodline"
    if library.is_symlink() or not (library / "main.blood").is_file():
        raise ValueError("Expected a local bloodline/ library in this workspace.")
    enabled = set()
    for name in NAMES:
        targets = [library / f for f in files(name)]
        if any(p.is_symlink() or (p.exists() and not p.is_file()) for p in targets):
            raise ValueError(f"Unexpected file type for {name}")
        if all(p.exists() for p in targets):
            enabled.add(name)
        elif any(p.exists() for p in targets):
            raise ValueError(f"Incomplete add-on {name}. Restore its files before continuing.")
    if action == "list":
        if names:
            raise ValueError("list takes no add-on names")
        for name in NAMES:
            state = "enabled" if name in enabled else "disabled"
            requirement = " (requires receipts)" if name == "webhooks" else ""
            print(f"{name}: {state}{requirement}")
        return
    if not names:
        raise ValueError("Name at least one add-on")
    requested = set(names)
    if not requested.issubset(NAMES):
        raise ValueError("Unknown add-on. Run bloodline-cli addons list.")
    desired = enabled | requested if action == "enable" else enabled - requested
    validate(desired)
    changes = sources(source, enabled ^ desired)
    if action == "disable":
        for filename, data in changes.items():
            if (library / filename).read_bytes() != data:
                raise ValueError(f"Refusing to delete modified {filename}")
    changed = []
    try:
        for filename, data in changes.items():
            target = library / filename
            if action == "enable":
                with target.open("xb") as stream:
                    changed.append(target)
                    stream.write(data)
            else:
                target.unlink()
                changed.append(target)
    except OSError:
        for target in reversed(changed):
            if action == "enable":
                target.unlink(missing_ok=True)
            else:
                target.write_bytes(changes[target.name])
        raise
    print("Enabled add-ons: " + (", ".join(sorted(desired)) or "none"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("list", "enable", "disable"))
    parser.add_argument("names", nargs="*", metavar="ADDON")
    args = parser.parse_args()
    try:
        configure(Path.cwd(), args.action, args.names)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
