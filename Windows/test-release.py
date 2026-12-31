"""Exercise the packaged runtime and the source archive in a disposable tree."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--previous", type=Path, required=True,
                    help="Trusted prior portable ZIP or extracted resources/app/app directory")
args = parser.parse_args()
dist = Path("../dist/Windows")


def unpack(archive, destination, prefix, scripts_only=False):
    with ZipFile(archive) as bundle:
        for member in bundle.namelist():
            if not member.startswith(prefix):
                continue
            if ".." in Path(member).parts or "\\" in member or ":" in member:
                raise ValueError("Invalid archive member")
            if scripts_only and (Path(member).parent.as_posix() != prefix.rstrip("/") or not member.endswith(".js")):
                continue
            bundle.extract(member, destination)


with TemporaryDirectory(dir="build") as temporary:
    base = Path(temporary).resolve()
    package = base / "current/Floppy/resources/app"
    old = args.previous.resolve()
    if old.is_file():
        prefix = "Floppy/resources/app/app/"
        unpack(old, base / "previous", prefix, True)
        old = base / "previous" / prefix
    for source in ["state.js", "transfers.js", "files.js"]:
        if not (old / source).is_file():
            raise ValueError("Missing previous app module " + source)
    unpack(dist / "Floppy-Windows-x64.zip", base / "current", "Floppy/resources/app/")
    unpack(dist / "Floppy-Windows-Source.zip", base / "sources", "Floppy/")
    sources = base / "sources/Floppy"
    (sources / "Windows/licensing").rename(package / "licensing")
    (sources / "Windows/tests").rename(package / "tests")
    for folder in ["Scripts", "Samples", "Companion", "Sources"]:
        (sources / folder).rename(package.parent / folder)
    (package / "build").mkdir()
    helper = "floppy-drive.exe" if os.name == "nt" else "test-drive"
    shutil.copy2(Path("build") / helper, package / "build" / helper)
    state = base / "state"
    state.mkdir()
    (state / "upgrade-fixture.flag").touch()
    for phase in ["seed", "upgrade", "rollback", "removed"]:
        app = package / "app" if phase == "upgrade" else old
        subprocess.run(["node", package / "tests/upgrade.js", app, state, phase], check=True)
    tests = sorted((package / "tests").glob("*.test.js"))
    if not tests:
        raise ValueError("Packaged tests are missing")
    subprocess.run(["node", "--test", *tests], check=True, cwd=package)
