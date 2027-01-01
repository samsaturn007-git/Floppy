<p align="center">
  <a href="#mac-demo"><img src="Docs/Media/floppy.webp" width="100%" alt="Floppy. Make room for the files you want to keep. The Mac dashboard shows free space, a breakdown by category, and shortcuts for copying and restoring files."></a>
</p>

<p align="center">
  <strong>macOS 26.2+</strong> &nbsp;·&nbsp; Apple silicon and Intel &nbsp;·&nbsp; <strong>Windows x64</strong> &nbsp;·&nbsp; RC4
</p>

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.4.0/Floppy-1.4.0.dmg"><strong>Mac 1.4.0 (DMG)</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.2/Floppy-1.5.0.dmg"><strong>Mac RC2 (DMG)</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/Floppy-Setup-x64.exe"><strong>Download Windows RC4 (EXE)</strong></a> &nbsp;·&nbsp;
  <a href="#mac-demo">Watch demo</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="#shortcuts">Shortcuts</a>
</p>

**Floppy shows you what’s filling your disk and helps you decide what to keep.** Find the second copy of a photo, sort a folder of scans, or move a finished project to a cloud drive. After copying a file, Floppy reads it back and compares it with the original.

Try a [first restore](#try-a-restore) with the sample files. You can do it offline, without connecting a cloud account.

## Mac demo

Follow Aurora.jpg from Space Map to Restore Files. Choose which of two identical photos to keep, then watch Floppy verify the backup byte by byte.

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/raw/refs/heads/main/Docs/Media/Floppy-Mac-Demo.mp4"><img src="Docs/Media/mac-demo.webp" width="100%" alt="Floppy finds two copies of Aurora.jpg, backs up the selected photo, and shows the verified copy in Restore Files."></a>
</p>

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/raw/refs/heads/main/Docs/Media/Floppy-Mac-Demo.mp4"><strong>Download the demo with sound</strong></a> &nbsp;·&nbsp; 24 seconds &nbsp;·&nbsp; 1080p MP4
</p>

<details>
<summary>Full Mac tour and walkthrough (48 seconds)</summary>

[![Watch Floppy for Mac compare photos, suggest filenames, connect cloud accounts, verify a copy, and prepare an encrypted share.](Docs/Media/demo.webp)](https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0/Floppy-Mac-Tour.mp4)

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.0.0/Floppy-Mac-Tour.mp4"><strong>Download the full Mac demo with sound</strong></a> &nbsp;·&nbsp; 48 seconds &nbsp;·&nbsp; 1080p &nbsp;·&nbsp; 60 fps
</p>

The film uses Floppy’s Mac interface with sample files, storage figures, and accounts. The pointer and transitions are animated. The inline preview is silent.

| Time | On screen |
| --- | --- |
| 0:00 | The Floppy bird appears over a lake at sunrise. |
| 0:04 | Overview opens into Space Map. Media occupies the biggest bubble. |
| 0:10 | Free Up Space finds two copies of Summit.jpg. The review marks one to keep. Both remain on disk. |
| 0:16 | Organize suggests names and folders for three scans. The first suggestion is September Invoice.txt in the Invoices folder. |
| 0:24 | Cloud Drive shows three accounts mounted in Finder, then opens Add an Account. |
| 0:32 | Copy & Verify checks Pacific coast.jpg. Restore Files shows the verified copy in Archive. |
| 0:40 | Sharing opens the encrypted file panel. Send the key separately. |
| 0:44 | The film closes with the project address and available platforms. |

</details>

## Features

<p>
  <a href="Docs/Mac.md#suggestions-and-browsing">
    <picture>
      <source media="(max-width: 700px)" srcset="Docs/Media/discover-small.webp">
      <img src="Docs/Media/discover.webp" width="100%" alt="Space Map. Larger bubbles show which categories use the most disk space. Review duplicate files and choose which copy to keep.">
    </picture>
  </a>
</p>

<p>
  <a href="Docs/CloudDrive.md">
    <picture>
      <source media="(max-width: 700px)" srcset="Docs/Media/drive-small.webp">
      <img src="Docs/Media/drive.webp" width="100%" alt="Cloud Drive. Google Drive, Dropbox, and OneDrive appear together in Finder. Open a file in your usual app and save changes to the same account.">
    </picture>
  </a>
</p>

<p>
  <a href="Docs/Mac.md#day-to-day-use">
    <picture>
      <source media="(max-width: 700px)" srcset="Docs/Media/organize-small.webp">
      <img src="Docs/Media/organize.webp" width="100%" alt="Organize. Review a suggested change from Scan 001.txt to September Invoice.txt in the Invoices folder. Text recognition runs locally.">
    </picture>
  </a>
</p>

<p>
  <a href="#try-a-restore">
    <picture>
      <source media="(max-width: 700px)" srcset="Docs/Media/recover-small.webp">
      <img src="Docs/Media/recover.webp" width="100%" alt="Recovery. Restore Files shows a verified copy of Pacific coast.jpg, ready to restore into a new folder.">
    </picture>
  </a>
</p>

<p align="center">
  <a href="Docs/Mac.md">Mac guide</a> &nbsp;·&nbsp;
  <a href="Docs/Windows.md">Windows guide</a> &nbsp;·&nbsp;
  <a href="Docs/CloudDrive.md#account-setup">Connect an account</a> &nbsp;·&nbsp;
  <a href="Docs/Recovery.md">Recover a vault</a>
</p>

## Play and build from a cloud folder

Choose **Cloud Drive → Workspaces → Run from Cloud** to run code or stream a compatible Mac game without first copying the whole folder. Your Mac runs the software. Game streaming is experimental and macOS may read the full signed app. [Setup and limitations](Docs/CloudDrive.md#run-from-cloud)

### Use an external drive

Open **Cloud Drive → Workspaces** to add a Mac game folder, clone a Git repository onto an SSD or open a project in Terminal or your editor. Active files stay on your chosen disk. Save manual backups to a cloud account and restore a verified copy when you need it. [Workspaces guide and compatibility](Docs/CloudDrive.md#games-and-projects)

## New in Mac 1.5.0 RC2 and Windows 1.1.0 RC4

Pause a scan, let it continue in the background or reopen the last completed results. Check how much free space has changed in **Activity**. Open **Explore Floppy** to find a tool by name or task, and set separate light and dark themes in **Settings → Appearance**.

[Mac keyboard and VoiceOver guide](Docs/VoiceOver.md) · [Windows keyboard and Narrator guide](Windows/README.md#keyboard-and-narrator-guide)

## New in Floppy 1.4.0 for Mac

**Scan This Mac** measures disk usage and reviews visible files across your home folder. Choose a duplicate size limit, compare matching files and filter the final review by path. The menu bar shows an hour of free-space readings. **Activity → Last Four Weeks** shows what moved to Trash, what came back and which caches were permanently removed.

Cache cleanup uses Trash by default. **Skip Trash** is permanent. Automatic permanent cleanup requires separate opt-in. [Review and recovery](Docs/Mac.md#review-and-recovery) · [Sample cleanup](https://samsaturn007-git.github.io/demo.html) · [Storage guides](https://samsaturn007-git.github.io/guides.html)

### Personal folders and Cloud Drive

Choose **Quick Scan** in **Overview** or **Free Up Space** for a single review across six personal folders. In the 1.4 release, choose **Scan My Files**. The list ranks categories by size and removes overlap from the review total. **Cloud Drive** adds automatic retries, Finder Favorites and a Desktop alias. [Feature comparison](Docs/Milestones.md#trashmac-feature-comparison) · [Drive recovery](Docs/CloudDrive.md#connection-recovery)

## From the menu bar

Right-click Floppy in the Dock and choose **Move to Menu Bar**. Floppy hides its window and Dock icon while transfers, automations and mounted drives keep running. Click the bird to reopen Floppy, check uploads, mount or eject your drive, or choose **Show in Dock**. **Quit Floppy** exits the app.

Choose **Cloud Drive → Rename** to name the Finder volume. Manage the sidebar and Desktop shortcuts in **Finder & Spotlight**. If the sidebar entry is missing, drag the named drive from there to Finder Favorites. Choose which account opens first and how long to keep unused cache files. [Mac setup guide](Docs/Mac.md#new-in-110)

<img src="Docs/Media/desktop.webp" width="100%" alt="Floppy in Mac dark mode. The Sharing workspace offers encrypted files, readable copies, and offline recovery. The menu bar panel shows free space, mounted drives, and quick actions.">

### More ways to use Floppy

- **Work from the cloud.** Connect Google Drive, Dropbox, OneDrive, Box, Nextcloud, or WebDAV. Access account folders in Finder or File Explorer. [Verified offload](Docs/CloudDrive.md#finder-editing-and-recovery) checks the uploaded file before replacing an eligible original with a shortcut.
- **Take files offline.** Keep read-only snapshots for a trip. On Mac, search cloud filenames in Spotlight, play movies on demand, and trim a clip. Windows RC4 records clips in WebM.
- **Tidy Downloads.** Review newly arrived files, preview rules by kind, extension, or month, and undo eligible moves in Activity. Automatic moves require a separate opt-in.
- **Protect earlier versions.** Keep versions in an encrypted vault. Use the [offline reader or command-line tool](Docs/Recovery.md) with the matching recovery kit.
- **Move to a new computer.** Plan a migration, archive applications, and back up supported editor settings. The [Windows guide](Docs/Windows.md#windows-differences) explains installation and restore limits.
- **Review agent requests.** Enable the [optional local MCP interface](Docs/Mac.md#optional-local-agent-interface) for a specific folder. Decide whether to share filenames and approve proposed changes inside Floppy.

## Install

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.4.0/Floppy-1.4.0.dmg"><img src="Docs/Media/mac.png" width="332" alt="Download Floppy 1.4.0 for Mac · Universal DMG"></a>
  &nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/Floppy-Setup-x64.exe"><img src="Docs/Media/windows.svg" width="332" alt="Download Floppy for Windows · x64 EXE · RC4"></a>
</p>

**[Mac 1.4.0](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.4.0)** · Open the DMG and drag Floppy into Applications. Requires macOS 26.2 or later. The app is ad hoc signed and lacks Apple notarization. [Verify the DMG](https://github.com/samsaturn007-git/Floppy/releases/download/v1.4.0/Floppy-1.4.0.dmg.sha256).

**[Mac 1.5.0 RC2 · build 38](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.5.0-mac-rc.2)** · [Download the universal DMG](https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.2/Floppy-1.5.0.dmg) · [Verify the DMG](https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.2/Floppy-1.5.0.dmg.sha256). This prerelease is ad hoc signed and has no Apple notarization. Use a separate macOS user to keep your existing profile intact.

**[Windows x64 · 1.1.0 RC4](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.1.0-windows-rc.4)** · This prerelease is unsigned. Run the [installer](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/Floppy-Setup-x64.exe) and open Floppy from Start, or extract the portable ZIP and open `Floppy.exe`. Install [WinFsp](https://winfsp.dev/rel/) only if you want a drive letter.

[Portable ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/Floppy-Windows-x64.zip) · [Source ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/Floppy-Windows-Source.zip) · [SHA-256 checksums](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.4/SHA256SUMS)

> [!IMPORTANT]
> Neither prerelease can add new Google Drive accounts. Start with disposable files and keep independent backups. Deleting a file on a mounted drive can delete it from the provider too. Wait for uploads before ejecting. Store recovery kits and share keys separately from the files they unlock.

### Try a restore

1. Scan a test folder in **Free Up Space**. The [sample inbox](Samples/Inbox) includes two matching files.
2. If the category dashboard appears, open **All Files**. Select one file, choose **Review Copy**, and copy it to a different folder. Keep the original.
3. Open **Activity**, find the verified copy, and choose **Restore To**. Pick an empty folder and open the restored file.

For an encrypted example, try the [sample vault and recovery kit](Samples/RestoreDrill).

## Shortcuts

| Action | Mac | Windows |
| --- | --- | --- |
| Explore Floppy | ⌘ Shift K | Ctrl Shift K |
| Open the Action Ring | Control Shift Space | Ctrl Shift Space |
| Read current status | ⌘ Shift I | Ctrl Shift I |
| Scan a folder | <kbd>⌘</kbd> <kbd>O</kbd> | <kbd>Ctrl</kbd> <kbd>O</kbd> |
| Connect a drive | <kbd>⌘</kbd> <kbd>K</kbd> | <kbd>Ctrl</kbd> <kbd>K</kbd> |
| Copy files | <kbd>⌘</kbd> <kbd>U</kbd> | <kbd>Ctrl</kbd> <kbd>U</kbd> |
| Restore files | <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>R</kbd> | <kbd>Ctrl</kbd> <kbd>Shift</kbd> <kbd>R</kbd> |
| Find | <kbd>⌘</kbd> <kbd>F</kbd> | <kbd>Ctrl</kbd> <kbd>F</kbd> |
| Undo the last eligible move or removal | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>Z</kbd> | <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>Z</kbd> |

## Inside Floppy

[Mac PRD](Docs/PRD-Mac.md) · [Windows PRD](Docs/PRD-Windows.md) · [Competitive research and shared requirements](Docs/ProductResearch.md) · [Build 35 milestones](Docs/Milestones.md)

**Mac 1.5.0 RC2 (build 38)** is the current [release candidate](Docs/Mac-M9.md). The stable Mac download is 1.4.0 (build 35). Test the candidate with a separate macOS user and disposable files. It shares the installed app’s profile and omits the Google sign-in client.

On Mac, [M5 file search and Quick Actions](Docs/Mac-M5.md) adds on-device text search, Finder Services, a persistent file shelf and reviewed CLI proposals. [M6 local tools](Docs/Mac-M6.md) adds image redaction, PDFs, video and audio conversion, print layouts, QR codes and invoices. [M7 System Tools](Docs/Mac-M7.md) adds file explanations, local history auditing, Docker review, reset and repair, update checks and process monitoring. In M7, schedules default to dry runs. Only verified Go build archives can move automatically, always to Trash.

[M8 Desktop Utilities](Docs/Mac-M8.md) adds opt-in clipboard history and a paste queue, screenshots, color sampling, focus and awake timers, screen cleaning and Music controls. Mail, the Chrome companion and a one-file ClamAV review are separate requests. Open **File → Desktop Utilities** in the Mac development build.

[M9 Release Pilot](Docs/Mac-M9.md) adds a local trial walkthrough, test devices, placement limits and a rollback drill in build 36. Open **File → Release Pilot**. Billing and analytics remain off. The [field and independent review](Docs/Mac-M9-Review.md) is still open.

The development builds add **Quick Actions** for a selected file, **Fit image** for local JPEG copies and a cloud-space comparison in **Free Up Space**. Each PRD includes screenshots, current limits and milestones for the remaining work.

Follow a copy from the [Mac review sheet](Sources/Floppy/Connect.swift) to the [transfer code](Sources/Core/Transfer.swift), or inspect the [Windows file engine](Windows/app/engine.js). Both apps use the [same vault format](Docs/Recovery.md).

| Platform | Build | Test coverage |
| --- | --- | --- |
| [Mac](Sources/) | [Swift build and checks](Docs/Mac.md#build-and-verify) | [Tested on Apple silicon](Docs/Mac.md#compatibility-and-testing). Physical Intel hardware and other Macs still need testing. Google verification and Dropbox production review are pending. |
| [Windows](Windows/) | [Build and verify on macOS](Windows/BUILD.md) | [RC4 passed 124 automated tests and five Electron suites](Docs/Windows-Integration.md#local-evidence) on macOS. Windows 10 and 11 desktops and live hosted accounts still need testing. |

[Cloud Drive tests](Docs/CloudDrive.md#verification) · [Transfer results](Docs/Cloud.md#observed-on-18-december-2026) · [Mac privacy and removal](Docs/Mac.md#privacy-upgrades-and-removal) · [Artwork credits](Docs/Mac.md#artwork-and-credits) · [Report an issue](https://github.com/samsaturn007-git/Floppy/issues/new/choose)
