# Windows test results

19 December 2026 · Floppy 1.0 preview · x64

The test run used a fresh GitHub-hosted Windows Server 2025 Datacenter VM, build 26100.

The job reconstructed the installer from the private base build and changed bytes, verified its SHA-256 before execution, checked the embedded ZIP and ran setup. Local verification compared that ZIP byte for byte with the portable distribution and checked the architecture of all executables.

| File | SHA-256 |
| --- | --- |
| Floppy-Setup-x64.exe | `17d072fce1147a9a6f32de6ba1d0ab17fbc66348b94e7b03f772fab82d942371` |
| Floppy-Windows-x64.zip | `44d731d2ca751278ade46551eff02a771bf5b2676bc5d43807937449e1b7c4ea` |

## Coverage

The automated suite ran 15 unit and integration tests plus 27 desktop scenarios. The desktop suite used the installed executable, a fresh profile, and generated files. It combined UI interactions with calls to Floppy’s renderer bridge. Native file chooser and Explorer reveal calls were substituted during clip editing.

| Area | Checks |
| --- | --- |
| Setup and shell | Confirmation dialog, installation, Start menu target, first window, application discovery, tray close and reopen, edge tray lifecycle, startup registration and removal, shortcuts, archive and verified extraction including an empty directory. |
| Interface | All 12 sidebar workspaces, search, selections, small window, dark mode, volume statistics, disk categories, drag-and-drop review and cancellation. |
| File safety | Copy, independent verification, collision handling, duplicate grouping, hard links, stale reviews, Recycle Bin, Put Back, offline copy removal and recovery. |
| Organization | Explorer Send to shortcut and second process delivery, explicit selection scope, PDF title extraction, English OCR, folder suggestions, exclusions, numbered destination conflicts and undo. |
| Recovery and sharing | Mac sample vault, recovery CLI, deleted versions, locked vaults, recovery kits, encrypted packages, wrong credentials, altered data and independent reader checks. |
| Media | Trim a synthetic 3-second WebM, save and decode the resulting clip. |
| Automation and agents | Watcher stability, editor layout backup and rollback, six-tool discovery, proposal approval, replay rejection, undo, revocation, local and portable plugin export and portable command launch. |
| Storage | Windows credential protection, verified offload and undo, transfer interruption after 8 MiB and resume after relaunch, readback, sparse cache exclusion, WinFsp drive with two local accounts, scanning, editing, renaming, ejecting and remounting. |

The Mac Swift reader opened the Windows-generated vault and three encrypted shares. It compared restored bytes with the generated originals. Separate bidirectional tests on macOS used the Swift Core and Windows JavaScript implementations, including empty, Unicode-named and over-32-MiB files. The Windows runner also restored a vault generated on Mac.

## Limits

This evidence covers a server VM with disposable data. It does not certify Windows 10 or 11 client editions, ARM PCs, upgrade installs, physical reboots, all screen scales, real user profiles, hardware failures or production data. The test invoked the installed Explorer shortcut target and arguments. It did not click through an interactive Explorer context menu or perform a full logoff and login. Hosted cloud sign-in, live provider transfers, network failures and third-party plugin hosts require separate validation. Local folder accounts exercised the transfer and mount paths. The Nextcloud login test used controlled responses.

The build is unsigned. Windows uses Explorer, WinFsp, Windows Settings and local English OCR. Apple Intelligence, Finder extensions, Spotlight, Mac application support-data cleanup and native Mac movie export do not have identical Windows implementations. See the Windows guide in the project documentation.

## Desktop checks from the Windows log

- All workspaces, scan and keyboard search
- Volume statistics and storage categories
- Compact window, dark mode, duplicate review and suggested names
- Local OCR and PDF headings, folder suggestions and numbered conflicts
- Drop a local file for review and cancel without copying
- Movie playback, trim, save and decode output
- Verified copy, collision-safe restore, duplicate grouping
- Organize and undo
- Write, lock and recover private vault
- Encrypted share and incorrect key rejection
- Offline snapshot verification
- Windows installed app inventory
- Explorer Send to shortcut, second launch and explicit selection
- Launch at login registration and removal
- Edge tray creation and shutdown
- Packaged agent, approving a proposal, undo and revocation
- Local and portable desktop plugin exports
- Windows shortcut
- Archive and verified extraction
- Recycle Bin and Put Back
- Tray close and reopen
- DPAPI configuration and local account round trip
- Stop a real transfer after a verified checkpoint
- Verified offload, shortcut, undo and retained remote copy
- Activity persisted after relaunch, vault relocked
- Resume the interrupted download after relaunch and compare bytes
- WinFsp mount, write, independent readback, eject, remount
