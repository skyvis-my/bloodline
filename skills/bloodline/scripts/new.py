"""Create a standalone workspace from this skill and a matching Bloodline checkout."""
import argparse
from pathlib import Path
import shutil

skill = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("destination", type=Path, help="new directory with an existing parent")
parser.add_argument("--source", type=Path, default=skill.parent.parent,
                    help="Bloodline checkout when the skill is installed separately")
args = parser.parse_args()
source = args.source.resolve()
library = source / "bloodline"
files = sorted(library.glob("*.blood"))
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
shutil.copyfile(source / "LICENSE", dest / "bloodline" / "LICENSE")
shutil.copyfile(source / "package.lock", dest / "package.lock")
print(f"Created {dest.resolve()} with a local snapshot of {library}")
