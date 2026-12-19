# Windows build and verification

The Windows application lives beside the Swift project. The package is built
on macOS with Node 24 or newer, npm, Python 3, Go 1.26 or newer, zip, unzip,
shasum and patch. The Windows application itself needs no development tools.

From the repository root, run

```sh
cd Windows
npm ci
bash helper.sh --test-local
npm run layout
npm run build
npm run verify
```

The build uses the checked-in Swift app's resources, the companion reader,
and the pinned rclone module and patches from Scripts. The helper is compiled
for windows/amd64 with WinFsp support. The desktop runtime is the Windows x64
Electron ZIP checked against the hashes in the locked npm package. The build
sets the icon and file properties, creates the portable ZIP, and embeds it in
a per-user installer. The unsigned output is written to dist/Windows at the
repository root. Building and testing never require signing into cloud accounts.

Google Drive uses the helper's default desktop OAuth client in the preview.
For a developer build, FLOPPY_GOOGLE_DESKTOP_CLIENT can point to an installed
application JSON client as in the Mac build. Only use a public desktop client
you intend to ship. Its client details will be present in the application.

## What has been exercised

- npm test runs the filesystem, cloud, recovery, layout backup, watcher and
  agent checks. The alias test uses build/test-drive on macOS. The existing
  Mac recovery CLI participates in the interoperability test when present.
- npm run layout launches Electron against generated temporary files. It
  checks the sidebar, themes, smaller window, copy review and verification,
  duplicate review and organization preview. Screenshots in Windows/build
  use a small test disk. The Windows app inventory is omitted in this Mac
  fixture. No screenshot in this test demonstrates a Windows installation.
- npm run verify checks the ZIP against the embedded installer payload, PE
  machine type and subsystems, assets, sources and SHA-256 manifests.

## Windows QA

The workflow template in `tests/runner.yml` expects the JS and PowerShell
tests, npm manifests, synthetic sample files and the independent reader.
Copy the template into the private QA repository under .github/workflows.
The job takes a private release asset ID and the installer SHA-256. For
the recorded runs, the private workflow also reconstructs updated installers
from a checked base asset and binary differences before checking the
installer SHA-256. Use the unmodified template with a complete installer.
It extracts the application code from the installer for the tests. It also
installs WinFsp on the disposable runner, invokes the actual setup dialog and
runs the installed executable using a temporary profile. The desktop checks
use a mix of visible controls and the application's renderer bridge. If setup
fails the workflow also tries the portable executable for diagnostic coverage.
The job fails if any required step fails.

On a disposable Windows x64 account with the portable ZIP extracted, run
the following from the Windows source folder to test without installing.
The desktop test uses temporary files, creates shortcuts, changes tray
settings in its disposable profile and sends generated files to the Recycle
Bin. Use a disposable account without a running instance. The mount check
requires WinFsp and a free X drive letter. Startup and Send to registration
tests run only in GitHub-hosted VMs. The 3-second WebM test pattern and
the invoice PDF and PNG contain synthetic content only.

```powershell
npm ci --ignore-scripts
.\tests\windows.ps1 -Folder "C:\Test\Floppy"
$env:FLOPPY_MOUNT_TEST = '1'
node tests/installed.js "C:\Test\Floppy"
```

For cross-platform checks on macOS, use the original Mac project with
its release build of Core. Run `node tests/interop.js` from Windows for
local Swift and Node interoperability. To validate actual Windows exports,
download the synthetic QA artifact and run
`bash tests/verify-export.sh /path/to/Interop`. The fixtures include keys for
generated data only. Never substitute a personal vault or account.

See [Windows differences](README.md#windows-differences) for current limits.
