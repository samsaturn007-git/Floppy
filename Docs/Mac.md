<img src="../Sources/Floppy/Resources/FloppyBird.png" width="108" alt="Floppy bird outline">

# Floppy for Mac · 1.3.2

Use Google Drive, Dropbox, OneDrive, Box, Nextcloud and WebDAV as a writable drive in Finder. Floppy fetches file data on demand, caches it locally and sends your saves back to the account you picked. Local tools for finding large files, making verified copies and restoring them work offline without an account.

**[Download Floppy 1.3.2 for Mac](https://github.com/samsaturn007-git/Floppy/releases/download/v1.3.2/Floppy-1.3.2.dmg)** · Build 30 for Apple silicon and Intel, macOS 26.2 or later. To upgrade, finish uploads, eject the old drive and quit Floppy. Open the DMG and drag Floppy into Applications.

The app has an ad hoc signature and lacks Apple notarization. Google verification and Dropbox production review are pending. Keep independent backups. Use test data first. Vault imports always keep the original. Read [compatibility and testing](#compatibility-and-testing) before using the app with important files.

## Extend your Mac’s storage in Finder

1. Choose **Overview → Cloud Drive → Add Account → Sign in with Google** or choose another provider. Apps running as you can access mounted files. Eject after uploads finish.
2. In Finder, open **Floppy** and save a test document inside an account folder. Floppy checks for changes while mounted. File access uses your provider’s quota and a local cache. The capacity of your startup disk stays the same.
3. Check **Cloud Drive** for space by account, queued saves and retries. Choose **Refresh Drive** to check folders on next access and retry failed uploads. A complete unsent edit can be copied out with **Unsent copies → Save As**. Wait for uploads before ejecting.
4. To reconnect when you sign in, enable **Mount at launch and resume uploads** in Cloud Drive, then enable **Launch at login** just below it. Approve the login item if macOS asks. A provider can restart an interrupted upload from the beginning. Leave the cache and account in place until the queue clears.
5. To search your cloud from Spotlight, enable **Find cloud filenames in Spotlight**. Use **Refresh Index** to pick up new names sooner. Names and account labels will be searchable on this Mac.

If two people save different edits to a Google Drive file, look for **Floppy conflict** in the same folder. Compare both versions before removing either one. See [how recovery works](CloudDrive.md#google-drive-conflicts-and-crash-recovery) for the limits of this protection.

Finder deletions sync too. Keep a separate backup. Provider limits and charges apply. Box sign-in uses Floppy’s hosted token service. Read the [Cloud Drive guide](CloudDrive.md) for setup, timing and recovery.

## Using the dashboard

Open **Space Map** in the sidebar or the center of the **Disk usage** chart. Each bubble’s area represents allocated bytes. Hover over a bubble or a row to see the byte count and percentage. Select a category, then open folders to inspect their contents. The list includes every measured item at the current level, even when the graph groups smaller items into one bubble. Use ⌘F to filter this level, ⌘[ to go back, or select a file to reveal it in Finder. Each folder opens with a fresh measurement, so changes to files or hard links shared across folders can affect totals.

**Overview** shows available disk space, the Mac’s processor, installed memory and macOS version. Open **Storage Settings** for a system-wide breakdown. **Disk usage** measures local folders and APFS system volumes in the background. Hover over a segment for its share, then click to explore the largest locations and reveal them in Finder. Sizes estimate allocated bytes. Hard links within the folder scan count once, while APFS clones can share space. Open **Scan coverage** to see additional locations, blocked paths and APFS volume sizes. Floppy discovers local folders on each Mac, including hidden home items, application containers and the Bin. **Unmeasured** is the difference between used space and measured allocations. Its size does not indicate reclaimable space. Floppy counts denied items without estimating their sizes. Full Disk Access is optional and grants broad access. Reopen Floppy after changing access. Some system files can remain restricted. Floppy skips other mounted volumes and known sync and vault folders. The Media category includes local Music, Movies and Pictures data. Readable Photos libraries appear as a single item each. macOS may ask for access to these locations. Turn off automatic measurement in **Settings → Files → Scanning**. **Scan details** shows the selected folder, installed apps and Cloud Drive status separately. **Suggestions** lists possible follow-up actions. Choose **Scan Folder** (⌘O) to find large files. Drag files into the window or choose **Copy Files** (⌘U) to review a copy. Use **Connect a drive** (⌘K) to add a destination. **Restore files** (⇧⌘R) searches file receipts and connected drives. For a vault, open the drive and unlock it to export files. Unfinished tasks appear in **Activity**.

## Suggestions and browsing

**Applications** checks the shared and personal Applications folders in the background at launch. Browse names immediately, then sort by size or access time, filter by running state, related data or archive status, and group by size, folder, status or initial. Expand an app to measure related data. Access times can reflect background activity.

**Free Up Space** and **Organize** share a metadata scan of Downloads, or the last eligible local folder you scanned under your home directory. If Overview shows **Waiting for macOS access**, respond to the macOS prompt or use **Choose…** in Storage details to pick a folder. After the folder opens, Floppy counts files and calculates their size on disk. To stop launch scans and forget that folder, turn off **Settings → Files → Scanning → Scan a local folder at launch**. The list stays in memory. The startup scan skips known sync locations, vaults and nested volumes. Use **Choose Folder** to check a different location. Connected drives load when opened. Locked vaults stay locked.

**Overview → Suggestions** uses local file details to identify large apps, older installers, files to archive and loose files to organize. Sizes describe the items under review. They do not guarantee free space. A size match only suggests a duplicate check. Comparing contents requires approval. Review a suggestion, narrow the results or use **Review All** for the visible files. Nothing is removed by scanning.

Use **Sort** and **Group** in the file browser, Applications, drive and vault views or Activity. Unfinished jobs stay visible above filtered receipts. **Settings → Desktop** offers **Dark Mode**, **Light Mode** and **System**. **Settings → Privacy & recovery → Vault previews** limits the in-memory cache of encrypted blocks. It clears on lock.

## New in 1.3.2

Release packaging checks the Apple silicon and Intel code and signatures for the app, Cloud Drive helper, recovery tool and Desktop agent. It also verifies the agent bundled in the Desktop plugin.

## New in 1.3.1

Choose **Stream & Play → Open With Folder** to give a trusted game its read-only folder at launch. This fixes a startup stall when a game needs levels or textures stored beside the app. Choose **App Only** for games that cannot open folders. **Asset Help** explains how to check for a pending macOS permission request.

## New in 1.3.0

Use **Cloud Drive → Workspaces → Run from Cloud** for a trusted game or coding project already stored in a cloud folder. Game streaming is experimental. Your Mac runs the software, and cloud files load as requested. No SSD is required. macOS can read the entire signed app for verification. [Setup and limitations](CloudDrive.md#run-from-cloud)

## New in 1.2.0

Open **Cloud Drive → Workspaces** to play a Mac game from an external SSD, clone a Git repository directly to that disk or add an existing project. Copy folders between disks and back them up to a cloud provider. Keep the active files on the Mac or SSD. [Game compatibility, Git setup and backup instructions](CloudDrive.md#games-and-projects)

## New in 1.1.0

- Right-click the Dock icon and choose **Move to Menu Bar**. The window and Dock icon disappear. Transfers, scheduled work and Cloud Drive stay active. Click the bird, then click the Floppy heading to reopen the window. **Show in Dock** restores the icon. **Quit Floppy** checks for active work and exits.
- **Settings → Desktop → Show Floppy in** offers **Dock and Menu Bar**, **Menu Bar Only** and **Dock Only**. Menu Bar Only starts without opening the workspace. Turn on **Launch at login** to start this way each time you sign in.
- **Cloud Drive → Rename** sets the Finder volume name. Close open files and wait for pending uploads before renaming a mounted drive. Choose **Use Default** to return to Floppy. The old `<` server entry disappears after ejecting the previous version’s mount. Drag the named drive under **Finder & Spotlight** into Finder Favorites to pin it.
- **Finder & Spotlight** lets you open a preferred account or the drive root, and choose whether a manual mount opens Finder. **Local cache** offers 1, 3, 7, 14 or 30 days of retention for unused copies. Eject before adjusting it. [Cloud Drive details](CloudDrive.md#everyday-use)

## New in 1.0.0

- **Free Up Space → Move** verifies your cloud upload and leaves a Finder shortcut in the original folder. Open it while Cloud Drive is mounted. Use **Recently Deleted → Put Back** to undo the move before emptying Trash.
- **Cloud Drive → Offline copies → Keep Offline** saves read-only snapshots with a separate storage budget. These files remain available after ejecting.
- **Cloud Drive → Local cache** lets you stream new reads without keeping a disk copy. Eject first to change this setting. Pending uploads still need local space. [See test results and limits](CloudDrive.md#in-place-offload-and-offline-copies).

## New in 0.8.2

- Build 24 uses a private connection between Finder and the Cloud Drive helper. Wait for saves to finish, eject any earlier mount and reconnect. [All six providers](CloudDrive.md#build-24-on-one-apple-silicon-mac) passed a combined read, write and remount test on one Mac using four hosted accounts and two local HTTPS servers.

- New Google connections use Floppy’s own desktop OAuth client. Google Drive sign-in is [in Production](CloudDrive.md#publisher-configuration). Google still limits new grants and may show an unverified-app warning until it approves full Drive access. You can also connect an existing Google Drive sync folder. The combined drive root is read-only. Save inside an account folder.

- **Cloud Drive** mounts Google Drive, Dropbox, OneDrive, Box, Nextcloud, WebDAV and local folders together in Finder. Choose **Add Account → Sign in with Google**. Microsoft, Dropbox, Box and Nextcloud also support browser authorization. Choose **Sign in with Box** and approve file access in your browser. Floppy’s service handles authorization and renewal. Files go directly between Box and your Mac. Finder names are automatic. Read the [setup and security guide](CloudDrive.md) first. Build 24 connects to the helper through an owner-only Unix socket. Eject and remount any volume left open by an earlier build.
- **Cloud Drive → Play Movie** starts playback as the player requests data. **Edit Movie** lets you trim to a new clip. In Cloud Drive, opt into Spotlight filename search, adjust the cache while ejected and use Quick Look or Save As on complete cached files. See the [measured results and limitations](CloudDrive.md#streaming-and-cache-tests).
- **Automations → Watch Downloads** suggests names and folders for new files while Floppy is open. Review, edit or skip from the menu bar. In Finder, choose **Services → Organize with Floppy** and select **Suggest Names** to process a selection on this Mac.
- **Activity** lets you undo individual moves and put recorded items back from Trash. Press **⌥⌘Z** for the latest eligible action. Keep Trash intact until you have checked the result.
- **Free Up Space** can verify a cloud upload before sending eligible originals to Trash. You can also choose Trash directly without a backup. **Recently Deleted** can put items back before Trash is emptied.
- **Applications → Uninstall & Review Data** measures eligible signed bundles and matching data. Select the parts to move to Trash. Folder names alone require individual review. Shared groups, protected components and other users’ files stay in place.

## New in 0.7.1

- **Direct Cloud → Receive → Resumable** offers up to three automatic retries after a dropped transfer. This setting starts off. Each retry rechecks the file version and requested byte range. **Pause** cancels a pending retry.
- The app includes an [optional public download diagnostic](Cloud.md#reproduce-the-checks). Run it only on a connection with no data charges. It transfers about 3.9 GB from a fixed public Google Cloud URL and discards the test data.
- The temporary APFS disk test now fills the image during a copy and checks recovery. It also checks long names, case and Unicode collisions, timestamps, permissions and an extended attribute.

## Cloud downloads

- **Direct Cloud → Receive → Resumable** supports ordinary files and encrypted packages. After a pause or restart use the same file URL, provider, region, download mode and private destination folder. [Read the download guide](Cloud.md#pause-and-resume-a-download) before using it.
- Use **Next Page** to browse additional S3 or Google Cloud Storage files. Each page requires a separate request.
- [Transfer test results](Cloud.md#observed-on-18-december-2026) cover real public reads and disposable local HTTPS services.

## Resumable uploads

- **Direct Cloud → Send → New resumable** prepares an encrypted package and a private resume file. Save the key separately. Choose **Resume** after a pause or restart. See [provider requirements and cleanup](Cloud.md#pause-and-resume-an-upload).
- Run `Scripts/live-local.py --multi-gib` to test process interruption and restore with disposable HTTPS servers on this Mac. Allow at least 16 GiB free.

## Sharing and Finder

- Google Cloud Storage supports browser sign-in and accepts bucket URLs or `gs://` paths. Floppy requests read-only access for downloads and read/write for uploads. Bucket authorization is separate from Google Drive. See [sign-in and cost controls](Cloud.md).
- The Mac app supports single-file transfers through 4 GiB. Leave space for an encrypted staging file and a readable copy during recovery. Single uploads start over after an interruption.
- Choose **Connect Drive → Direct Cloud** to browse a folder, upload an encrypted copy, restore a package or download an ordinary file. See [provider setup, public samples and live test results](Cloud.md).
- Use **Sharing → Encrypted Sharing** for one file up to 4 GiB. Save a local package or use your own WebDAV, S3-compatible or Google Cloud Storage folder with remote readback. Send the key separately. Recipients can use the Mac app or the offline browser reader for files up to 128 MiB.
- Choose **Finder…** beside an unlocked vault file for a temporary read-only mount. Local users and applications may read or cache it. Stop closes the preview. Cached copies can remain.
- Read the [setup, limits and second-Mac drill](Preview.md) before testing. The optional live checks use anonymous public cloud reads and isolated local HTTPS servers for writes.

## First restore

1. Open Floppy and select **Free Up Space**. Choose a file you can safely copy.
2. Use **Choose Folder** to change the scan location. Use **Largest Folders** to see direct allocation with hard links counted once. Search names, dates, paths and kinds with ⌘F. Add `>100` or `<10` for size limits in decimal MB. Select a row and press Space for Quick Look.
3. **Find Duplicates** reads contents, which can trigger provider downloads. Select two members of a match group and choose **Review Pair**. Review the keeper and cancel for a dry run.
4. Select files and choose **Review Copy**. Connect an ordinary folder, mounted disk or existing sync folder. For cloud folders always choose sync mode. **Connect a server** hands an existing SMB or HTTPS WebDAV address to macOS for mounting and sign-in. Use a server you trust. Never put credentials in the URL.
5. Choose **Copy & Verify**. Expand a receipt in **Activity** for its SHA-256 digest. Choose **Restore To** and select an empty folder. Existing names are numbered. Check the restored file in its usual app.

## Day-to-day use

- **Making room.** For an eligible verified copy on another volume, use **Activity → Trash Original**. After confirmation, Floppy temporarily restores the actual backup, checks its digest and rechecks both files. Allow temporary free space equal to the file size. A failed check keeps the original. Finder controls emptying Trash. Space can remain occupied by Trash, snapshots and clones. Sync deletions can propagate. Floppy cannot detect every sync folder. Always keep originals if unsure.
- **Migration.** In Free Up Space choose **Plan a Migration** for Desktop, Documents or Downloads. Choose individual files. Activity can create a Finder alias to a verified ordinary copy, check the shortcut and make a new one if needed. The drive must remain available. Floppy leaves your system folders in place.
- **Interrupted work.** Use **Activity → Resume** to compare saved bytes with the source and continue an ordinary copy. After publication Floppy reopens the final file and checks its identity and digest. **Forget** can send a matching partial file to Trash. If a source, staging file or target changed, preserve both versions and review again. Use **Reconcile** for an interrupted organization move. Check Finder and Trash before repeating a cleanup. Vault imports require a new review.
- **Organize.** Check the files to include and choose **Suggest Names** to read supported PDFs, images and text on this Mac. Edit the name and folder for each file before moving it. On supported Macs, Apple Intelligence can suggest titles using words in the text. **Use Rules** previews moves by kind, date, extension or custom folder. In Automations, create a separate rule such as `Move PDF invoices to Accounts`, inspect its fields and select **Preview Matches**. Rules can include existing files. Automatic moves require explicit opt-in. Watch Downloads ignores existing files and always requires review. New files must be stable across two checks about a minute apart while Floppy is open and idle. Pause or remove jobs in Automations.
- **Offline.** Keep a single file or pin a folder with **Automations → Pin Folder**. Supported files and future children get local snapshots. Changed source versions use distinct names. Edited or missing local copies require review. Pause a folder pin before removing downloads. **Remove Download** checks both versions and affects only the snapshot. Edits do not sync back.
- **Applications.** Quit the app first. Archive Copy verifies a signed bundle. Restore into a separate folder for testing. The archive-only removal path tests a restore and keeps support data. The separate itemized uninstaller can also include app data for eligible apps in both Applications folders. Use the vendor uninstaller for complex apps.
- **Layout backups.** Unlock a vault, then select a supported application. Enable daily backups of the listed numeric and Boolean preferences. Keep the target app closed. Missed checks retry while Floppy runs with that vault unlocked. Older snapshots move to Recently Deleted under a seven-day and four-week retention policy. Preview changes before applying. Floppy saves a rollback record in the vault first.
- **Sharing and recovery.** The readable-copy option in Sharing hands files to your chosen system sharing app. Anyone with a downloaded copy can retain it. The offline reader and standalone recovery command work from local storage. Follow the [recovery guide](Recovery.md).
- **Desktop.** Use Settings for menu bar and Dock visibility, launch at login, optional top-edge drag tray, transfer limits, expensive network pauses and local diagnostics. Dragging files starts a review. Closing the window leaves Floppy running. Quit ends the process.

## Optional local agent interface

Access starts disabled. In **Agents → New Client**, choose one ordinary folder and optionally a copy destination. Filenames are opt-in. Clients can forward metadata to their services.

- **Claude, Cursor or other MCP client** shows a local configuration with a path to `floppy-agent` and a bearer token in `FLOPPY_GRANT`. Move the app to its final location first. Store the configuration privately. Revoke access if the token is exposed or you remove the client.
- **ChatGPT Desktop or Codex** offers two exports. For Codex, put Floppy in its final location, choose **Save Local Plugin…** and select a local folder outside synced storage and vaults. Open the revealed `Setup.txt` and run its two installation commands from the new plugin folder. Export again if you move the app. The folder records the helper’s absolute path and contains no grant or key.
- **Save Portable ZIP…** is for [desktop hosts](https://developers.openai.com/plugins/deploy/desktop-only) that accept a bundled helper and resolve its path. The ZIP contains no credentials. Use the local folder for Codex. ChatGPT Desktop support depends on the host and workspace and has not been verified here.

On first use of a plugin, Floppy asks for access to the configured folder for up to 15 minutes. It cannot authenticate the host. Approve only a request you just initiated. Open **Review Agent Requests** in the menu bar or **Agents** in the app to inspect changes. Revoke the grant to stop access. Cloud chats cannot start this local helper.

Test with `tools/list`. The helper uses JSON-RPC on standard input and output. Run `scan` for up to 500 IDs and sizes, then `list_candidates`. Submit a candidate ID with `propose_organization`, `propose_offload` or `propose_trash`. Offload proposals make copies and retain originals. Use a completed organization or Trash proposal ID with `request_undo`. Review exact paths in Agents within 15 minutes. An approval is single-use. Revocation blocks further tool calls. Metadata may be forwarded by your client. Floppy has no remote MCP listener. The grant limits this interface only. A local program may have its own operating system access.

## Compatibility and testing

Floppy 1.3.2 targets macOS 26.2 and later. Build 30 was tested on an Apple silicon Mac running macOS 27.3.1. Both architectures passed package verification. The minimum macOS version, macOS 28, and Intel hardware still need runtime testing.

- **Files and recovery** — Tests covered 10,000 small files, interrupted copies, name collisions, restoring from Trash, and recovery with the standalone reader. Keep an independent backup. Emptying Trash or changing a file outside Floppy can prevent undo.
- **Cloud Drive** — [Provider checks](CloudDrive.md#verification) covered mounted reads, edits, remounting, and recovery of pending writes. Test your own setup with disposable files before relying on it. A physical reboot during an upload and prolonged professional editing sessions still need validation.
- **Organization** — Local OCR and PDF extraction worked with sample documents. Apple Intelligence was unavailable during testing.
- **Distribution** — The app is ad hoc signed. The test Mac could not establish the first-launch experience under standard Gatekeeper settings. An independent security review remains outstanding.

## Build and verify

Use an Apple silicon Mac with matching Command Line Tools or Xcode selected. The default build targets the current architecture. Run `FLOPPY_UNIVERSAL=1 Scripts/build.sh` for both Apple silicon and Intel. After testing the universal build, run `Scripts/package-dmg.sh` to create and verify the versioned DMG and its SHA-256 file. Packaging inspects both architectures and their signatures. Running the optional `Scripts/test-cloud-drive.sh --packaged --intel` check on Apple silicon uses Rosetta and can trigger Apple’s Intel compatibility notification. The Intel build has not been tested on hardware. The tested toolchain was Swift 6.4.4 with the macOS 27.3 SDK and a 26.2 deployment target. Open Package.swift in Xcode to edit or debug. Use the scripts from the source root for the bundled app, icon, reader and helpers. Output defaults to `dist`. Set `FLOPPY_DIST` to an absolute directory to build and package a separate copy. Use that directory in the checksum and open commands below. Quit the previous build before replacing it. Keep macOS security checks enabled.

```sh
Scripts/build.sh
Scripts/test.sh --app --finder
Scripts/test-layout.sh
Scripts/test-cloud-drive.sh
Scripts/test-google-drive.py
Scripts/test-release-wrapper.py
Scripts/verify-clean.sh
Scripts/volume-test.sh
"$(swift build -c release --show-bin-path)/Checks" --cli --large --benchmark --app
Scripts/package.sh
Scripts/verify-artifacts.sh
open dist/Floppy.app
```

The layout test switches between sidebar pages in light and dark mode, resizes a single window, and checks the rendered selection and detail pane. It also checks sheet sizing and visible actions with temporary files, a test vault, and expanded forms. To save the screenshots for visual inspection, run `FLOPPY_LAYOUT_OUTPUT="$PWD/.build/layout-output" Scripts/test-layout.sh`.

SwiftPM uses Swift 5 language mode and Apple system frameworks with SQLite. SwiftPM has no external dependencies. Building the app and running Cloud Drive checks require Go 1.26 or newer. The build verifies the pinned rclone v1.76.1 source archive and compiles only the commands and providers used by Floppy, with PKCE enabled for dedicated Dropbox, OneDrive and hosted Box clients. End users do not need Go. The optional `Scripts/test.sh --web --app` cross-check needs a recent Node with Web Crypto, tested with Node 26. The app and standalone HTML reader work without Node. The app-model harness runs with the SwiftPM layout that emits Core.o. The optional --finder test mounts and ejects a temporary loopback WebDAV volume. The volume test creates and ejects a temporary APFS disk image. The large and timing checks create 10,000 and 100,000 generated files respectively. The packaging script uses Python 3's standard library for Unicode filenames and writes three ZIP files with a separate checksum manifest in `dist`.

The wrapper regression tests use a disposable executable and run offline. After packaging, `Scripts/verify-artifacts.sh` checks both complete checksum manifests, extracts all three archives, verifies the app signature, compares the packaged source with this checkout and restores the supplied sample with the packaged recovery utility. Run it before editing the checkout. The [public internet test](Cloud.md#verify-the-packaged-mac-app-over-the-internet) is a separate opt-in download of about 3.9 GB.

## Privacy, upgrades and removal

This local build is unsandboxed. It uses your account's file permissions. Select only trusted folders. If access fails, check Files and Folders in Privacy & Security. Avoid shared writable directories or modifying paths during transfers. Hidden files, packages, protected library areas and placeholders may be skipped. Local verification of a sync folder proves only local staging. Finder, Quick Look, macOS, network mounts, clients and sharing apps have their own caches and privacy behavior.

The activity database in `~/Library/Application Support/Floppy` contains ordinary paths, identifiers, hashes, job and agent metadata. File permissions protect it. The database is unencrypted. Version 1 upgrades create a private `before-v2-*.sqlite` snapshot before applying schema version 2. Keep it for recovery. Stop Floppy and any configured helpers before backing up or restoring the whole directory. Rolling back the journal cannot reverse file changes and may restore old grants.

Before uninstalling, disable launch at login, revoke clients, finish pending copies, verify exports and review edited snapshots under Offline. Removing the app leaves the support directory, storage folders, archives and kits in place. Never send private files, activity databases, tokens or recovery kits with bug reports. Settings offers a local diagnostics preview. No tracking or automatic updates are configured. The owner has yet to select a distribution license.

## Artwork and credits

The [bird drawing](../Scripts/Artwork.swift) supplies the icon for the Mac app and offline reader. [CanvasArtwork.swift](../Sources/Floppy/CanvasArtwork.swift) draws the planet, clouds, prism, and ribbons. The other [workspace illustrations](../Sources/Floppy/Scenery.swift) are locally bundled, AI-generated landscapes.

The tab controls adapt [Liquid Glass UI](https://liquidglass.onemorethink.dev/). Search highlighting and relative times adapt [SwiftPieces](https://swiftpieces.com/). See the [third-party notices](../Sources/Floppy/Resources/Notices.txt) included in the app.
