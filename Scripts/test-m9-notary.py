#!/usr/bin/env python3
"""Offline control-flow tests only. No network, credentials, real identity or Apple submission."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

# In this isolated copy, PATH contains only local stubs and the basic filesystem utilities.
# This cannot invoke the real signing, upload, stapling or trust commands.
stub = r'''#!/bin/bash
set -eu
tool=${0##*/}
echo "$tool $*" >> "$LOG"
case "$tool" in
security) echo " 1) TEST \"$FLOPPY_DEVELOPER_ID\"" ;;
m9-release.py)
    [[ $FAIL != evidence ]] || exit 1
    echo '{}' > "$4" ;;
build.sh)
    mkdir -p "$FLOPPY_DIST/Floppy.app/Contents"
    touch "$FLOPPY_DIST/"{floppy-agent,floppy-recover} ;;
m9-audit.py) [[ $FAIL != identity ]] ;;
ditto)
    if [[ $1 == -c ]]; then touch "$5"; else cp -R "$1" "$2"; fi ;;
xcrun)
    case "$1:$2" in
    --find:*) exit 0 ;;
    notarytool:submit)
        test -f "$3"
        [[ "$4" == --keychain-profile && "$5" == TEST && "$6" == --wait ]]
        status=Accepted
        if [[ "$3" == *.dmg ]]; then label=image; else label=app; fi
        if [[ $FAIL == "$label" ]]; then status=Invalid; fi
        echo "{\"id\":\"synthetic\",\"status\":\"$status\"}" ;;
    notarytool:log) [[ "$3" == synthetic ]]; touch "$6" ;;
    stapler:staple) [[ $FAIL != staple ]] ;;
    stapler:validate) [[ $FAIL != validate ]] ;;
    *) exit 4 ;;
    esac ;;
syspolicy_check) [[ $FAIL != policy ]] ;;
package-dmg.sh)
    version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
    touch "$FLOPPY_DIST/Floppy-$version.dmg" ;;
esac
'''

def main():
    source = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix="Floppy-Notary-") as tmp:
        root = Path(tmp)
        scripts, tools, log = root/"Scripts", root/"tools", root/"calls"
        scripts.mkdir()
        tools.mkdir()
        for name in ("m9-distribute.sh", "Info.plist"):
            shutil.copy2(source/name, scripts/name)
        for name in ("mkdir", "mktemp", "dirname", "grep", "tee", "cp", "touch", "rm", "plutil",
                     "shasum", "perl"):
            (tools/name).symlink_to(shutil.which(name))
        for folder, names in [
            (tools, ("security", "xcrun", "syspolicy_check", "ditto", "codesign", "spctl", "hdiutil")),
            (scripts, ("build.sh", "m9-release.py", "m9-audit.py", "package.sh", "verify-artifacts.sh",
                       "package-dmg.sh"))
        ]:
            for name in names:
                path = folder/name
                path.write_text(stub)
                path.chmod(0o700)
        for failure in ("evidence", "identity", "app", "staple", "validate", "policy", "image", "none"):
            log.write_text("")
            env = dict(PATH=str(tools), LOG=str(log), TMPDIR=tmp, FAIL=failure, FLOPPY_M9_LOW_PRIORITY="1",
                       FLOPPY_DEVELOPER_ID="Developer ID Application: Fixture", FLOPPY_NOTARY_PROFILE="TEST",
                       FLOPPY_GOOGLE_DESKTOP_CLIENT=str(scripts/"Info.plist"))
            result = subprocess.run([scripts/"m9-distribute.sh", "--submit", "review.json"],
                                    cwd=tmp, env=env, text=True, capture_output=True, timeout=25)
            calls = log.read_text()
            sent = calls.count("xcrun notarytool submit")
            expected = 0 if failure in ("evidence", "identity") else (2 if failure in ("image", "none") else 1)
            if (result.returncode == 0) != (failure == "none") or sent != expected or (
                    calls.count("xcrun notarytool log") != sent):
                raise RuntimeError((failure, calls, result.stdout, result.stderr))
            if failure == "none":
                if not (calls.count("xcrun stapler validate") == 2 and calls.count("spctl --assess") == 2
                        and calls.index("syspolicy_check") < calls.index("package.sh")
                        and calls.index("package-dmg.sh") < calls.rindex("xcrun notarytool submit")):
                    raise RuntimeError("Unexpected verification order")
            print("PASS simulated Apple workflow only ·", failure)

if __name__ == "__main__":
    main()
