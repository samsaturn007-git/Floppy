"""Read only the verified portable payload from Floppy's installer."""
import io
import sys
from pathlib import Path
from zipfile import ZipFile

installer = Path(sys.argv[1]).read_bytes()
offset = installer.find(b"PK\x03\x04")
end = installer.rfind(b"PK\x05\x06")
assert 0 < offset < end
with ZipFile(io.BytesIO(installer[offset:end+22])) as package:
    for name in package.namelist():
        assert name.startswith("Floppy/") and ".." not in name.split("/")
    assert package.testzip() is None
    package.extractall(Path(sys.argv[2]))
print("PASS Floppy installer payload")
