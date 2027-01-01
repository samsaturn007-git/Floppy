"""Check the exact installer payload, app sources, architecture and helpers."""
import hashlib
import json
from xml.etree import ElementTree as ET
import struct
import zipfile
from pathlib import Path

dist = Path("../dist/Windows")
setup = (dist / "Floppy-Setup-x64.exe").read_bytes()
archive = dist / "Floppy-Windows-x64.zip"
payload = archive.read_bytes()
offset = setup.find(payload[:4096])
assert offset > 0 and setup[offset:offset + len(payload)] == payload, "installer payload differs"
del payload


def pe(binary, subsystem=None):
    assert binary[:2] == b"MZ"
    base = struct.unpack_from("<I", binary, 60)[0]
    assert binary[base:base + 6] == b"PE\x00\x00\x64\x86"
    if subsystem is not None:
        assert struct.unpack_from("<H", binary, base + 24 + 68)[0] == subsystem


pe(setup, 2)
assert Path("maintain.ps1").read_bytes() in setup
assert Path("app/explorer.ps1").read_bytes() in setup
del setup
private = (".db", ".floppykit", ".conf", ".env", ".pfx", ".p12", ".key", ".pem")
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    assert len(set(x.lower() for x in z.namelist())) == len(z.namelist())
    for name in ("Floppy", "floppy-drive", "floppy-agent", "floppy-recover", "floppy-cloud"):
        content = z.read("Floppy/" + name + ".exe")
        pe(content, 2 if name == "Floppy" else 3)
        assert content == Path(f"build/Floppy/{name}.exe").read_bytes(), name
    content = z.read("Floppy/floppy-cloud.exe")
    for api in (b"CfUpdatePlaceholder", b"CfConnectSyncRoot", b"CfRegisterSyncRoot", b"CfCreatePlaceholders", b"CfExecute",
                b"CfReportProviderProgress", b"CfUpdateSyncProviderStatus", b"CfGetPlaceholderInfo", b"CfSetPinState", b"CfHydratePlaceholder", b"CfDehydratePlaceholder"):
        assert api in content, api
    prefix = "Floppy/resources/app/"
    assert not any("/licensing/" in name or "Explorer-layout.msix" in name for name in z.namelist())
    package = json.loads(z.read(prefix + "package.json"))
    assert package["windowsVersion"] == ET.parse("native/AppxManifest.xml").find("{*}Identity").get("Version")
    assert package["version"] == json.loads(Path("package-lock.json").read_text())["version"]
    pe(z.read(prefix + "app/assets/koffi/build/koffi/win32_x64/koffi.node"))
    for asset in ("UpdateKey.txt", "FloppySmall.png", "qpdf.js", "qpdf-LICENSE", "documents.cjs", "mailbox.cjs", "fonts.cjs", "Additional-notices.txt"):
        assert z.getinfo(prefix + "app/assets/" + asset).file_size > 0, asset
    for script in ("latin", "latin-ext", "greek", "greek-ext", "cyrillic", "cyrillic-ext", "vietnamese", "devanagari"):
        assert z.read(prefix + "app/assets/Noto-" + script + ".woff")[:4] == b"wOFF"
    for script in ("bengali", "gujarati", "tamil", "telugu", "thai"):
        assert z.read(prefix + "app/assets/Noto-" + script + ".ttf")[:4] == b"\x00\x01\x00\x00"
    notices = z.read(prefix + "app/assets/Additional-notices.txt")
    assert b"SIL OPEN FONT LICENSE" in notices and b"@pdf-lib/fontkit" in notices
    assert z.read(prefix + "app/assets/hb/harfbuzz.wasm")[:4] == b"\x00asm"
    assert b"harfbuzzjs" in notices
    assert z.read(prefix + "app/assets/qpdf.wasm")[:4] == b"\x00asm"
    assert z.read("Floppy/Read Me.txt") == Path("README.md").read_bytes()
    for source in [Path("package.json"), *Path("app").rglob("*")]:
        if source.is_file():
            assert z.read(prefix + source.as_posix()) == source.read_bytes(), source
    assert not any(name.lower().endswith(private) for name in z.namelist())
with zipfile.ZipFile(dist / "Floppy-Windows-Source.zip") as z:
    assert z.testzip() is None
    assert not any(name.endswith('/GoogleDesktop.json') for name in z.namelist())
    for name in ("Windows/app/updates.js", "Windows/tests/updates.test.js", "Scripts/sign-update.mjs",
                 "Sources/Floppy/Resources/UpdateKey.txt", "Windows/app/appearance.js", "Windows/app/skin.css", "Windows/app/insights.js",
                 "Windows/app/explore.js", "Windows/app/snapshots.js", "Windows/app/free-space.js",
                 "Windows/app/popup.js", "Windows/app/popup-preload.js", "Windows/app/popup-ui.js",
                 "Windows/app/popup.html", "Windows/app/popup.css", "Windows/tests/parity.js",
                 "Windows/tests/scans.test.js", "Windows/app/native-roots.js", "Windows/provider_setup.py",
                 "Windows/native/provider-drime.go", "Windows/native/provider-pcloud.go", "Windows/native/provider-archive.go",
                 "Windows/tests/accounts.test.js", "Windows/tests/auth-providers.py", "Windows/tests/helper/providers_test.go",
                 "Windows/tests/helper/drime_test.go", "Windows/tests/helper/pcloud_test.go",
                 "Windows/app/modern.ps1", "Windows/explorer.py", "Windows/native/cross.sh", "Windows/pages.go", "Windows/native/owner-onedrive.go",
                 "Windows/app/cloud-root.js", "Windows/app/activation.js","Windows/app/office-layout.js","Windows/app/native-tree.js",
                 "Windows/app/native-index.js","Windows/app/native-cache.js","Windows/tests/completion.test.js",
                 "Windows/app/invoice.js","Windows/app/invoice-ui.js",
                 "Windows/app/native-edits.js","Windows/tests/integration.test.js","Windows/licensing/service.js","Windows/licensing/server.js", "Windows/app/access.js",
                 "Windows/app/search-index.js", "Windows/tests/cloud-root-win.js", "Windows/tests/soak.ps1",
                 "Windows/tests/preview5.test.js", "Windows/tests/codec-matrix.js", "Windows/tests/provider.js",
                 "Windows/tests/dav.py", "Windows/setup.go", "Windows/maintain.ps1", "Windows/helper_windows.py",
                 "Windows/native/CloudRoot.cpp", "Windows/native/CloudProbe.cpp", "Windows/native/AppxManifest.xml",
                 "Windows/native/ExplorerCommand.cpp", "Windows/native/ExplorerCommand.def",
                 "Windows/native/explorer.ps1", "Windows/tests/milestones.test.js",
                 "Windows/tests/upgrade.js", "Windows/tests/remaining.test.js",
                 "Windows/tests/signatures.ps1", "Windows/app/pins.js",
                 "Windows/app/shell-selection.js", "Windows/app/recovery-copy.js",
                 "Windows/test-release.py", "Windows/tests/preview4.test.js", "Windows/app/routes.js", "Windows/app/typeset.js",
                 "Windows/app/batches.js", "Windows/app/catalog.js", "Windows/app/widget.html",
                 "Windows/app/locks.ps1", "Windows/app/retouch.js",
                 "Windows/tests/playback.js", "Windows/tests/codecs-win.js",
                 "Windows/tests/helper/listing_test.go", "Windows/tests/helper/seeks_test.go",
                 "Scripts/Archive/command/command.go", "Scripts/cloud-writeback.go",
                 "Companion/Floppy-Tabs/manifest.json", "Windows/package-lock.json"):
        assert z.read("Floppy/" + name) == (Path("..") / name).read_bytes()
    for entry in z.namelist():
        if entry != "Floppy/Samples/RestoreDrill/Sample.floppykit":
            assert not entry.lower().endswith(private), entry
        assert entry.startswith("Floppy/") and ".." not in Path(entry).parts
        assert z.read(entry) == (Path("..") / entry.removeprefix("Floppy/")).read_bytes(), entry
checks = dict()
for line in (dist / "SHA256SUMS").read_text().splitlines():
    checksum, name = line.split()
    checks[name] = checksum
assert set(checks) == {archive.name, "Floppy-Setup-x64.exe", "Floppy-Windows-Source.zip"}
for name, checksum in checks.items():
    assert hashlib.sha256((dist / name).read_bytes()).hexdigest() == checksum
print("Verified embedded ZIP, PE x64 executables and native module, checksums, app and source archive.")
