#!/usr/bin/env python3
"""Offline regression tests for the shell wrapper. Never launch the real app or use a network."""
import hashlib
import os
import plistlib
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
EXECUTABLE = "Floppy.app/Contents/MacOS/Floppy"
DIGEST = "d3985ea5e9077ed524c131d6884953fd06efff2da7ba5b0012a2eba41486d313"
# Only relay scripted input. Opening the marker tells the parent that Bash has
# started the subprocess, so an in-place script edit happens at the right time.
RELAY = r"""
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    if (argc != 2 || strcmp(argv[1], "--public-multi-gib") != 0) return 3;
    FILE *ready = fopen("fixture-ready", "wx");
    if (!ready) return 4;
    fclose(ready);
    int c;
    while ((c = getchar()) != EOF) putchar(c);
    return getenv("FIXTURE_FAIL") ? 9 : 0;
}
"""


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def manifest(folder, name, item):
    digest = hashlib.sha256((folder / item).read_bytes()).hexdigest()
    (folder / name).write_text(f"{digest}  {item}\n")


def run(root):
    scripts = root / "Scripts"
    scripts.mkdir()
    wrapper = scripts / "release-internet.sh"
    bundle = root / "test release"
    app = bundle / "Floppy.app"
    (app / "Contents/MacOS").mkdir(parents=True)
    scratch = root / "scratch"
    scratch.mkdir()
    plist = plistlib.loads((SCRIPTS / "Info.plist").read_bytes())
    version = plist["CFBundleShortVersionString"]
    plist["CFBundleIdentifier"] = "local.floppy.wrapperfixture"
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(plist))
    subprocess.run(["xcrun", "clang", "-x", "c", "-", "-o", bundle / EXECUTABLE],
                   input=RELAY, text=True, check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
    archive = bundle / "Floppy-Mac.zip"
    subprocess.run(["ditto", "-c", "-k", "--keepParent", app, archive], check=True)
    pristine = archive.read_bytes()
    manifest(bundle, "SHA256SUMS", EXECUTABLE)
    manifest(bundle, "Archives.sha256", archive.name)
    # Synthetic protocol lines for the offline parser only. Suppress all fixture output.
    sample = (f"Public read using Floppy {version} (release). Anonymous HTTPS only.\n"
              "Simulated process loss at 33554432\n"
              "Starting at 33554432 / 3896346349 bytes\n"
              "PASS Google public HTTPS download 3896346349 bytes, process exit and HTTP 206 "
              f"restart at 33554432, fixture SHA-256 {DIGEST}. Offline fixture.\n")

    def case(name, payload=sample, *, success=False, edit=False, fail=False, corrupt=False, mismatch=False):
        shutil.copy2(SCRIPTS / wrapper.name, wrapper)
        archive.write_bytes(pristine)
        config = dict(plist)
        if mismatch:
            config["CFBundleVersion"] = "wrong"
        (scripts / "Info.plist").write_bytes(plistlib.dumps(config))
        marker = root / "fixture-ready"
        marker.unlink(missing_ok=True)
        env = dict(PATH=os.environ["PATH"], HOME=str(root), FLOPPY_DIST=str(bundle),
                   TMPDIR=str(scratch))
        if fail:
            env["FIXTURE_FAIL"] = "1"
        with subprocess.Popen(["/bin/bash", wrapper], cwd=root, env=env, text=True,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT) as proc:
            try:
                deadline = time.monotonic() + 10
                while not marker.exists() and proc.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.02)
                require(marker.exists() == (not mismatch), name + " failed its launch check")
                if edit:
                    # Truncate and rewrite the same inode, including invalid trailing syntax.
                    wrapper.write_text("\n" * 16384 + 'echo "unterminated\n')
                if corrupt:
                    with archive.open("ab") as stream:
                        stream.write(b"altered during the run")
                output, _ = proc.communicate(payload, timeout=10)
            finally:
                if proc.poll() is None:
                    proc.kill()
        passed = "PASS release application unchanged after public read" in output
        require("unexpected EOF" not in output, name + " reread the script")
        require((proc.returncode == 0) == success and passed == success, name + " gave wrong status")
        require(not list(scratch.iterdir()), name + " left temporary files")
        print("PASS offline wrapper fixture", name)

    case("in-place edit during execution", success=True, edit=True)
    case("unchanged execution", success=True)
    case("nonzero diagnostic exit despite success text", fail=True)
    case("incomplete output", sample.split("PASS Google")[0])
    case("wrong restart offset", sample.replace("Starting at 33554432", "Starting at 0"))
    case("wrong digest", sample.replace(DIGEST, "0" * 64))
    case("debug output", sample.replace("(release)", "(debug)"))
    case("wrong build rejected before launch", mismatch=True)
    case("changed ZIP rejected after execution", corrupt=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="Floppy wrapper test ") as folder:
        run(Path(folder))
