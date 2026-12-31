# Floppy for Mac implementation and test record

See the [M0–M9 audit](Mac-M0-M9-Audit.md) for the follow-up build 36 fixes, local evidence and remaining release gates. The milestone sections below preserve the earlier results.

The [Mac PRD](PRD-Mac.md) and [shared acceptance tests](ProductResearch.md#shared-acceptance-criteria) define the exit conditions. Local results here apply to the debug build on an Apple M4, 16 GB, macOS 27.3, Swift 6.4.4. The build uses the Command Line Tools and ad hoc signing.

The original Apple silicon development bundle is in `dist/Mac-Development`. The latest [M9 development package](Mac-M9.md) is in `dist/Mac-M9-Development`. Its `Previews` directory contains unmodified captures of the rendered SwiftUI fixtures. The bundle is ad hoc signed and uses the existing app identity and profile paths when opened normally. Use a disposable macOS profile for manual tests. The test harnesses use isolated state. No installed app was replaced.

## M0 · Quick Actions and baseline

The starting build rendered 190 layouts and 140 panels in 154 seconds including compilation and deliberate waits. Its sidebar exposed Overview, Space Map, Free Up Space, Organize, Sharing, Cloud Drive, Activity, Recently Deleted, Applications, Automations and Agents. The View menu also reaches those destinations. The one-file wheel opens from the file table, selection footer and eligible older-file suggestion. Copy review and Trash review remain separate.

The original Offload menu could start a move without the wheel's reserve check. Both now require the selected mounted account, a live space report, no outstanding writes, and room for the whole selection plus the larger of 1 GB and 10% rounded up. A disconnected account leads to Manage Cloud Drive. The app checks again after the modal prompt and before starting the upload. A capacity reading can still change during transfer. It does not prove the provider will accept a file.

| Procedure | Observation |
| --- | --- |
| `Scripts/test-scan-baseline.sh` | 20 scans of 2,000 generated files with a denied directory, a link and an exclusion. First nonempty batch p95 was 234 ms. Full scan p95 was 4,336 ms under concurrent build and test load. |
| `Scripts/build.sh debug` and `Scripts/test.sh --app` with the same isolated `FLOPPY_DIST` | 53 passing checks including 100 randomized copy cancellations, process interruption, verified copies, changed keepers, Trash recovery, resume, archive damage and vault recovery. |
| `Scripts/cloud-helper.sh --test-browse` | VFS and NFS suites passed. |

The scan fixture measures enumeration, excluding file creation. Use `--r1` for 20 first batches and one complete release scan of 100,000 entries, or `--large` for 20 complete debug scans. The layout harness measures the settled bitmap draw, excluding layout, transitions and image encoding. Neither measurement establishes interactive release performance. Set `FLOPPY_LAYOUT_OUTPUT` to an empty directory to retain the rendered windows and sheets.

The debug package has no Google desktop client. Loopback tests use synthetic credentials and disposable content. Live provider, Intel, minimum OS, VoiceOver user testing, signing and release gates require separate evidence.

The updated M0 build passed 190 windows and 146 panels in both appearances, including the absent, offline and pending-save panels. Settled bitmap drawing took 55.6 ms at the median and 165.3 ms at p95. The fixtures rejected negative, inconsistent, stale and insufficient quotas, overflowed batches, a disconnected account during approval and cancelled approval. JPEG tests covered size, dimensions, collision, changed input and managed locations.

`python3 Scripts/test-google-drive.py` retained both concurrent creates and both offline edits, recovered failed quota reporting and confirmed metadata-only preload. The isolated `--drive-recovery` run recovered a queued write after killing the fixture helper and failing a reconnect. Its intentional eject survived simulated wake.

## M1 · Local cleanup

Open **Overview** to choose a scope or try the sample. After scanning, the banner summarizes the largest review category, coverage and the union of candidates. **Free Up Space** leads to the map, changes, exact duplicate review, similar media and recovery. Pin the map from its toolbar. Switch between proportional rectangles and bubbles from the ranking header. **Files** contains Organize and Sharing. **Activity** contains History, Recently Deleted and Restore Files. Tools expands to Applications, Automations and Agents. The original View commands and shortcuts remain available.

- **Comparison scope** uses the folder device and inode, scan mode and exclusion set. Up to 16 sets of latest category totals live in the local journal. Changing the exclusion list clears those totals. Scans report differences in observed allocations. A difference does not establish deletion or the number of physical blocks released.
- **Exact duplicates** use the full scan to choose a keeper. Review Together can protect a folder for that review. Files in it stay outside the proposal even if they also match another category. The original Scan Options exclusions remain persistent.
- **Similar Media** is a separate, opt-in, read-only pass. It compares oriented 8 × 8 color samples, three sampled video frames, or five samples of audio autocorrelation. Results are candidates. Short edits and unsampled audio channels can differ. Files with unsupported formats or inaccessible data are skipped. Only one closest earlier candidate per file is returned. Up to 128 earlier samples per aspect or duration bin are retained for comparison. The comparison never feeds automatic cleanup or the exact-duplicate list.
- **Recovery** keeps the latest batch summary and the per-file Trash records. An occupied path for an ordinary file offers a numbered name before restoring. The final filesystem operation refuses replacement if the path becomes occupied during confirmation. App data, pins and cloud shortcuts keep their original recovery contracts.
- **Live status** is in the free-space history sheet. It samples CPU, wired RAM, available space, interface counters and battery charge while the pane is active. Unsupported values are unavailable. Process inspection opens Activity Monitor. Rates are indicative, particularly with virtual interfaces. The samples are transient.

### Repeat the local checks

Use an isolated directory for the debug package. The scripts build with SwiftPM. The media test uses ffmpeg only to create test patterns and tones.

```sh
mkdir -p .build/mac-qa
export FLOPPY_DIST="$PWD/.build/mac-qa/review"
Scripts/build.sh debug
Scripts/test.sh --app
Scripts/test-similarity.sh
FLOPPY_LAYOUT_OUTPUT="$PWD/.build/mac-qa/render" Scripts/test-layout.sh --with-accessibility
```

The optional accessibility test launches a temporary sample window and targets that child process only. It needs an accessibility-enabled test host. It checks the disabled keeper, keyboard Return, accessible labels, Review, Back, movement to sample Trash, Put Back and Reset. A VoiceOver listening session with a person is still needed to judge announcement order and comprehension. Use plain `Scripts/test-layout.sh` to run just the layout fixtures.

### M1 results

The M1 build passed 55 packaged and model checks. The generated image, video and audio suites passed near-match, unrelated, malformed, excluded, exact-match, changed-input and cancellation cases. The UI run rendered 192 windows and 150 panels. The median settled draw took 45.1 ms and p95 took 139.7 ms. The accessibility harness completed the sample flow. The live status panel also passed the subsequent model checks in both appearances.

## M2 · Cloud recovery and provider qualification

**Review** starts from Quick Actions or the Cloud menu in a file selection. The default is Copy & Verify. An explicit move is unavailable for a selection with known exact duplicates. The move option replaces each verified original with a shortcut and sends the file to the Mac Trash. The shortcut needs the original account and mounted drive. Emptying Trash is a separate operation.

**Activity** shows each destination, the original file and the last acknowledged byte count when available. **Resume Upload** checks the original and the server before sending more bytes. An expired session or a single-request upload can require a fresh transfer after confirmation. **Check Copy** verifies an existing object without sending the original again. **Restore Copy** saves a verified version to an empty or numbered path. **Stop Tracking** forgets the local session and job. It leaves pending Finder edits and any server copy alone. Check both locations before starting over.

**Cloud Drive** shows unsent Finder edits independently from archive jobs. Save a separate local copy of a complete pending edit before troubleshooting a connection. Eject and account removal wait for the queue. The offline section keeps partially downloaded files separate from openable snapshots. Resume requires the same account and version, a matching local prefix, sufficient budget and free space. Discard removes just the partial download. For a provider without a reported SHA-256, verification can read the entire file a second time.

**Sign In Again** is available in Cloud Drive and on the affected transfer in Activity. Close open documents first. A normal unmount can temporarily take all accounts out of Finder. Floppy checks that pending saves are complete and no upload is active. A new credential is tested separately before the account list switches to it. Cancellation, failed authorization and a different identity leave the existing account, pending files and saved transfer state intact. A successful renewal preserves the account ID and Finder folder. A deliberately ejected drive stays ejected.

**Conflicting edits** shows the two Finder paths when a writeback created a verified sibling and recorded it. Select Show Original and Show Copy to compare them. Dismiss removes the notice only. It cannot delete either version. The original account ID must match before Finder can open either path.

### How uploads resume

The helper binds each private checkpoint to the account, operation, provider, destination, file size and SHA-256. The Keychain-backed configuration secret protects the session with AES-GCM. The display counter is authenticated with the checkpoint. The helper verifies the source digest before resuming and asks the provider what it already has. A corrupt checkpoint, invalid range or changed source stops the transfer. A known object takes the independent verification route, even when another full upload would no longer fit. A successful recovery keeps the original on the Mac.

| Provider | Behavior in this build |
| --- | --- |
| Google Drive | Reserve an object ID before starting. Query the acknowledged range on reconnect and reuse the ID if the user restarts an expired session. [Drive uploads](https://developers.google.com/workspace/drive/api/guides/manage-uploads), [pre-generated IDs](https://developers.google.com/workspace/drive/api/guides/create-file) |
| OneDrive | Request a create-only session for the default drive. Query the next expected range and send data to the preauthorized URL without the Graph bearer token. Stop on ambiguous ranges. [Microsoft Graph upload sessions](https://learn.microsoft.com/en-us/graph/api/driveitem-createuploadsession?view=graph-rest-1.0) |
| Dropbox | Probe the cursor with an empty append and reconcile the returned offset. Commit with strict conflict checks and no automatic renaming. [Dropbox upload sessions](https://www.dropbox.com/developers/documentation/http/documentation#files-upload_session-append_v2) |
| Box | At 20 MiB and above, list and validate existing parts, upload only missing parts and submit the digest at commit. Smaller files use a single multipart create. [Box chunked uploads](https://developer.box.com/guides/uploads/chunked) |
| Nextcloud | Above 10 MiB, inspect the upload collection and reuse correctly sized numbered chunks. Complete with a move that forbids replacement. Smaller files use a conditional PUT. [Nextcloud chunking](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/WebDAV/chunking.html) |
| Generic WebDAV | Check the destination first and use a conditional PUT with `If-None-Match: *`. This adapter does not assume support for chunking. A confirmed missing file needs an explicit full retry. |

OAuth renewal compares the Drive permission ID and root, OneDrive drive ID, Dropbox account ID or Box user ID. Nextcloud and WebDAV use the normalized HTTPS root and exact username. The stored proof is a digest. For a legacy connection without one, Floppy needs the original credentials to identify the account first. If those credentials are already unusable, the app refuses to associate a new identity with the existing queue. Complete pending files remain exportable.

### Durable operations

| Operation | Proof and recovery |
| --- | --- |
| Reviewed archive | Each batch is saved in one SQLite transaction. The row includes account ID, provider, batch and source identities, parent and root, exclusion policy digest, selected action and destination. The account lock spans the provider operation. Space and eligibility are checked again after hashing. |
| Uncertain create | The uploading checkpoint precedes the helper. Recovery never assumes that a timeout means nothing was written. A healthy, unmetered mount can recheck each interrupted checkpoint once. Transient failures have a separate retry budget. An explicit stop or a hard failure waits for review. Background recovery may continue an authenticated session. Only manual review can start over. The original destination stays fixed. |
| Readback | A separate helper streams the remote object outside the mounted cache. Its digest must match the source. Store any available object ID and modification timestamp, compare before and after, and check head and tail through the actual mounted route. Only the move explicitly approved in the original review may retire a source. |
| Trash and recovery | A verified row precedes retirement. The Trash destination and shortcut identity are recorded before an atomic swap. On interruption, reconcile against that specific receipt. Put Back preserves the provider object. Restore Copy can read online bytes independently of Trash, check the original digest and version, and publish to a vacant name. |
| Offline copies | Synchronize the downloaded prefix before committing an offset and digest. Uncommitted tails are truncated on resume. Verify the entire staged file before publishing with exclusive rename. Partial data is never offered as an offline copy. |
| Unsent edits | The cache reports dirty entries separately from complete files. A manual recovery export checks the original stamp, copies to a private temporary path, compares the two digests, rechecks the queue entry and publishes without replacement. No automatic cleanup of unsent edits. |

The Finder helper synchronizes the pending data and metadata before a successful dirty close. It writes the replacement record outside the scanned tree and uses a rename to publish it. A failed close leaves the save dirty. A non-Google write compares the current fingerprint against the baseline from open. A mismatch preserves a separate sibling with a stable content-specific name. Readback runs independently of the mounted cache. A retry can recognize an existing copy. A second process on the same Mac shares a file lock. The Google path also uses provider revisions. The generic check does not guarantee atomic compare-and-swap for two simultaneous writers on different devices.

### M2 evidence and remaining gates

The placement stress harness passed 100 independent child process exits at each of queued, uploading, checking, verified, retiring, complete and lost reply. It also covers the post-swap reconciliation, stale workers, altered exclusion policies, cancellation after verification, changed source, wrong account, competing version, 429, 503, quota, revoked access, offline and invalid Finder routes. These are process and backend simulations. They cannot substitute for the R3 hardware power-cycle drills.

The disposable mounted alias reproduced independent upload readback, Finder access, writer exclusion, a competing create and a quota change. Tests covered a numbered restore, cancellation, denied destinations, interrupted download, uncommitted trailing bytes, a damaged prefix, an over-budget retry and a changed remote revision. The alias uses a temporary helper configuration and no hosted account. A disposable HTTPS WebDAV run passed 36 checks including writeback retry, pending export, private socket, remount, independent readback and a shortcut that survives a rename and Put Back.

The two-writer fixture exercises both an interrupted create followed by a competing create and an edit while the pending copy waits for upload. Four runs recovered both versions after remount. A connection with the same label and a different ID could not access the conflict actions. Acknowledging the notice left both files unchanged. The test checks for the specific complete dirty file because macOS can also queue filesystem sidecars.

**Retry behavior.** The archive helper passes only the numeric status and retry deadline through a private per-command directory. The first four temporary retries use exponential backoff with jitter and honor the later of that delay and the server’s Retry-After time. Checks wait for a connected, unmetered drive with no pending saves. An absent or expired session cannot initiate another upload in the background. An authentication, permission, quota or version failure requires attention. A transfer and its account pause commit together. The pause survives Stop Tracking.

Finder saves have their own per-account pause file. A failed refresh or a 401 waits for a verified credential change. A 403 or 507 waits for **Retry Saves**. A 429 or 503 with a valid server deadline waits for that time. A new sign-in releases only the matching authentication pause. Other accounts can keep working. The save cache remains the source of pending file data.

| Additional M2 evidence | Observation |
| --- | --- |
| HTTP helper | Seven loopback replies covered 429, 503 with an HTTP date, 503 with a malformed delay, 401, 403, 507 and 412. The helper returned only the two expected fields. A packaged HTTPS 503 with a 90-second delay left the original and a persisted pause. |
| Nextcloud 33.0.12 | A disposable local server exercised browser grant, pending poll, app password, editing, archive verification, Trash, Put Back, remount and disconnect. An independent authenticated DAV client compared both the edited text and binary. |
| Finder replacement | Atomic saves initially created false conflict copies. The helper now uses the cached destination version and preserves the provider spelling when an editor supplies decomposed Unicode. The Nextcloud test reproduced the difference for “Décembre 2026.txt”. Ambiguous names and pending replacements fail safely. |
| Google Drive API simulator | The helper preserved simultaneous creates, offline edits and a same-time, same-size revision. One run opened a 10,000-entry listing in 86 ms and repeated it in 1.1 ms. A create during a stalled refresh took 123 ms. Earlier loaded runs missed timing limits, including a 1.64 s create and a 1.12 s warm listing. The passing reruns kept the thresholds. These observations are not release percentiles. |
| Local integration | Helper-kill recovery, offline export, deliberate eject across simulated wake, quota and directory listing, NFS paging, game streaming, keyboard and accessibility API sample checks passed. The WebDAV suite read a sparse 40 GB movie through bounded requests and decoded a 4K frame. |

**Provider and authentication checks**

- The protocol suite passed 100 runs and a separate run with the Go race detector. Each run interrupted an upload for all six adapters and additionally expired a session on Drive and OneDrive. The 800 interruption scenarios are separate from the 700 shared process exits above. Additional checks covered incorrect ranges, missing checkpoints, changed data, refused overwrites, lost final replies and small uploads.

- The four browser-provider adapters ran through the pinned helper with local API replies. Each transfer of 21 MiB and a short final part stopped on the second request and resumed from a new process. Each used one session and one commit. The server compared every byte, including the final short part.
- The OAuth fixture sent twelve synthetic grants through the browser callback. All four clients refreshed a one-second token, encountered an invalid refresh grant, surfaced the sign-in requirement, rejected a different valid account and accepted the original account. The helper used for this test redirects requests only in a disposable build.
- WebDAV tests revoked access with an unsent Finder edit and an archive request pending. The same save survived cancellation, an unrelated valid account, a rejected password and a helper restart. Reopening with the renewed credential restored the file to its original path. An independent server read confirmed the contents.
- The local Nextcloud server rejected the second chunk with 503. A second browser grant replaced the credential before resumption. The account ID, retry deadline and session survived the change. The server log showed one accepted first chunk, a rejected and retried second chunk and one final chunk. The Swift test checked the offset, verified the completed bytes and kept the original. One run hit the 155-second harness timeout under concurrent builds. A clean rerun passed with the same timeout.
- The Finder pause tests ran 100 times for each of 401, 403, 507, 429 and 503. They covered another account remaining usable, restart, deadlines, valid sign-in, user retry and a successful automatic refresh.

**R3 and R4 remain open.** The [M2 field record](Mac-M2-Field.md) covers the live Google Drive checks, the Finder recovery fix, the isolated server runs and the outstanding lab work. Simulations, process exits, physical interruptions and hosted account failures are tracked separately. Both local server matrices passed 100 rounds each on the M2 helper. No hosted service is certified. The [M3 implementation and local demonstration](Mac-M3.md) ran in parallel with the remaining field qualification.

### Packaged regression run before field testing

- The rebuilt package passed 55 command, app and model checks, all three generated media suites and the packaged Spotlight check. The language model was unavailable. The PDF and Vision OCR fixture used document text. Image and scanned PDF classification failed on two earlier runs. The standalone Vision check and the final suite both passed with the original assertions. Treat this as an intermittent regression risk.
- The layout run passed 202 rendered windows and 164 panel checks in light and dark appearances, including the paused and resumed transfers at 450 points and the sign-in sheets. Settled bitmap draw took 35.75 ms at the median and 130.40 ms at p95. This measurement excludes layout and animations. Runs on a loaded host vary.
- The transfer stress executable passed all 700 process interruptions again. A separate check confirmed readback after a lost acknowledgment with no additional quota. The mounted account fixture passed both conflict and archive checks. The packaged HTTPS server test passed with the new retry deadline check. The Nextcloud run passed again with separate DAV readback. No live Google Drive, Dropbox, OneDrive or Box account was exercised.
- The saved app matched the tested build byte for byte. Strict recursive signature verification, the five file checksums and a Spotlight query from the saved bundle passed. This is a local development signature. There was no distribution signing, notarization or installation.

### Repeating recovery tests

Run with the same isolated package directory as the local checks. The HTTPS fixture uses disposable Apache WebDAV, MinIO, a temporary certificate and a temporary Keychain item. No real provider login is needed.

```sh
Scripts/test-placement.sh --stress
GO111MODULE=off go test -count=100 -timeout 12m ./Scripts/Archive
GO111MODULE=off go test -race ./Scripts/Archive
Scripts/cloud-helper.sh --test-saves
python3 Scripts/test-upload-bridge.py
python3 Scripts/test-oauth-rotation.py
python3 Scripts/live-local.py --drive --packaged --repair
python3 Scripts/test-provider-retry.py "$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone"
Scripts/cloud-helper.sh --test-browse
Scripts/cloud-helper.sh --test-game
Scripts/test-cloud-drive.sh --packaged --archive
Scripts/test-cloud-drive.sh --packaged --conflicts
python3 Scripts/live-local.py --drive --packaged
python3 Scripts/test-google-drive.py
FLOPPY_LAYOUT_OUTPUT="$PWD/.build/mac-qa/render" Scripts/test-layout.sh --all
```

For the Nextcloud fixture, use `python3 Scripts/live-nextcloud.py /path/to/fresh/nextcloud` with compatible PHP and PHP-FPM, nginx, Playwright and a test browser. The local run used a fresh 33.0.12 tree and temporary PHP 8.5.14 binaries. The fixture rejects a configured installation. Run browser tests one at a time because the local callback uses the same port. The Google and OAuth simulators use separate test-only helpers. Their endpoint overrides are absent from the packaged app.

## M3 · Storage planning and cloud cleanup

The [M3 test record](Mac-M3.md) covers Journey A, destination policy, cache release, cloud removal and restoration. The Apple silicon package in `dist/Mac-Development` passed strict signature and checksum verification. Run the planner from **Overview → Make room** or **Free Up Space**. Online changes require the separate **Cloud space** review.

The implementation and local demonstration proceeded at the owner’s request while M2 field qualification remains open. The PRD dependency still applies to release readiness. M5 through M9 have separate qualification criteria. M9 also requires distribution signing, provider approvals, a 72-hour soak, a beta and user testing.


## M4 · Finder integration

The [M4 test record](Mac-M4.md) covers the native read-only prototype, the selected private volume, cached and streamed reads, account labels, revocation, verified snapshots, protected disk space and migration. The separate Apple silicon package is in `dist/Mac-M4-Development`. Live provider certification and physical release tests remain open.

## M5 · File search and Quick Actions

The [M5 test record](Mac-M5.md) covers local OCR, editable filters, source groups, Finder Services, the configurable wheel, shelf moves, restart and undo, plus reviewed agent and CLI jobs. See `dist/Mac-M5-Development` for the separate development package. The earlier field gates remain separate.

## M6 · Media and documents

The [M6 guide and checks](Mac-M6.md) cover U2, U3, U4 and U6. Open **Quick Actions** with an image, a PDF or media files, or clear the selection for QR and invoice examples. The separate Apple silicon package is in `dist/Mac-M6-Development`. The local worker runs with networking denied. Hosted accounts and a dedicated Mac are unnecessary for the local demonstration. M8, M9 and earlier release gates remain separate.

## M7 · System tools

The [M7 guide and local test record](Mac-M7.md) covers C3–C6. Choose **Free Up Space → System Tools** or **Explain**. **Applications** includes reset, repair and update review. This build changes scheduled cleanup authority. Earlier plans need a fresh review, and automatic moves are limited to verified Go archives. The M2 hosted-provider and dedicated-machine gates remain separate from local development.


## M8 · Desktop utilities and privacy

The [M8 guide and local checks](Mac-M8.md) cover U7 and the remaining C3 and C5 integrations. Use **File → Desktop Utilities**, the menu bar or the Quick Actions launcher. History is off at launch. The Chrome companion exports from the app. Apple Mail, Music and a local security engine each require an explicit action. Live permission and hardware checks, independent security review and M9 distribution remain open.


## M9 · Release engineering and product

[Release Pilot and local results](Mac-M9.md) cover the build 36 trial, test seats, per-provider placement limits, incident pause, rollback drill, signing and packaging. The [review packet](Mac-M9-Review.md) covers independence, provider qualification, the physical R5 soak, consented beta, R6 and the commercial experiment. The development build has no paywall, tracking or live billing. Public distribution is on hold.
