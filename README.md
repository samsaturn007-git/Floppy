<p align="center">
  <img src="Docs/Media/floppy.jpg" width="100%" alt="Floppy. See what’s taking up space. Keep what matters.">
</p>

<p align="center">
  <strong>Find large files, organize downloads, and verify your backups.</strong><br>
  Work offline or bring your cloud accounts together in Finder and File Explorer.
</p>

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0/Floppy-1.0.0.dmg"><img src="Docs/Media/mac.png" width="332" alt="Download Floppy 1.0.0 for Mac · Universal DMG"></a>
  &nbsp;&nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Setup-x64.exe"><img src="Docs/Media/windows.png" width="332" alt="Download Floppy for Windows · x64 EXE · Preview 1"></a>
</p>

<p align="center">
  <a href="#see-floppy-in-action">Demo</a> &nbsp;·&nbsp;
  <a href="#what-you-can-do">Features</a> &nbsp;·&nbsp;
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="Docs/Mac.md">Mac guide</a> &nbsp;·&nbsp;
  <a href="Docs/Windows.md">Windows guide</a> &nbsp;·&nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases">Releases</a>
</p>

## See Floppy in action

[![Animated Floppy tour showing disk usage, duplicate photos, invoice naming, restore, cloud accounts and encrypted sharing](Docs/Media/demo.webp)](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Demo.mp4)

**[Download the 48-second demo with sound](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Demo.mp4)** · 1080p MP4

Follow along with sample files as Floppy compares two photos, names a scanned invoice, and restores a photo from a verified backup.

<details>
<summary>Read the 48-second walkthrough</summary>

The film combines app captures, animated pointers, and a music track. All file and account examples are demonstration data. The Windows interface was captured from the desktop project running on macOS. The [Windows test report](Docs/Windows.md#test-results) covers the installed executable.

| Time | What happens |
| --- | --- |
| 0:00 | The Floppy bird appears over an illustrated lake at sunrise. |
| 0:04 | Overview opens on Mac. Space Map groups disk usage into bubbles. Larger bubbles represent more space. |
| 0:10 | In Free Up Space, the user chooses Find Duplicates. Two mountain photographs have matching contents. The review identifies the keeper and the candidate for recycling. Neither is deleted. |
| 0:17 | In Organize, the user selects `Scan 001.pdf`. Suggest Names reads its first page, proposes the Invoices folder and the name `Invoice September 2026.pdf`. The user approves the move. Activity offers Undo. |
| 0:26 | The user copies `Pacific coast.jpg` to an archive and restores it through Activity. The restored file matched the original byte for byte. |
| 0:34 | Cloud Drive shows a sample Dropbox account in Finder. Add Account shows the available sign-in methods. |
| 0:40 | Sharing offers an encrypted file, a readable copy, and an offline recovery reader. Send any encryption key separately. |
| 0:44 | The closing card shows Floppy for Mac and Windows and the GitHub project address. |

</details>

## Install

| Platform | Download | Before you start |
| --- | --- | --- |
| **Mac** · macOS 26.2+ | [1.0.0 DMG](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0/Floppy-1.0.0.dmg) · [SHA-256](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0/Floppy-1.0.0.dmg.sha256) | Apple silicon and Intel. Drag Floppy into Applications. The app is ad hoc signed and lacks Apple notarization. |
| **Windows** · x64 preview | [Preview 1 EXE](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Setup-x64.exe) · [SHA-256](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0-windows-preview.1/Floppy-Setup-x64.exe.sha256) | The unsigned installer adds Floppy to Start. Install [WinFsp](https://winfsp.dev/rel/) for drive mounting. |

> [!IMPORTANT]
> Start with disposable files and keep independent backups. Deletions on a mounted drive can sync to the provider. Wait for pending uploads before ejecting. Keep recovery kits and share keys separate from the files they unlock.

## What you can do

| [![Space Map on Mac](Docs/Media/space-map.png)](Docs/Media/space-map.png) | [![Sharing on Windows](Docs/Media/sharing.png)](Docs/Media/sharing.png) |
| :--- | :--- |
| **Space Map · Mac**<br>Follow the largest bubbles into folders. | **Sharing · Windows**<br>Send an encrypted package or recover files offline. |

### Find space and organize files

- **Overview and Space Map** show disk usage by category. Explore a folder, filter the current view, and check what the scan could measure.
- **Free Up Space** surfaces large folders, old installers, and duplicate candidates. Compare file contents and choose the keeper before removing a copy.
- **Organize** suggests names and folders from text, PDFs, and images. Edit the plan, exclude individual files, or apply rules by kind, extension, or month.
- **Automations** watches Downloads for stable new files, previews rule matches, and keeps selected folders offline. Automatic moves require a separate opt-in.
- **Applications** inventories installed software and verifies archives. The Mac app can review matching support data. Windows opens system settings for removal.

### Copy, protect, and recover

- **Verified copies** use SHA-256 readback. Resume interrupted work, inspect receipts, and restore into another folder without overwriting an existing file.
- **Activity and Recently Deleted** let you undo moves and put eligible items back while Trash or the Recycle Bin still holds them.
- **Private vaults** keep encrypted versions and support previews, export, and recovery with a separate kit. Vault imports keep the original.
- **Encrypted sharing** creates a package for one file. Send its key separately. The [offline reader](Docs/Recovery.md) and command-line recovery tool work without an account.
- **Migration and layout backups** help move selected files and restore supported application preferences with a rollback copy.

### Work across drives

- **Cloud Drive** brings Google Drive, Dropbox, OneDrive, Box, Nextcloud, WebDAV, and local folders into one volume. Open files on demand and save back to the chosen account.
- **Verified offload** checks the destination before recycling an eligible original. A shortcut points to the mounted copy.
- **Cache and offline copies** give you separate controls for temporary storage and read-only snapshots you can open after ejecting.
- **Direct Cloud** includes transfers to S3-compatible storage and Google Cloud Storage. [Resume support varies by platform and provider.](Docs/Cloud.md)
- **Movie playback and trimming** let you preview media and save a new clip. The Windows preview records WebM in real time.
- **Desktop integration** includes Finder Services or Explorer’s Send to menu, a drop tray, keyboard shortcuts, launch at login, and light and dark appearances.

### Optional local agents

Floppy includes six MCP tools for scanning, listing candidates, proposing organization, offload or removal, and requesting undo. Access starts off. Choose a folder, decide whether to share filenames, and review proposed changes inside Floppy. [Configure a local client or export a plugin](Docs/Mac.md#optional-local-agent-interface).

## Try your first restore

1. **Scan** a disposable folder in Free Up Space. The [sample inbox](Samples/Inbox) includes a matching pair.
2. **Copy** one file to a separate folder using Review Copy. Keep the original.
3. **Restore** from its Activity receipt into an empty folder and open the result. For an encrypted example, try the [sample vault](Samples/RestoreDrill).

## Testing and documentation

| | Evidence | Limits |
| --- | --- | --- |
| **Mac** | [Compatibility and testing](Docs/Mac.md#compatibility-and-testing) · [Cloud Drive tests](Docs/CloudDrive.md#verification) | Tested on Apple silicon. Physical Intel hardware and additional Macs still need validation. Google verification and Dropbox production review are pending. |
| **Windows** | [15 automated tests and 27 installed-app scenarios](Docs/Windows.md#test-results) on Windows Server 2025 x64 | Windows 10 and 11 client editions and live hosted cloud accounts still need testing. [Platform differences](Docs/Windows.md#windows-differences) |
| **Recovery** | [Recovery guide](Docs/Recovery.md) · [Transfer results](Docs/Cloud.md#observed-on-18-december-2026) | Tests used generated data. Losing the kit or key can make encrypted files unrecoverable. |

## Build from source

| Platform | Source | Build and test |
| --- | --- | --- |
| macOS | [Swift app and tools](Sources/) | [Mac build instructions](Docs/Mac.md#build-and-verify) |
| Windows x64 | [Electron app, Go helpers and installer](Windows/) | [Build and verify the Windows preview on macOS](Windows/BUILD.md) |

See also [cloud setup](Docs/CloudDrive.md), [Mac privacy notes](Docs/Mac.md#privacy-upgrades-and-removal), and [artwork credits](Docs/Mac.md#artwork-and-credits).
