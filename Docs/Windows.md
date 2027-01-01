# Floppy for Windows x64 · 1.1.0 RC5

[Download the Windows RC5 installer](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/Floppy-Setup-x64.exe) and open Floppy from Start.
For a portable copy, extract the entire ZIP and run `Floppy.exe` from the extracted folder.

[Release notes](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.1.0-windows-rc.5) · [Portable ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/Floppy-Windows-x64.zip) · [Source ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/Floppy-Windows-Source.zip) · [SHA-256 checksums](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/SHA256SUMS)

This prerelease is unsigned. Start with disposable files and keep independent backups.
Floppy does not require Node, Go or administrator access to run. Install
[WinFsp](https://winfsp.dev/rel/) separately if you want to mount a drive letter.
For per-account Cloud Files folders, use a fixed NTFS disk.
See the [Windows user guide](../Windows/README.md) for setup and recovery.

Press Ctrl+Shift+K to explore tools, Ctrl+Shift+Space to open the Action Ring
and Ctrl+Shift+I to hear scan status. RC5 can reopen completed scans and
show free space over time. Use **Cloud Drive → Add Account** to connect Google Drive.
Choose **Settings → Diagnostics → Check for Updates** for in-app updates. See the [keyboard and Narrator guide](../Windows/README.md#keyboard-and-narrator-guide).

Use Ctrl O to scan a folder. Select files and choose Review Copy. After
verification use Activity to restore into another folder. Ctrl K connects
folders and vaults. Store recovery kits separately. Keep the key for each
encrypted share. Losing the key can make a file impossible to recover.

The tray menu keeps Floppy available after closing the window. Quit from
the tray or Settings. Wait for pending uploads before ejecting. Applications
running on the PC may access mounted files. Deletions sync. Accounts,
unencrypted metadata, offline copies and cached files stay in
`%LOCALAPPDATA%\Floppy`. Windows protects the cloud configuration key for
your user account. Keep the data directory intact while uploads are pending.

Run `floppy-recover.exe VAULT KIT --verify` or replace `--verify` with a restore
folder. Use absolute paths. The installed folder includes the offline reader
under `resources\app\app\assets`. Agent access uses floppy-agent.exe over
standard input and output. Review all proposals inside Floppy.

Before updating or removing Floppy, finish uploads, export local edits,
disconnect native folders, eject the drive and quit the app.
Follow the [update, rollback and removal instructions](../Windows/README.md#updating-or-removing-the-installed-app).
Keep the separate data directory, vaults, recovery kits and backups.

## Test results

RC5 passed 127 automated tests, five Electron suites and an upgrade and
rollback drill from RC4 on macOS. Physical Windows 10 and 11 testing and live
cloud account validation remain open.

[RC5 integration and test report](Windows-Integration.md) · [All releases](https://github.com/samsaturn007-git/Floppy/releases)

## Windows differences

This is a Windows port with the original artwork, keyboard equivalents,
shared vault format and local recovery tools. It has not reached full Mac
feature parity. Applications lists registered desktop installs and can
archive and extract ordinary installation folders. Use the vendor installer
for services, drivers and registry data. Removal opens Windows Settings.
Layout backups currently support Visual Studio Code and Cursor with plain
JSON settings. File previews cover text, common images and playable media.
Vault previews are bounded in memory. Movie editing records a new WebM clip
in real time.

Suggest Names reads text and the first PDF page locally. It uses bundled
English OCR for common image files and scanned PDF pages. It skips PDF
files over 128 MiB and images over 32 MiB. Names and folders are editable.
In Settings, enable Organize with Floppy for Explorer’s Send to menu. Use
files from one local folder and review the selection before moving.

Local copy resume checks the saved prefix. Organization and undo need
hard links on the same volume. Recycle Bin recovery depends on Windows
retaining a matching local file. Never recycle a remote original unless
you have independently confirmed recovery. Folder measurement uses the
logical file size when Windows does not report allocated blocks.

Cloud Files can connect multiple accounts in separate folders. The first
native connection pauses the shared WinFsp drive. Keep a fixed letter
for WinFsp shortcuts. Close open files and wait for pending saves before
switching connections. Direct Cloud supports verified uploads
and resumable downloads. The full download readback consumes additional
bandwidth. An interrupted direct upload may need to start again. Keep
encrypted packages and their keys until the remote file is verified.
Local or synced folders do not prove a provider completed a cloud upload.

Try a test folder and a new disposable vault before working with important
data. A passing test of local accounts does not validate provider sign-in,
long uploads, recovery from power loss or third-party plugin hosts.
