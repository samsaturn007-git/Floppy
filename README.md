<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Docs/Media/Floppy-Dark.png">
    <img src="Docs/Media/Floppy-Light.png" width="620" alt="Floppy">
  </picture>
</p>

<h3 align="center">Make room for the files you want to keep.</h3>
<p align="center">See what fills your disk, compare duplicates and verify a copy before you let go of the original.</p>

<p align="center">
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.3/Floppy-1.5.0.dmg"><img src="Docs/Media/mac-download.svg" width="300" alt="Download for Mac · 1.5.0 RC3 · Universal DMG"></a>
  &nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/Floppy-Setup-x64.exe"><img src="Docs/Media/windows.svg" width="300" alt="Download for Windows · 1.1.0 RC5 · x64 EXE"></a>
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp; · &nbsp;
  <a href="https://samsaturn007-git.github.io/demo.html">Try the browser demo</a> &nbsp; · &nbsp;
  <a href="#try-a-restore">Try a restore</a> &nbsp; · &nbsp;
  <a href="#shortcuts">Shortcuts</a> &nbsp; · &nbsp;
  <a href="https://github.com/samsaturn007-git/Floppy/releases">All releases</a>
</p>

<p align="center"><strong>New in both prereleases</strong> &nbsp; Google Drive sign-in &nbsp; · &nbsp; In-app updates &nbsp; · &nbsp; A new Floppy icon</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Media/Overview-Dark.png">
  <img src="Docs/Media/Overview-Light.png" width="100%" alt="Floppy’s Overview with Quick Scan, free space, and a disk chart broken down by category.">
</picture>

## Start with a folder

**Quick Scan** reviews your personal folders. To start smaller, press **⌘ O** on Mac or **Ctrl O** on Windows and choose one folder. Pause a scan, leave it running in the background, or reopen the last completed result. Check its date before acting on it.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>What’s taking up space?</h3>
      <p>Open <strong>Space Map</strong> and follow the largest categories down to individual files. Use <strong>Activity</strong> to see how your free space has changed.</p>
      <a href="Docs/Mac.md#review-and-recovery">Review and recovery →</a>
    </td>
    <td width="50%" valign="top">
      <h3>Which copy should I keep?</h3>
      <p>Compare matching files, mark a keeper and review the paths. <strong>Copy &amp; Verify</strong> reads the destination back and checks it against the original.</p>
      <a href="#try-a-restore">Practice with sample files →</a>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Can I work from the cloud?</h3>
      <p>Connect a provider, browse files in Finder or File Explorer, and keep selected files offline. Check pending saves before ejecting.</p>
      <a href="Docs/CloudDrive.md">Cloud Drive guide →</a>
    </td>
    <td valign="top">
      <h3>Can I undo a change?</h3>
      <p>Find a verified copy in <strong>Activity</strong> and restore it to another folder. Keep vault recovery kits and share keys separate from the files they unlock.</p>
      <a href="Docs/Recovery.md">Recovery tools →</a>
    </td>
  </tr>
</table>

## Install

| Platform | Current prerelease | Other downloads |
| --- | --- | --- |
| **Mac** · macOS 26.2+ · Apple silicon and Intel | [1.5.0 RC3 · build 39](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.5.0-mac-rc.3) | [App ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.3/Floppy-Mac.zip) · [Checksums](https://github.com/samsaturn007-git/Floppy/releases/download/v1.5.0-mac-rc.3/Floppy-1.5.0.sha256) |
| **Windows** · x64 | [1.1.0 RC5 · build 1.1.0.10](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.1.0-windows-rc.5) | [Portable ZIP](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/Floppy-Windows-x64.zip) · [Checksums](https://github.com/samsaturn007-git/Floppy/releases/download/v1.1.0-windows-rc.5/SHA256SUMS) |

**Mac** · Open the DMG, drag Floppy into Applications and launch it from there. The app is ad hoc signed and lacks Apple notarization. macOS may block launch. [Mac 1.4.0](https://github.com/samsaturn007-git/Floppy/releases/tag/v1.4.0) remains available as the stable release.

**Windows** · Run Setup and open Floppy from Start, or extract the entire portable ZIP and open `Floppy.exe`. Windows may warn about this unsigned build. Install [WinFsp](https://winfsp.dev/rel/) only for a drive letter. Native Cloud Files folders need a fixed NTFS disk.

### Get the next update

Install one of these builds manually once. Floppy checks GitHub at launch and every six hours. When **Update available** appears, select it to review the version and download size. Choose **Update and Restart** when you’re ready. Floppy checks the release signature and the downloaded file before installing.

Use **Settings → Diagnostics** for a manual check or to turn off automatic checks. [How updates and rollback work](Docs/Updates.md)

### Connect Google Drive

Choose **Cloud Drive → Add Account → Google Drive** and finish signing in through your browser. Review the full Drive permission before approving it. You can keep using Floppy’s local storage tools without connecting an account. [Google Drive setup](Docs/CloudDrive.md) · [Privacy](Website/privacy.html)

> [!IMPORTANT]
> Start with disposable files and keep an independent backup. Deleting a file from a mounted drive can delete it online. Finish uploads, export unsent edits and eject mounted drives before changing builds.

## Try a restore

1. Scan the [sample inbox](Samples/Inbox) in **Free Up Space**. Open **All Files** if you see the category view.
2. Select a file, choose **Review Copy** and pick another folder. Keep the original.
3. Open **Activity**, find the verified copy and choose **Restore To**. Pick an empty folder and open the recovered file.

For an encrypted example, try the [sample vault and recovery kit](Samples/RestoreDrill). The [offline reader](Companion/Floppy-Recovery.html) is also included in the Mac and Windows packages.

## Shortcuts

<img align="right" width="246" src="Docs/Media/Action-Ring.png" alt="The Action Ring with Clipboard selected. Tab switches between Desktop Utilities and Quick Actions.">

Press **Control Shift Space** while Floppy is running. Use **Tab** to switch rings, then select a tool with the arrow keys or numbers **1–8**.

| Action | Mac | Windows |
| --- | --- | --- |
| Explore Floppy | ⌘ Shift K | Ctrl Shift K |
| Hear current status | ⌘ Shift I | Ctrl Shift I |
| Scan a folder | ⌘ O | Ctrl O |
| Connect a drive | ⌘ K | Ctrl K |
| Copy files | ⌘ U | Ctrl U |
| Restore files | ⌘ Shift R | Ctrl Shift R |
| Settings | ⌘ , | Ctrl , |

[VoiceOver on Mac](Docs/VoiceOver.md) · [Keyboard and Narrator on Windows](Windows/README.md#keyboard-and-narrator-guide)

<br clear="right">

## Inside Floppy

| | User guides | Build and test |
| --- | --- | --- |
| **Mac** | [Storage and cleanup](Docs/Mac.md) · [Finder](Docs/CloudDrive.md) · [Desktop utilities](Docs/Mac-M8.md) | [Swift build](Docs/Mac.md#build-and-verify) · [Release checks](Docs/Mac-M9.md) |
| **Windows** | [Installation and recovery](Docs/Windows.md) · [User guide](Windows/README.md) | [Build on macOS](Windows/BUILD.md) · [Integration record](Docs/Windows-Integration.md) |
| **Shared** | [Vault format](Docs/Recovery.md) · [Local agent tools](Docs/Mac.md#optional-local-agent-interface) | [Publish a signed update](Docs/Updates.md#publishing-a-new-build) · [Artwork](Docs/Media/Floppy-Brand.png) |

The current candidates still need field testing on Intel Macs, physical Windows machines and live cloud accounts. [Report a problem](https://github.com/samsaturn007-git/Floppy/issues/new/choose) with your platform, app version and steps to reproduce it. Remove private paths and account details from screenshots and logs.
