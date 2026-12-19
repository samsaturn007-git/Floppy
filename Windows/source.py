"""Collect only build inputs, tests and synthetic examples for the preview."""
from pathlib import Path
import zipfile

root = Path("..")
files = set()
for pattern in [
    "Windows/*.*", "Windows/app/*.*", "Windows/tests/*.*", "Windows/artwork/*",
    "Companion/Floppy-Recovery.html", "Sources/Floppy/Resources/*",
    "Scripts/cloud-*.go", "Scripts/cloud-*.patch", "Scripts/check-reader.mjs",
    "Samples/Inbox/**/*", "Samples/RestoreDrill/**/*",
]:
    for file in root.glob(pattern):
        if file.is_file() and not file.is_symlink() and file.name not in {".DS_Store", "TEST-RESULTS.md"}:
            files.add(file.relative_to(root))
with zipfile.ZipFile(root/"dist/Windows/Floppy-Windows-Source.zip", "w",
                     zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for name in sorted(files):
        archive.write(root/name, Path("Floppy")/name)
