# Floppy feature review

**19 December 2026 · 0.8.2 builds 16–24 · Apple silicon**

See the [Cloud Drive setup and safety notes](CloudDrive.md) before mounting accounts. All results are from one Mac. Use this build for supervised testing with disposable files. Apps running under your Mac account can access the mounted drive. Eject old mounts before using the private connection in build 24. Keep independent backups.

## What works and where the limits are

| Workflow | Floppy behavior | Evidence and limits |
|---|---|---|
| View storage and find candidates | Overview suggests files and apps to review. Free Up Space shows on-disk usage, largest folders, and exact matches after approval. | Launch, application sizes, exclusions, duplicate accounting, sorting, filtering and grouping were exercised with isolated files. One folder is scanned at a time. Size estimates can differ from space recovered. |
| Move data off this Mac | Free Up Space offers direct Trash or upload into a unique Floppy Archive folder, followed by independent provider readback and SHA-256 verification before Trash. Existing verified disk copies and sync staging remain separate options. | Google Drive, HTTPS WebDAV and local Nextcloud uploads and mounted reads matched. Google Drive and Nextcloud also passed Trash and undo. Other offload providers, billing, unusual metadata and concurrent offload edits still need testing. Sync folder receipts cover local staging only. |
| Restore changes | Activity shows recorded moves and Trash actions. Recently Deleted includes app parts, offline snapshots, recorded originals, duplicates, agent-approved Trash and unlocked vault versions. ⌥⌘Z selects the latest eligible move or Trash batch. | Synthetic files passed Trash and Put Back, including restoring an offline pin. Changed items and occupied destinations are rejected. Emptying Trash or editing files outside Floppy can prevent undo. Verified backups and cloud copies stay in place. |
| Inspect and uninstall apps | Measure signed apps and matching preferences, containers, caches, saved state, cookies, support data and logs. Confirm individual items and put them back from Recently Deleted. The verified archive workflow remains available. | A disposable signed app, per-host preference, container and support data were moved through Trash and restored. A private copy of CotEditor and isolated preferences were also restored. Symlinks, shared groups and unselected matches stayed intact. Protected services, shared groups, other users and unrelated or inaccessible locations are outside automated removal. |
| Suggest names and folders | Organize → Suggest Names reads selected PDF, image and text files locally. Review and edit each suggested name and folder. Apple Intelligence can suggest a title from words in the excerpt when available. | PDF text, Vision OCR on a scanned PDF and an image, extension preservation, conflicts, unsafe paths, stale files and undo after relaunch passed. The system model reported that it was not ready. Model quality and accuracy on arbitrary documents remain unverified. |
| Review Finder selections | Select regular local files in one folder and use Services → Organize with Floppy for the same batch review. | Finder’s context menu opened the installed build 22. It moved the selected file and restored it byte for byte. Build 24 passed selection scope and folder rejection at the model layer. The menu depends on service registration and macOS settings. |
| Sort Downloads and review from the menu bar | Enable Automations → Watch Downloads. Stable new files get proposed names and folders while Floppy runs. Edit, skip or approve from the menu bar. Separate explicit rules support automatic moves. | The existing-file baseline, two observations, persistent skips, review without moving, editable suggestions and scheduled moves passed. The watcher always waits for approval. |
| Local AI clients | Agents provides direct MCP configuration and local or portable plugin exports. Restrict metadata to a folder, keep filenames private and approve changes from Agents. The menu bar links to pending requests. | Claude Code connected. Codex installed the local plugin with six tools. Direct Codex calls exercised a scan, proposed move and undo. Expiry, replay and revocation passed. ChatGPT Desktop, Cursor, actual chat prompts and host identity remain unverified. |
| Multiple providers in Finder | Google Drive, Dropbox, OneDrive, Box, Nextcloud, WebDAV and local folders share one writable Finder volume. Adding accounts remounts it. | Build 24 passed [six providers together](CloudDrive.md#build-24-on-one-apple-silicon-mac) on one Mac. Four accounts were hosted, Nextcloud and Apache WebDAV ran on loopback. Google verification and Dropbox production access remain open. |
| Stream media | Play Movie reads on demand. Edit Movie can mark start and end from the playhead, save a clip or open a mounted URL in another editor. | A generated 4K movie was trimmed over HTTPS WebDAV. A separate 40 GB 4K stream passed frame extraction and FFmpeg editing. See the measurements below. Editing suites and long internet sessions need testing. |
| Cache and offline use | Choose a 1–128 GiB target. Use Quick Look or Save As for a complete cached file even after eject. Offline snapshots and vault limits remain separate. | A 1 GiB cap evicted the oldest file and kept the newest. A temporary offline preview was removed after use. Partial files were excluded. Copies need space and may be stale. Open files and unsent saves can exceed the target. |
| Resume uploads and downloads | Finder saves use a persistent write-back cache. Mount at launch is optional. Direct resumable transfers and interrupted ordinary copies retain their existing recovery paths. | The test blocked normal eject during pending saves, ejected externally, restarted the helper and verified replayed bytes. A physical reboot still needs testing. A provider may restart an upload from the beginning. |
| Find cloud files in Spotlight | An optional filename index refreshes every three hours while mounted. Floppy keeps older names for unavailable accounts and schedules a retry in 15 minutes. | Core Spotlight returned the generated name. Resolution, cleanup and refreshing a healthy account alongside an unavailable one passed. Clicking in the system overlay and waiting through a full refresh interval remain untested. Hidden items, vaults and app bundles are excluded. |
| Privacy and distribution | Cloud Drive transfers file content directly. Box sign-in and token renewal use Floppy’s hosted service. Naming runs on the Mac. Activity records local paths and receipts. | The ad hoc signature is for local evaluation. Developer ID and notarization are outside the scope of this build. An independent privacy review is still needed. |

## Verification on this Mac

### Build 24

The universal package was exercised on macOS 27.2.1. Tests used generated files. The installed app in `/Applications` stayed on build 22. The release app, helper, agent and recovery tool include both Apple silicon and Intel code. Intel tests ran under Rosetta.

- **Cloud Drive.** The [combined volume](CloudDrive.md#build-24-on-one-apple-silicon-mac) passed 24 byte comparisons across six providers. The tests compared the first read, an in-place edit, a new file and an external change for each provider. A separate Google Drive offload checked an original against the provider before Trash, restored it and reopened the surviving archive. All generated sync and offload folders were removed.
- **Local access and recovery.** The packaged helper refused TCP and shared socket directories. The regression suite checked repair of older directory permissions, fresh sockets, cleanup after external eject and a crash, Spotlight, failures and retries, blocked eject with writes pending, automatic recovery after a killed helper and byte comparison after remount. The 1 GiB cache test again retained the newest file, evicted the oldest and left all sources intact.
- **Video.** On an 8 GiB APFS test volume, the 40 GB generated 4K stream yielded 361 sampled frames in 15 seconds. The first frame took 788 ms. Across 30 positions the median was 825 ms and p95 was 918 ms under the controlled connection. Frame checks and the FFmpeg edit brought the total to 446 HTTPS requests of up to 1 MiB each and 467,664,896 requested bytes. AVFoundation verified the uploaded cut. These figures describe this test clip and network simulation only.
- **Finder and organization.** On the installed build, right-clicking one generated text file in Finder exposed Organize with Floppy. Suggest Names offered a title from the first line and a Receipts folder. The move and ⌥⌘Z undo restored all 78 bytes without changing a sibling. The model was unavailable. The build 24 checks passed OCR, PDF extraction, review and undo for new Downloads, and removal and restore of an isolated signed CotEditor copy and its test preferences.
- **Desktop clients.** Claude Code connected to the packaged helper. Codex installed the exported plugin and discovered six tools. The separate scan, move proposal and undo check used an isolated journal and required approval for each change. These tests sent no model prompts.
- **Interface.** The suite passed 184 window layouts and 100 panel checks. On a busy Mac a sidebar capture caught a transition. The test now allows one additional render with identical pixel checks. It verified the settled selection in the smallest Agents window. Dropbox screenshots for review used sample capacity and account information.
- **Public download.** The executable extracted from the Mac ZIP resumed a 3,896,346,349-byte Google Cloud Storage download at byte 33,554,432 after a forced worker exit. HTTP 206, content length, quarantine, cleanup, MD5 and SHA-256 passed. The transfer and verification took 452.25 seconds with 0 retries. The Mac ZIP and extracted executable remained unchanged. The ZIP’s SHA-256 was `568f60e30bc802f93f0d46914c4eee9c5a7fcec030c34dac62de10f88cbfb3ca`.
- **Transfer recovery.** Local Apache WebDAV and MinIO each resumed a 2,147,483,703-byte upload after process exit at 32 MiB. Both recovered files matched SHA-256. The 4 GiB encrypted share round trip, live anonymous S3 and Google Cloud Storage pagination, interrupted APFS write and 10,000-file verified copy passed.
- **Distribution.** The clean-directory build, sample vault recovery, archive comparisons and signature checks ran on this Mac. The Intel binaries ran the Spotlight, helper, tool-discovery and recovery checks. Gatekeeper assessments were disabled on this machine before the test. A launch here cannot demonstrate the first-launch experience on another Mac.

### Build 23

Tests ran with disposable files, separate journals and temporary accounts on macOS 27.2.1. The installed app in `/Applications` and personal cloud accounts were left in place. The app and helpers were built for Apple silicon and Intel. Only Apple silicon ran these checks.

- **Nextcloud.** Chromium completed browser consent on an isolated [Nextcloud 33.0.12](https://download.nextcloud.com/server/releases/) installation. The test pasted a Files URL, received a distinct app password and mounted the drive. A separate DAV client confirmed a Unicode filename edit and a 2,097,325-byte save. A verified archive upload, moving the original to Trash, restoring it, remounting and disconnecting passed. The test pinned a temporary certificate for the local server. A test transport used curl for the login requests. System certificate trust was unchanged.
- **4K editing.** A loopback HTTPS WebDAV server generated a seekable 40,007,712,154-byte MP4 by repeating an encoded four-second sequence with a rebuilt index. The file had video throughout its 7,368 seconds. The cache and export folder were on an 8 GiB APFS image with 8,353,775,616 bytes initially free. Looking up the movie allocated no cached movie data. AVFoundation decoded 30 nonsequential 3840 × 2160 frames. The first took 150.3 ms, the median 27.7 ms and the 95th percentile 30.0 ms. The cache reported 12,845,056 bytes after those seeks. FFmpeg sought to 79%, trimmed a second and saved it into a second mounted folder backed by the test disk. AVFoundation decoded the saved clip. Immediate eject failed during development and passed after releasing playback resources and allowing a short retry. The combined test requested 39,845,888 bytes in 38 ranges of at most 1 MiB, reaching byte offset 39,997,407,232. These figures depend on the requests and cache state. There is no fixed 4 KB per-file guarantee.
- **Playback under a bandwidth limit.** A separate run added a 20 ms delay per range and limited the loopback server to at most 80 Mbit/s in aggregate. The test initially held up unrelated requests behind a paused socket. Releasing the rate limiter before socket writes fixed the test server. Using the normal player settings, the first 4K frame arrived in 536 ms. The test sampled 356 frames during the first 15 seconds of video, then sought to 29 points between keyframes and played at least half a second at each. The 95th percentile time to first frame across those positions was 968 ms. The cache reported 410,091,520 bytes after playback. A repeat with the final timing instrumentation recorded a first frame in 631.4 ms, 834.9 ms median and 964.7 ms at the 95th percentile for all 30 positions. The initial 15 seconds yielded 361 sampled frames. The cache reported 409,763,840 bytes after playback. The full repeat including frame extraction and FFmpeg requested 468,713,472 bytes in 447 ranges. This measures one generated clip under controlled conditions. Two hours of continuous playback and performance over the internet remain unverified.
- **Recovery.** With a 1 GiB cache target, reading five 230 MiB files used 1,205,862,400 bytes. Eviction reduced this to 964,689,920 bytes, retained the newest file and preserved all five sources. A separate APFS disk filled after 28 MiB of a 48 MiB copy. The source stayed intact. Recovery verified the partial copy before resuming and matched the final SHA-256. The mount replayed a pending save after the helper was killed. An isolated copy of the signed CotEditor bundle and test preferences went through Trash and back. The installed app was left alone.
- **Agents.** In isolated profiles Claude Code connected to the bundled helper and the Codex app server listed six tools. With direct configuration it scanned a temporary folder without disclosing names, proposed a move and requested undo. The test checked the file before and after each approval through Floppy’s approval code. A separate fresh Codex profile installed the exported local folder and discovered all six tools. Importing the portable ZIP as a local catalog had exposed zero tools. Use **Save Local Plugin** for Codex. No model request was made. Fifty expired proposals no longer block new requests.
- **Interface and naming.** The light and dark checks passed 182 window renders and 100 panels. The app tests covered stable arrivals, skipped files, editing names, conflicts and undo after relaunch. PDF text and Vision OCR worked. Apple Intelligence reported that the model was not ready. The user’s login items and Downloads were unchanged.
- **Transfers.** Local Apache WebDAV and MinIO both resumed a 2,147,483,703-byte transfer after process exit at 32 MiB and matched the source SHA-256. Each encrypted download resumed at the last complete 16 MiB checkpoint after exit at 21 MiB. The Drive simulator preserved two simultaneous creates and accepted a new save during a stalled listing. A clean build passed the 10,000-file copy and verification check.

### Remaining checks

- Use a second physical Mac and a clean profile. Test installation, login item approval, a restart with a pending upload, Finder Services, Spotlight result clicks and recovery without the original Mac. Repeat the six-provider test on independent devices with hosted Nextcloud and WebDAV. Include provider quota, revoked access, simultaneous edits and cleanup.
- Test approved third-party accounts, ChatGPT Desktop, Cursor, an available Apple Intelligence model and long editing sessions in Resolve, Premiere Pro and CapCut. Verify what each client shares. Confirm offline copies, recently changed files and the scope of undo.
- Confirm isolation from another local account, including during upgrades. Complete independent review and obtain Google verification and Dropbox production access. Test downloaded first launch on a Mac with normal security settings. The current ad hoc build does not provide Developer ID signing or notarization.

### Earlier results

Build 21 used disposable data. Earlier hosted results in the [Cloud Drive log](CloudDrive.md#verification) are historical.

- A synthetic 40,000,000,000-byte QuickTime file contained a short 4K video and sparse padding. Looking up its size allocated no file data in the drive cache. On loopback HTTPS WebDAV the player produced a 3840 × 2160 frame in 0.167 seconds and playback advanced past half a second. Playing the clip and separately seeking to the last three bytes produced two HTTP 206 replies totaling 1,052,672 bytes with a maximum of 1 MiB per reply. The drive cache reported 135,168 bytes of file data after the seek. The earlier frame extraction test took about 0.10 seconds without starting a player. These numbers measure a specific access pattern. They do not establish a fixed 4 KB footprint, instant playback over the internet or smooth editing of a full-length movie.
- The packaged Floppy bundle indexed a unique test name, queried it and removed it. A mounted fixture also resolved a Spotlight result. Two writable account folders, Finder-style saves, pending upload recovery after force-quit, external eject and offline preview passed. The Google Drive simulator preserved conflicting edits and accepted a save during a stalled listing.
- App checks covered document recognition, Downloads review, app removal with selected data, Trash recovery, grant expiry and approval checks. The package test extracted the desktop plugin, initialized its bundled helper and listed all six tools through its manifest. The interface checks covered 181 rendered layouts and 94 panels, including Downloads review, editable names and desktop plugin setup in both appearances. Use the [setup guide](Mac.md#optional-local-agent-interface) to configure local clients.

- Build 19 passed the clean source build, the verified copy of 10,000 files, APFS disk-full recovery, a 4 GiB encrypted share round trip and interrupted transfers over 2 GiB to temporary HTTPS WebDAV and S3-compatible servers. The layout run covered 159 rendered windows and 86 panel checks.
- Build 19 preserved simultaneous edits from two independent Google Drive mounts on one Mac. Both clients could read the two versions and an independent query verified the SHA-256 checksums and unique filenames. The [live test notes](CloudDrive.md#verification) describe the interruption and crash scenarios and remaining limits.
- The Google Drive fixture tests two clients creating the same filename, a changed file while offline and a change that arrived during an upload. The packaged helper and the temporary HTTPS WebDAV server also passed recovery from abrupt termination with a pending save.
- Build 17 passed the [live Google Drive check](CloudDrive.md#verification). A cached edit and an interrupted upload survived a 23-second outage. After automatic recovery, a fresh mount with an empty cache returned all six generated files with matching SHA-256 checksums.
- Build 12 listed 27 applications without a manual scan. Build 13 retained startup discovery and added the Cloud Drive page. The isolated launch check covers a nested sync folder, a replaced remembered folder and explicit scan priority.
- Rendered layouts included Cloud Drive in dark and light modes, full storage, retry and offline states, narrow file tables, duplicate review and app filters.
- Build 16 exercised mounted external edits and upload recovery with disposable local storage and HTTPS WebDAV. The Google Drive change feed, free space, file update and creation checks used a loopback API fixture. Hosted-account results for Box, OneDrive and Dropbox predate those changes.
- The file, transfer, recovery, automation, vault, agent and archive checks passed. The signed bundle, checksums, packaged source and recovery utility were checked against the release artifacts. These checks ran on one Mac.

## Reproduce the checks

Run from the repository root on a trusted development Mac. These commands use disposable fixtures. The public cloud check reads two small public datasets and paged listings. The live local check uses loopback HTTPS with MinIO and Apache.

```sh
Scripts/test.sh --app --finder --web
Scripts/test-layout.sh
Scripts/test-cloud-drive.sh
Scripts/test-google-drive.py
Scripts/live-local.py --drive
Scripts/volume-test.sh
Scripts/live-local.py
Scripts/live-local.py --multi-gib
Scripts/verify-clean.sh
.build/release/Checks --max-share
node --test BoxService/test.mjs
.build/debug/Checks --public-cloud
Scripts/test-release-wrapper.py
FLOPPY_UNIVERSAL=1 Scripts/build.sh
Scripts/test-cloud-drive.sh --packaged
Scripts/test-cloud-drive.sh --packaged --pressure
Scripts/live-local.py --drive --packaged
# Universal build on Apple silicon with Rosetta
Scripts/test-cloud-drive.sh --packaged --intel
Scripts/package.sh
Scripts/verify-artifacts.sh
```

For the additional field tests, use an installed, signed third-party app as a read-only fixture and install the Codex and Claude Code command-line tools. The streaming test uses FFmpeg with libx264 or the Python package `imageio-ffmpeg`. The Nextcloud check requires a freshly extracted distribution, PHP with SQLite and PHP-FPM, nginx, Python Playwright and Chromium. The test used Homebrew PHP and nginx. Activate the Python environment first. Playwright can use its own Chromium or a binary selected with `FLOPPY_CHROMIUM`. Run after the universal build.

```sh
FLOPPY_APP_FIXTURE=/Applications/CotEditor.app Scripts/test.sh --app --finder --web
Scripts/test-mcp-hosts.py
Scripts/live-studio.py --small-disk
Scripts/live-studio.py --small-disk --playback
Scripts/live-nextcloud.py /path/to/freshly-unpacked/nextcloud
```

Public S3 and Google Cloud Storage listings returned two distinct pages of 100 filenames each. Both ordinary and resumable downloads returned identical bytes. The separate Google Drive test used a private account with consent and disposable files. Personal application removal and personal file cleanup were excluded. See [release readiness](Status.md) for the broader test matrix.
