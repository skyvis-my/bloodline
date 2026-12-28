"""Create a standalone workspace from this skill and a matching Bloodline checkout."""
import argparse
from pathlib import Path
import shutil
import addons

skill = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("destination", type=Path, help="new directory with an existing parent")
parser.add_argument("--source", type=Path, default=skill.parent.parent,
                    help="Bloodline checkout when the skill is installed separately")
parser.add_argument("--with", dest="addons", action="append", default=[], choices=addons.NAMES,
                    help="include one optional module, repeat for more")
args = parser.parse_args()
source = args.source.resolve()
library = source / "bloodline"
files = sorted(p for p in library.glob("*.blood") if not p.name.startswith("addon_"))
try:
    addons.validate(args.addons)
    selected = addons.sources(source, set(args.addons))
except (OSError, ValueError) as exc:
    parser.error(str(exc))
for needed in [library / "package.blood", library / "main.blood", library / "input.blood",
               library / "observe.blood", source / "LICENSE", source / "package.lock"]:
    if not needed.is_file():
        parser.error(f"Missing {needed}. Use --source with a matching checkout.")
dest = args.destination
if dest.exists() or dest.is_symlink() or not dest.parent.is_dir():
    parser.error("Choose an unused directory name inside an existing parent.")
shutil.copytree(skill / "assets" / "starter", dest)
(dest / "bloodline").mkdir()
for path in files:
    shutil.copyfile(path, dest / "bloodline" / path.name)
for filename, data in selected.items():
    (dest / "bloodline" / filename).write_bytes(data)
shutil.copyfile(source / "LICENSE", dest / "bloodline" / "LICENSE")
shutil.copyfile(source / "package.lock", dest / "package.lock")
print(f"Created {dest.resolve()} with a local snapshot of {library}")
