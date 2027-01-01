#!/usr/bin/env python3
"""Check every shipped Mach-O slice and the resources that cross the Mac release boundary."""
import json
from pathlib import Path
import os
import plistlib
import subprocess
import sys
import zipfile

def require(value, label):
    if not value:
        raise SystemExit("HOLD · " + label)

def output(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT)

root = Path(os.environ["FLOPPY_DIST"])
app = root / "Floppy.app"
contents = app / "Contents"
info = Path("Scripts/Info.plist").read_bytes()
require((contents/"Info.plist").read_bytes() == info, "app manifest differs from source")
minimum = plistlib.loads(info)["LSMinimumSystemVersion"]
res = contents / "Resources"
tools = contents / "MacOS"
distribution = sys.argv[1:] == ["--distribution"]
configured = sys.argv[1:] == ["--configured"]
require(distribution or configured or not sys.argv[1:], "unknown review mode")
subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", app], check=True)
require(all(not f.is_symlink() for f in app.rglob("*")), "bundle contains links")
require({f.name for f in contents.iterdir()} == {"Info.plist", "MacOS", "Resources", "_CodeSignature"}, "unexpected bundle entries")
require({f.name for f in tools.iterdir()} == {"Floppy", "rclone", "floppy-agent", "floppy-studio"}, "unexpected executables")
allowed = {"Floppy.icns", "FloppyBird.png", "FloppySmall.png", "UpdateKey.txt", "GoogleLight.png", "GoogleDark.png", "Microsoft.svg", "Notices.txt",
           "Floppy-Recovery.html", "Floppy-Tabs.zip", "Floppy-Desktop.zip", "Floppy.mcpb"}
allowed.update(p.name for p in Path("Sources/Floppy/Resources").glob("*.jpg"))
if distribution:
    allowed.update({"GoogleDesktop.json", "PlacementStages.json"})
    require((res / "PlacementStages.json").read_bytes() == Path(os.environ["FLOPPY_STAGES"]).read_bytes(),
            "placement stages changed")
if configured or distribution:
    allowed.add("GoogleDesktop.json")
    client = json.loads((res/"GoogleDesktop.json").read_bytes())
    require(set(client) == {"installed"} and set(client["installed"]) == {"client_id", "client_secret"},
            "unexpected OAuth material")
require({p.name for p in res.iterdir()} == allowed, "check resource allowlist and desktop client")
with zipfile.ZipFile(res/"Floppy-Tabs.zip") as extension:
    manifest = json.loads(extension.read("manifest.json"))
    require(not any(key in manifest for key in ("host_permissions", "background", "content_scripts", "optional_host_permissions")),
            "browser background or site access changed")
    require(set(manifest["permissions"]) == {"activeTab", "scripting"} and manifest["optional_permissions"] == ["tabs"],
            "browser permissions changed")
for plugin, agent in (("Floppy-Desktop.zip", "floppy-agent"), ("Floppy.mcpb", "server/floppy-agent")):
    with zipfile.ZipFile(res/plugin) as archive:
        require(archive.read(agent) == (root/"floppy-agent").read_bytes(), "agent signature differs in archive")
print("PASS signed resource allowlist, helper inventory, agent identity and browser permissions")
expected_entitlements = plistlib.loads(Path("Scripts/Floppy.entitlements").read_bytes())
require(expected_entitlements == {"com.apple.security.automation.apple-events": True}, "unexpected entitlement")
for path in (app, tools/"rclone", tools/"floppy-agent", tools/"floppy-studio", root/"floppy-agent", root/"floppy-recover"):
    binary = tools/"Floppy" if path == app else path
    require(set(output("xcrun", "lipo", "-archs", binary).split()) == {b"arm64", b"x86_64"}, "missing universal slice")
    build = [line.strip() for line in output("xcrun", "vtool", "-show-build", binary).decode().splitlines()]
    require(build.count("platform MACOS") == 2 and build.count("minos " + minimum) == 2,
            "unexpected platform or minimum version for " + path.name)
    subprocess.run(["codesign", "--verify", "--strict", "--all-architectures", path], check=True)
    for arch in ("arm64", "x86_64"):
        details = output("codesign", "--display", "--arch", arch, "--verbose=4", path).decode().splitlines()
        require(any("runtime" in line and "flags=" in line for line in details), "missing hardened runtime")
        if distribution:
            require("Authority=" + os.environ["FLOPPY_DEVELOPER_ID"] in details and
                    any(s.startswith("Timestamp=") for s in details), "missing Developer ID or timestamp")
        else:
            require("Signature=adhoc" in details, "unexpected signing authority")
        blob = subprocess.check_output(["codesign", "--display", "--arch", arch, "--entitlements", "-", "--xml", path],
                                       stderr=subprocess.DEVNULL)
        require((plistlib.loads(blob) if blob else {}) == (expected_entitlements if path == app else {}),
                "entitlements differ")
    print("PASS both architectures, hardened runtime and minimal entitlements ·", path.name)
print("PASS minimum macOS", minimum, "for both slices of all shipped executables")
print("PASS distribution identity and timestamps" if distribution else "AD HOC · no notarization · Google client " + ("included" if configured else "omitted"))
