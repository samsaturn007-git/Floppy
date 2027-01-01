"""Collect only build inputs, tests and synthetic examples for the preview."""
from pathlib import Path
import zipfile

root = Path("..")
files = set()
for pattern in [
    "Windows/licensing/*.js", "Windows/.prettierrc", "Windows/package.json", "Windows/package-lock.json",
    "Windows/*.md", "Windows/*.mjs", "Windows/*.sh", "Windows/*.py",
    "Windows/*.go", "Windows/maintain.ps1", "Windows/native/*.sh", "Windows/native/*.go", "Windows/native/*.cpp", "Windows/native/*.xml", "Windows/native/*.def", "Windows/native/*.ps1",
    "Windows/app/*.js", "Windows/app/*.css", "Windows/app/*.html", "Windows/app/*.ps1",
    "Windows/tests/*.js", "Windows/tests/*.py", "Windows/tests/helper/*.go", "Windows/tests/*.ps1", "Windows/tests/*.swift", "Windows/tests/*.sh",
    "Windows/tests/sample.pdf", "Windows/tests/sample.png", "Windows/tests/video.webm",
    "Windows/artwork/icon*.png", "Sources/Floppy/Resources/UpdateKey.txt", "Scripts/sign-update.mjs", "Companion/Floppy-Recovery.html",
    "Companion/Floppy-Tabs/manifest.json", "Companion/Floppy-Tabs/popup.*",
    "Sources/Floppy/Resources/Notices.txt", "Sources/Floppy/Resources/*.jpg", "Sources/Floppy/Resources/*.png", "Sources/Floppy/Resources/*.svg",
    "Scripts/Archive/**/*.go", "Scripts/Archive/*.patch", "Scripts/cloud-*.go",
    "Scripts/cloud-*.patch", "Scripts/check-reader.mjs",
    "Samples/Inbox/**/*", "Samples/RestoreDrill/**/*",
]:
    for file in root.glob(pattern):
        if file.is_file() and not file.is_symlink() and file.name != ".DS_Store":
            if file.suffix.lower() in {".pfx", ".p12", ".pem", ".key", ".conf", ".db", ".env"}:
                raise ValueError(f"Unexpected private file in source inputs: {file.name}")
            files.add(file.relative_to(root))
with zipfile.ZipFile(root / "dist/Windows/Floppy-Windows-Source.zip", "w",
                     zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for name in sorted(files):
        archive.write(root / name, Path("Floppy") / name)
