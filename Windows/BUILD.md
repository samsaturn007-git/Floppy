# Windows build and verification

Build from the repository on macOS using Node 24 or newer, npm, Python 3.9
or newer, Go 1.26 or newer, zip, unzip, shasum and patch. The lockfile pins
the desktop runtime and bundled JavaScript, native and WASM dependencies.
The desktop application itself requires no development tools.

```sh
cd Windows
npm ci
bash helper.sh --test-local
python3 tests/auth-providers.py
python3 tests/dav.py
npm run check
npm run restarts
npm run matrix
python3 tests/monitor.py
npm run scale
npm run build
npm run verify
```

The build uses the Swift app's resources, the companion reader and browser
extension, the pinned rclone archive, and the shared patches and archive
adapters from Scripts. helper_windows.py applies platform changes to an
isolated copy and checks each expected replacement. The x64 Windows helper
includes WinFsp support. The Electron Windows ZIP is checked against the
hashes in the locked package. The build brands the executables, creates the
portable ZIP, embeds that ZIP in a per-user installer, and writes the
artifacts and SHA256SUMS to dist/Windows at the repository root.

For automatic updates, increment both version fields, keep the lockfile and
Explorer manifest in sync, and build with the private Ed25519 key outside
the checkout. Set FLOPPY_UPDATE_KEY to its PEM path. The default is
`~/Library/Application Support/Floppy Developer/UpdateSigning.pem`.
The build emits Floppy-Update.json when the key is available. Attach it
alongside Floppy-Setup-x64.exe on the corresponding published GitHub release
(e.g. v1.1.0-windows-rc.5). The update client checks the pinned key, version,
file size and SHA-256 before running the per-user installer.

For an Authenticode build, install osslsigncode and supply FLOPPY_SIGN_PFX,
FLOPPY_SIGN_PASSWORD_FILE and FLOPPY_TIMESTAMP_URL in the private release
environment. Keep the certificate and password file outside the checkout.
Set FLOPPY_REQUIRE_SIGNATURE=1 to fail closed without a configured identity.
The signing step verifies the executables before packaging and the installer
after embedding. Independently verify the publisher and timestamp on Windows.
A development build with no signing inputs is unsigned.

New Google Drive connections use a registered Google desktop client and
S256 PKCE. The helper retains the credentials used by existing connections.
Set FLOPPY_GOOGLE_DESKTOP_CLIENT to the installed application JSON file.
When unset on a Mac, the build uses the same Floppy Developer registration
as the Mac build if present. Its installed client ID and desktop client
secret ship with the app. Use an empty environment value to build without
new Google sign-ins. Registration files are excluded from the source ZIP.

Run `python3 tests/auth-providers.py --packaged` after building a configured
package. This checks the bundled registration with the local test helper,
including offline access, scope, PKCE and the loopback redirect. It stops
before browser consent. Run `node tests/parity.js` to exercise keyboard
navigation, saved scans, history, tray windows and the Action Ring with
a disposable Electron profile. These tests are also part of `npm run check`.
Use a Windows PC for Narrator, global shortcut registration, native tray
placement, PowerShell hardware readings and mounted drive checks.

### Provider configuration

The helper builds both bridges from the pinned rclone source in a private
directory. provider_setup.py rejects changed insertion points. The pCloud
desktop flow uses the existing rclone client and the callback
http://localhost:53682/. The Windows helper accepts api.pcloud.com and
eapi.pcloud.com as separate regions. [pCloud upload options](https://docs.pcloud.com/methods/file/uploadfile.html)
are used for complete, non-overwriting archive requests. A potentially
committed request is reconciled against the same remote name.

For [Drime browser authorization](https://docs.drime.cloud/oauth/authorization-flow),
register a public desktop client with http://127.0.0.1:53682/ as its redirect.
Enter the client ID in Add Account. The helper uses S256 PKCE and requests
files.read, files.write, folders.read, folders.write and analytics.read
for [file operations and quota](https://docs.drime.cloud/oauth/scopes).
A personal token is a separate connection option. Do not embed a personal
token or confidential client secret. Drime signs part URLs individually
and records accepted part ETags in the encrypted checkpoint. Both providers
require a complete, version-checked readback before a verified receipt.
Cloud space sends sharing and trash decisions to the provider site.

## Test coverage

- The local helper build runs the Go archive, browse, quota, range, save and
  loopback callback tests. Adapter fixtures cover regional identity,
  workspace boundaries, quota, paging, byte ranges, failed deliveries,
  unknown commits and expired multipart sessions. The Python sign-in check
  stops at the browser redirect and tests encrypted token storage with a
  random local value. It does not exchange a code. The helper also simulates 100 concurrent readers of a
  10,000-entry directory and 100 random 1 MiB reads from a virtual 20 GB
  HTTP object. Run it before the
  app tests to include the alias backend. npm run check runs worker tests,
  two Electron renderer suites and the installed-app walkthrough against a
  temporary development profile. Generated screenshots go to Windows/build.
  The completion suite exercises drive switching, shared pending pages,
  rollback and invalidation of a 10,000-file placeholder index, pin readback,
  multi-page PNGs, editable invoices, local package scopes and IMAP changes.
  The desktop suites include folder and mixed-selection commands, mailbox
  filters and the draft save, reopen and PDF export path.
- npm run restarts cuts a child process 100 times at six upload boundaries
  on two fixture adapters and reopens its SQLite journal. npm run matrix runs
  each boundary 100 times for all 11 provider entries using simulated I/O.
  These runs exercise the real account-to-transport selection and queue
  journal. They cannot qualify remote protocol behavior. npm run scale creates a 100,000-file fixture,
  times the first 32 entries over 20 runs and completes one full enumeration.
  Use a disposable local disk with enough room. Neither test contacts a host.
- Run `node tests/playback.js` for a separate loopback decoder benchmark.
  Set FLOPPY_TEST_FFMPEG to an absolute trusted FFmpeg executable with
  libx264 if it is outside the standard locations. The fixture repeats
  25 synthetic keyframes at 8 Mbps in a virtual 20 GB MP4. It compares
  decoded pixel hashes at 100 seeded seek positions and reports first
  frame, p95, HTTP bytes sent and the size of the generated source.
  This isolates the decoder and simulated network from the mount tests.
- npm run verify checks all three manifest entries, exact embedded ZIP,
  executable architecture and subsystems, native module, installation
  scripts, bundled fonts, license notices, application files, documentation
  and source inputs.
- Retain a trusted previous portable archive outside dist before building.
  After verification run
  `python3 test-release.py --previous /path/to/previous/Floppy-Windows-x64.zip`.
  The test also accepts the previous extracted resources/app/app folder.
  It runs real transfer code against synthetic data, switching between
  versions at checkpoint boundaries, then runs the Node tests using files
  from both new archives. It needs build/test-drive from the local helper
  checks on macOS. Use the Windows installer test for OS-level changes.
- For Swift interoperability, build the Mac release Core module first and
  run `node tests/interop.js`. For genuine Windows-produced exports, run
  `node tests/export-fixture.js` on a test PC. Copy the generated
  build/QA/Interop directory to the Mac and run
  `bash tests/verify-export.sh /path/to/Interop`. Use only generated keys.

## Windows x64 checks

Use a disposable Windows test account on fixed NTFS, with no other Floppy
process. Extract the portable package. From the Windows source folder run

```powershell
npm ci --ignore-scripts
.\tests\windows.ps1 -Folder 'C:\Test\Floppy'
$env:FLOPPY_MOUNT_TEST = '1'
node tests/installed.js 'C:\Test\Floppy'
```

The first script checks the packaged native bridge, file allocation and
lock guards, Restart Manager, recovery, agent discovery and a helper copy.
Add -Codecs on a test PC with HEIF and HEVC support to round-trip generated
color blocks through the [Windows HEIF encoder](https://learn.microsoft.com/en-us/uwp/api/windows.graphics.imaging.bitmapencoder.heifencoderid?view=winrt-26100)
and test face detection on a blank image. The second creates
temporary files, tests tray and shortcut behavior and sends generated files
to the Recycle Bin. The mount test requires WinFsp and a free X drive letter.
On a disposable GitHub-hosted Windows runner, tests/installer.ps1 -Setup
accepts the x64 installer path. It exercises the first window, staged
reinstall and rollback. Pass -PreviousSetup with an earlier compatible
installer to require distinct versions. Two downloads pause after 8 MiB.
The new program restores one. The rolled-back program restores the other.
The fixture checks both payloads and their receipts after each change. A
local function simulates the remote object. Set FLOPPY_REMOVE_TEST=1 to
also check the retained data after uninstall. The installed walkthrough's
startup and Explorer registrations are also limited to hosted test VMs.

For signed builds, run the following check on Windows with the expected
certificate thumbprint supplied independently. It checks all manifest
entries, executable publishers, signature trust and timestamp presence.

```powershell
.\tests\signatures.ps1 -Release 'C:\Test\dist\Windows' -Thumbprint $PublisherThumbprint
```

The [Restart Manager query](https://learn.microsoft.com/en-us/windows/win32/api/restartmanager/nf-restartmanager-rmgetlist)
identifies windows for a locked file. Test blocked access and process exit
while the review is open. Retry must check the selection from scratch.
The [WinGet update preview](https://learn.microsoft.com/en-us/windows/package-manager/winget/list)
uses a read-only list command, limited to the winget source. Test missing
App Installer, disabled sources and a metered connection as well.

## Additional Windows checks

Use a dedicated test account and generated data. Test the Explorer
selection shortcut with zero, one, 20 and 21 items, a virtual shell
folder, multiple tabs, a foreground change and a shortcut conflict. The
selection must not leak across windows. Check the compact widget at two
display scales and on lock. Confirm startup paths with Task Manager.

For a drive change, record two unused letters. Check a collision and a
pending save first. Confirm the previous route remains configured after a
failed trial. On success, verify the new drive readback, test the separate
shortcut, change the original link manually and confirm it is left alone.
Roll back and repeat with WinFsp unavailable. A native sync root is outside
this drive-letter flow.

Disconnect the network halfway through a batch. Resume only the queued
transfer, review the unstarted items and confirm no retirement is replayed.
Replace the destination folder and check that resume is refused. Reconnect
the original disk and verify the complete copy. Confirm expired saved names
are hidden and that forgetting a folder affects no remote files.

## Windows 11 Explorer integration

The optional [Explorer command](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/integrate-packaged-app-with-file-explorer)
uses an out-of-process COM surrogate and a [package with external location](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/grant-identity-to-nonpackaged-apps).
Run the following in an x64 Visual Studio Developer PowerShell with the
Windows SDK and a trusted code-signing certificate in CurrentUser.

```powershell
.\native\explorer.ps1 -Thumbprint $PublisherThumbprint -TimestampUrl $TimestampUrl
```

The build also creates build/Explorer-layout.msix to check the compiled
x64 DLL, COM identity, verbs and block hashes. This unsigned fixture stays
outside distribution. To include the separately produced SDK package,
set FLOPPY_EXPLORER_MSIX to its signed absolute path alongside the matching
signing inputs. The app offers registration on Windows 11. Registration
requires the installed location, matching version, publisher and timestamp.
Run tests/signatures.ps1 to verify both the package and the enclosed DLL.

Add -Install only on a test machine with a matching signed per-user app.
Test one file, one folder, 20 files and an invalid selection. Confirm cancellation
leaves files untouched. The installer removes only the recorded package
on uninstall. The classic menu and Send to work independently.

## Office and typography

Studio packages the shaping runtime and fonts locally. Run the layout
conversion test with an installed LibreOffice. On macOS set FLOPPY_TEST_SOFFICE
to the trusted absolute path of the headless executable. Windows always
uses the Program Files installation. Run node tests/office.js for the
built-in sample. With python-docx, openpyxl and python-pptx installed, run
python3 tests/office-fixtures.py to generate and reopen a formatted document,
a spreadsheet and a two-slide presentation. The high-fidelity option runs
a separate application and is for trusted inputs. It is not a sandbox.

## Cloud Files field probe

Use an x64 Visual Studio Developer PowerShell with the Windows SDK. Build
with `.\native\build.ps1`. On a disposable, supported Windows test machine,
pass -Thumbprint, -TimestampUrl and -Test to build, sign and run the probe.
It registers a randomly named folder under local application data, creates
one generated placeholder, measures callback bytes, checks random ranges,
pins and disconnects, verifies offline access, reconnects, unpins and
dehydrates a clean placeholder and verifies rehydration. It checks that
pinned and dirty versions resist eviction. After a 4 KiB write, the probe
requires Windows to report changed bytes. It disconnects, exports an
independent copy beside the generated root, verifies it and unregisters.
See the [Cloud Files API](https://learn.microsoft.com/en-us/windows/win32/api/cfapi/). Inspect the retained fixture and status
before cleanup. The probe is separate from the app and accepts no user root.
Never migrate a live account or delete dirty data as part of this check.

See the [milestone record](../Docs/Windows-Implementation.md) for field
requirements and the [user guide](README.md) for user-facing limits.

## Windows x64 integration checks

The macOS build uses curl, tar and a digest-checked LLVM MinGW toolchain.
The SDK header is pinned to a specific win32metadata commit and SHA-256.
Use LLVM_MINGW for a local toolchain prefix. native/cross.sh builds the
x64 broker, probe and Explorer DLL. Only floppy-cloud.exe ships with the
desktop app. The optional Explorer package still needs Windows SDK tools
and a trusted publisher. native/build.ps1 builds the broker and probe
from the same sources with MSVC. The scripts check the signing identity,
trust status and timestamp. The Explorer package uses fresh staging on
each run. No test signing identity is bundled.

After building the local helper, run these additional checks from Windows/
on macOS. The DAV test needs Python and OpenSSL. It makes a disposable TLS
origin on loopback, exercises the two vendor modes and rejects changes
to file identity, strong ETag and byte range behavior. The codec matrix
uses the app's trusted FFmpeg location and synthetic images and silence.

```sh
python3 tests/dav.py
node tests/codec-matrix.js
node tests/playback.js
```

### Packaged Cloud Files, provider and reliability runs

On Windows use a fresh, disposable test profile with no existing Floppy
data or running processes. Verify the signed bundle first. Run the packaged
broker exercise separately from the SDK probe. It creates a test profile
and two private sync roots containing identically named files with
different bytes. It checks metadata reads, independent connections, range
isolation, pin and offline access, verified clean eviction, reconnection,
dirty export, version rebinding after a synthetic upload, a linked subfolder
and rollback. On success it unregisters only the two generated roots. Retain the isolated test profile for inspection. On
failure keep the root, database and export together. Use a fresh profile
for the next run.

```powershell
$folder='C:\Test\Floppy'
$prior=$env:ELECTRON_RUN_AS_NODE
try {
  $env:ELECTRON_RUN_AS_NODE='1'
  & "$folder\Floppy.exe" .\tests\cloud-root-win.js $folder --disposable-profile | Out-Host
  if ($LASTEXITCODE) { throw 'Packaged broker failed.' }
  & "$folder\Floppy.exe" .\tests\codec-matrix.js $folder | Out-Host
  if ($LASTEXITCODE) { throw 'Codec qualification failed.' }
} finally { $env:ELECTRON_RUN_AS_NODE=$prior }
```

For provider checks run tests/provider.js under Node with Playwright
installed. Use the Local folder case first. Supply one approved, disposable
account at a time in the app, then authorize a generated upload at the
terminal. The test retains one remote object of just over 9 MiB, performs
multiple full reads, interrupts a download at 8 MiB, restarts the app and
compares both local hashes. Revoke the test grant after inspection. Keep
the printed test profile private. The command does not clean up the account.
Accepted providers include Google Drive, OneDrive Personal, OneDrive Business,
Dropbox, Box, WebDAV, Nextcloud, pCloud and Drime. For Nextcloud use the
full DAV endpoint ending in /remote.php/dav/files/USERNAME/ or browser login.

```powershell
node tests/provider.js $folder 'Local folder' --disposable-account
node tests/provider.js $folder 'OneDrive Business' --disposable-account
```

For a 72-hour continuous read and process check, supply the visible signed
Floppy process ID and an independently verified generated 4 KiB to 16 MiB
file on the selected drive route. Use CloudFiles or WinFsp. The script
records monotonic time, CPU, handles, private memory, read times and hashes
in a new local JSONL log. A process failure, changed hash or sampling gap
over two minutes fails the run. Keep separate records for sleep, network
changes, competing edits, power loss, upgrades and the consented beta.
The monitoring check alone cannot satisfy R5.

```powershell
.\tests\soak.ps1 -ProcessId $FloppyProcess -Thumbprint $PublisherThumbprint -Route CloudFiles -ReadProbe $TestFile -ExpectedSha256 $TestHash
```

### Device activation

Leave FLOPPY_ACTIVATION_CONFIG unset for local testing. A publisher-approved
build may point it at a JSON file containing an HTTPS endpoint and an
Ed25519 publicKey in PEM format. Only the public configuration enters the
bundle. Keep credentials and signing keys outside the source tree. The
client sends action, product, installation UUID and nonce by HTTPS POST
with an activation code or opaque refresh token. The server must return
a JSON payload string, its base64 Ed25519 signature over the exact UTF-8
bytes and a rotated refresh token for an active lease. The signed JSON
contains product Floppy.Windows, device, nonce, state active or released,
issued and until in Unix milliseconds. The client checks the nonce,
device, expiry and five-minute clock tolerance. Release clears the local
lease only after a verified reply. This optional client does not implement
a billing service or restrict offline access to files, recovery or exports.


### Publisher service

The source archive includes licensing/server.js and licensing/service.js
outside the desktop runtime. They are disabled unless operated separately.
Use a private service account and a directory outside the checkout for all
publisher state. FLOPPY_LICENSE_DB is the absolute SQLite path and
FLOPPY_LEASE_KEY is the absolute path to a private Ed25519 PEM. Only the
corresponding public key belongs in the desktop configuration.

- Run node licensing/server.js serve behind an approved TLS reverse proxy.
  The listener binds 127.0.0.1 port 8787 and accepts only POST /lease.
  Disable request-body logging. Apply per-client throttles at the proxy.
  The listener limits request bodies to 4 KiB and total calls to 600 per minute.
- After approval, set FLOPPY_ISSUE_FILE to a new absolute private file and
  run node licensing/server.js issue 2 for two seats. Keep the UUID for
  revocation and deliver the code only through an approved channel.
- Run node licensing/server.js revoke followed by the grant UUID to stop
  activation and renewal. Already signed offline receipts can last up to
  seven days. A lost renewal reply reuses the journaled nonce. A confirmed
  release frees the seat. Lease enforcement never blocks recovery.
- Production deployment, key custody, customer delivery, billing, backup,
  monitoring, privacy review and commercial approval remain separate tasks.

### Field monitor evidence

Run python3 tests/soak-report.py with four positional arguments in order,
the JSONL monitor log, the exact signed Floppy.exe, WinFsp or CloudFiles,
and the expected probe SHA-256. It checks both clocks, the 72-hour duration,
gaps, route and digests. Inspect p95 read time and changes in memory and
handle counts. Pair the report with the Windows signature checks, operator
fault log, incident review and usability results. tests/monitor.py exercises
the parser with synthetic timestamps only.
