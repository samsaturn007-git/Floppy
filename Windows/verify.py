"""Check the exact installer payload, app sources, architecture and helpers."""
import hashlib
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

def pe(binary, subsystem):
    assert binary[:2] == b"MZ"
    base = struct.unpack_from("<I", binary, 60)[0]
    assert binary[base:base + 6] == b"PE\x00\x00\x64\x86"
    assert struct.unpack_from("<H", binary, base + 24 + 68)[0] == subsystem

pe(setup, 2)
del setup
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    for name in ("Floppy", "floppy-drive", "floppy-agent", "floppy-recover"):
        pe(z.read("Floppy/" + name + ".exe"), 2 if name == "Floppy" else 3)
    for source in [Path("package.json"), *Path("app").rglob("*")]:
        if not source.is_file():
            continue
        assert z.read("Floppy/resources/app/" + source.as_posix()) == source.read_bytes(), source
    assert not any(name.endswith((".db", ".floppykit", ".conf", ".env")) for name in z.namelist())
for line in (dist / "SHA256SUMS").read_text().splitlines():
    checksum, name = line.split()
    assert hashlib.sha256((dist / name).read_bytes()).hexdigest() == checksum
print("Verified embedded ZIP, PE x64 subsystems, checksums, application sources and artwork.")
