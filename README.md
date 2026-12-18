<img src="Sources/Floppy/Resources/FloppyBird.png" width="108" alt="Floppy bird carrying a disk">

# Floppy for Mac · 0.7.1

A local SwiftUI app for finding large files, making verified copies and restoring them. Floppy runs without a paid dependency, account, hosted backend, paid signing identity or AI service. You provide the storage. Existing provider limits and charges still apply.

**Experimental release for Apple silicon.** Keep independent backups. Use test data first. Vault imports always keep the original. Read [release status and compatibility](Docs/Status.md) before using the app with important files.

## Using the dashboard

Overview shows available space on your Mac and a bar for the used portion. Drag files into the window to review a copy, or choose **Connect a drive** to add a destination. **Restore files** searches file receipts and connected drives. For a vault, open the drive and unlock it to export files. Unfinished tasks appear in **Activity**.

## New in 0.7.1

- **Direct Cloud → Receive → Resumable** offers up to three automatic retries after a dropped transfer. This setting starts off. Each retry rechecks the file version and requested byte range. **Pause** cancels a pending retry.
- The app includes an [optional public download diagnostic](Docs/Cloud.md#reproduce-the-checks). Run it only on a connection with no data charges. It transfers about 3.9 GB from a fixed public Google Cloud URL and discards the test data.
- The temporary APFS disk test now fills the image during a copy and checks recovery. It also checks long names, case and Unicode collisions, timestamps, permissions and an extended attribute.

## Cloud downloads

- **Direct Cloud → Receive → Resumable** supports ordinary files and encrypted packages. After a pause or restart use the same file URL, provider, region, download mode and private destination folder. [Read the download guide](Docs/Cloud.md#pause-and-resume-a-download) before using it.
- Use **Next Page** to browse additional S3 or Google Cloud Storage files. Each page requires a separate request.
- [Transfer test results](Docs/TransferTests.txt) cover real public reads and disposable local HTTPS services. The [release status](Docs/Status.md) lists outstanding checks.

## Resumable uploads

- **Direct Cloud → Send → New resumable** prepares an encrypted package and a private resume file. Save the key separately. Choose **Resume** after a pause or restart. See [provider requirements and cleanup](Docs/Cloud.md#pause-and-resume-an-upload).
- Run `Scripts/live-local.py --multi-gib` to test process interruption and restore with disposable HTTPS servers on this Mac. Allow at least 16 GiB free.

## Sharing and Finder

- Google Cloud Storage supports browser sign-in using your own Desktop OAuth JSON. Receive requests read-only access. Send requests read/write access. See [sign-in and cost controls](Docs/Cloud.md).
- The Mac app supports single-file transfers through 4 GiB. Leave space for an encrypted staging file and a readable copy during recovery. Single uploads start over after an interruption.
- Choose **Connect Drive → Direct Cloud** to browse a folder, upload an encrypted copy, restore a package or download an ordinary file. See [provider setup, public samples and live test results](Docs/Cloud.md).
- Use **Shared → Encrypted Sharing** for one file up to 4 GiB. Save a local package or use your own WebDAV, S3-compatible or Google Cloud Storage folder with remote readback. Send the key separately. Recipients can use the Mac app or the offline browser reader for files up to 128 MiB.
- Choose **Finder…** beside an unlocked vault file for a temporary read-only mount. Local users and applications may read or cache it. Stop closes the preview. Cached copies can remain.
- Read the [setup, limits and second-Mac drill](Docs/Preview.md) before testing. The optional live checks use anonymous public cloud reads and isolated local HTTPS servers for writes.

## First restore

1. Open the locally built Floppy.app on the build Mac and choose **Run Test** in Overview. Floppy generates a file in temporary storage, copies it, reads the copy back and compares the restored bytes.
2. Choose **Scan sample files** or use **Free Up Space → Choose Folder** with [Samples/Inbox](Samples/Inbox). Scanning lists metadata. Use **Largest Folders** to see direct allocation with hard links counted once. Search names, dates, paths and kinds with ⌘F. Add `>100` or `<10` for size limits in decimal MB. Select a row and press Space for Quick Look.
3. **Find Duplicates** reads contents, which can trigger provider downloads. Select two members of a match group and choose **Review Pair**. Review the keeper and cancel for a dry run.
4. Select files and choose **Review Copy**. Connect an ordinary folder, mounted disk or existing sync folder. For cloud folders always choose sync mode. **Connect a server** hands an existing SMB or HTTPS WebDAV address to macOS for mounting and sign-in. Use a server you trust. Never put credentials in the URL.
5. Choose **Copy & Verify**. Expand a receipt in **Activity** for its SHA-256 digest. Choose **Restore To** and select an empty folder. Existing names are numbered. Check the restored file in its usual app.

## Day-to-day use

- **Making room.** For an ordinary verified copy on another volume, run **Test Recovery** on that destination. Eligible plain files can then offer **Trash Original** after confirmation and a fresh check. Finder controls emptying Trash. Space can remain occupied by Trash, snapshots and clones. Sync deletions can propagate. Floppy cannot detect every sync folder. Always keep originals if unsure.
- **Migration.** Open Free Up Space before selecting a folder and choose **Plan a Migration** for Desktop, Documents or Downloads. Choose individual files. Activity can create a Finder alias to a verified ordinary copy, check the shortcut and make a new one if needed. The drive must remain available. Floppy leaves your system folders in place.
- **Interrupted work.** Use **Activity → Resume** to compare saved bytes with the source and continue an ordinary copy. After publication Floppy reopens the final file and checks its identity and digest. **Forget** can send a matching partial file to Trash. If a source, staging file or target changed, preserve both versions and review again. Use **Reconcile** for an interrupted organization move. Check Finder and Trash before repeating a cleanup. Vault imports require a new review.
- **Organize.** Inspect individual files for optional local text extraction and name suggestions. Preview moves by kind, year or folder. In Automations choose a folder, enter a rule such as `Move PDF invoices to Accounts`, select **Use Rule**, inspect its fields and test it. Existing and new loose files must be stable across two observations. Approved jobs run about once per minute while Floppy is open and idle. Review is the default. Automatic moves require a separate opt-in. Pause or remove jobs in Automations. Undo individual moves in Activity.
- **Offline.** Keep a single file or pin a folder with **Automations → Pin Folder**. Supported files and future children get local snapshots. Changed source versions use distinct names. Edited or missing local copies require review. Pause a folder pin before removing downloads. **Remove Download** checks both versions and affects only the snapshot. Edits do not sync back.
- **Applications.** Quit the app first. Archive Copy verifies a signed bundle. Restore into a separate folder for testing. Bundle removal is limited to eligible personal apps under `~/Applications` after a trial restore and policy check. Support data stays in place. Use the vendor uninstaller for complex apps.
- **Layout backups.** Unlock a vault, then select a supported application. Enable daily backups of the listed numeric and Boolean preferences. Keep the target app closed. Missed checks retry while Floppy runs with that vault unlocked. Older snapshots move to Recently Deleted under a seven-day and four-week retention policy. Preview changes before applying. Floppy saves a rollback record in the vault first.
- **Sharing and recovery.** The readable-copy option in Shared hands files to your chosen system sharing app. Anyone with a downloaded copy can retain it. The offline reader and standalone recovery command work from local storage. Follow the [recovery guide](Docs/Recovery.md).
- **Desktop.** Use Settings for menu bar and Dock visibility, launch at login, optional top-edge drag tray, transfer limits, expensive network pauses and local diagnostics. Dragging files starts a review. Closing the window leaves Floppy running. Quit ends the process.

## Optional local agent interface

Access starts disabled. In **Agents → New Client** choose a trusted client, one ordinary folder and optionally a copy destination. Names are opt-in. Store the displayed configuration privately in that client's local MCP configuration. It refers to the bundled `floppy-agent` executable and a bearer token in `FLOPPY_GRANT`. Anyone who obtains it can use its grant. Revoke the grant if the token is exposed or the client is removed. Move the app before configuring the client to keep the path stable.

Test with `tools/list`. The helper uses JSON-RPC on standard input and output. Run `scan` for up to 500 IDs and sizes, then `list_candidates`. Submit a candidate ID with `propose_organization` or `propose_offload`. Offload proposals make copies and retain originals. Use a completed organization proposal ID with `request_undo`. Review exact paths in Agents within 15 minutes. An approval is single-use. Revocation blocks further tool calls. Metadata may be forwarded by your client. Floppy has no remote MCP listener. The grant limits this interface only. A local program may have its own operating system access.

## Build and verify

Use an Apple silicon Mac with matching Command Line Tools or Xcode selected. The tested toolchain was Swift 6.4.2 with the macOS 27.2 SDK and a 26.2 deployment target. Open Package.swift in Xcode to edit or debug. Use the scripts from the source root for the bundled app, icon, reader and helpers. Output defaults to `dist`. Set `FLOPPY_DIST` to an absolute directory to build and package a separate copy. Use that directory in the checksum and open commands below. Quit the previous build before replacing it. Keep macOS security checks enabled.

```sh
Scripts/build.sh
Scripts/test.sh --app --finder
Scripts/test-layout.sh
Scripts/test-release-wrapper.py
Scripts/verify-clean.sh
Scripts/volume-test.sh
"$(swift build -c release --show-bin-path)/Checks" --cli --large --benchmark --app
Scripts/package.sh
Scripts/verify-artifacts.sh
open dist/Floppy.app
```

The layout test switches between sidebar pages in light and dark mode, resizes a single window, and checks the rendered selection and detail pane. It also checks sheet sizing and visible actions with temporary files, a test vault, and expanded forms. To save the screenshots for visual inspection, run `FLOPPY_LAYOUT_OUTPUT="$PWD/.build/layout-output" Scripts/test-layout.sh`.

SwiftPM uses Swift 5 language mode and Apple system frameworks with SQLite. No third-party packages are fetched. The optional `Scripts/test.sh --web --app` cross-check needs a recent Node with Web Crypto, tested with Node 26. The app and standalone HTML reader work without Node. The app-model harness runs with the SwiftPM layout that emits Core.o. The optional --finder test mounts and ejects a temporary loopback WebDAV volume. The volume test creates and ejects a temporary APFS disk image. The large and timing checks create 10,000 and 100,000 generated files respectively. The packaging script uses Python 3's standard library for Unicode filenames and writes three ZIP files with a separate checksum manifest in `dist`.

The wrapper regression tests use a disposable executable and run offline. After packaging, `Scripts/verify-artifacts.sh` checks both complete checksum manifests, extracts all three archives, verifies the app signature, compares the packaged source with this checkout and restores the supplied sample with the packaged recovery utility. Run it before editing the checkout. The [public internet test](Docs/Cloud.md#verify-the-packaged-mac-app-over-the-internet) is a separate opt-in download of about 3.9 GB.

## Privacy, upgrades and removal

This local build is unsandboxed. It uses your account's file permissions. Select only trusted folders. If access fails, check Files and Folders in Privacy & Security. Avoid shared writable directories or modifying paths during transfers. Hidden files, packages, protected library areas and placeholders may be skipped. Local verification of a sync folder proves only local staging. Finder, Quick Look, macOS, network mounts, clients and sharing apps have their own caches and privacy behavior.

The activity database in `~/Library/Application Support/Floppy` contains ordinary paths, identifiers, hashes, job and agent metadata. File permissions protect it. The database is unencrypted. Version 1 upgrades create a private `before-v2-*.sqlite` snapshot before applying schema version 2. Keep it for recovery. Stop Floppy and any configured helpers before backing up or restoring the whole directory. Rolling back the journal cannot reverse file changes and may restore old grants.

Before uninstalling, disable launch at login, revoke clients, finish pending copies, verify exports and review edited snapshots under Offline. Removing the app leaves the support directory, storage folders, archives and kits in place. Never send private files, activity databases, tokens or recovery kits with bug reports. Settings offers a local diagnostics preview. No tracking, public release channel or automatic updates are configured. The owner has yet to select a distribution license.
