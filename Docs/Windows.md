# Floppy for Windows x64 · 1.0 preview

[Download Floppy-Setup-x64.exe](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Setup-x64.exe) and run it to install for your account.
Find Floppy in the Start menu. This preview is unsigned. No Node,
Go or administrator access is required to run the desktop app. Install
[WinFsp](https://winfsp.dev/rel/) separately for Explorer drive mounting.

Start with disposable files. Keep independent backups. The preview has been
exercised on Windows Server 2025 x64 with generated data. Live hosted
accounts and physical Windows 10 and 11 PCs still need testing.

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

To remove an installed preview, turn off Launch at login and the Send to shortcut,
revoke grants, finish uploads, eject and quit. Then remove the folder
`%LOCALAPPDATA%\Programs\Floppy`
and its Floppy Start menu shortcut. Keep the separate data directory,
vaults, recovery kits and backups.

## Test results

The x64 preview passed 15 automated tests and 27 installed-app scenarios on Windows Server 2025. The tests covered setup, Explorer integration, interrupted transfers, a WinFsp drive with local accounts, Recycle Bin recovery, and encrypted sharing. The Mac reader restored a Windows vault and three shares byte for byte.

The checks used generated files and a mix of UI interactions and calls to the app’s renderer. Windows 10 and 11 desktops, ARM devices, live provider sign-in, and physical reboots still need testing.

[Download the full test report](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Windows-QA.md) · [All releases](https://github.com/samsaturn007-git/Floppy/releases)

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

Cloud Drive uses WinFsp and the Floppy build of rclone. Install WinFsp
before mounting. Use the app to search cloud filenames while mounted.
Use a fixed letter for shortcuts. Eject before disconnecting accounts
or using them with Direct Cloud. Direct Cloud supports verified uploads
and resumable downloads. The full download readback consumes additional
bandwidth. An interrupted direct upload may need to start again. Keep
encrypted packages and their keys until the remote file is verified.
Local or synced folders do not prove a provider completed a cloud upload.

Try a test folder and a new disposable vault before working with important
data. A passing test of local accounts does not validate provider sign-in,
long uploads, recovery from power loss or third-party plugin hosts.
