# Mac M0–M9 audit

**31 December 2026 · 1.4.0 build 36 · development only · distribution on hold**

This follow-up covers the [Mac delivery milestones](PRD-Mac.md#delivery-milestones) and the [shared acceptance criteria](ProductResearch.md#shared-acceptance-criteria). The test Mac ran macOS 27.3.1 on an Apple M4 with 16 GB of memory. Runs used nice 19 and limited Swift and Go build concurrency. Elapsed times include competing work on a shared machine. The installation, live profile and public download were left in place.

Checks ran in groups as changes landed. The final app and the four shipped executables passed both arm64 and x86_64 signature, hardened runtime, entitlement and macOS 26.2 deployment-target checks. The app is ad hoc signed and omits the Google desktop client. The package, field runner and Finder test bundles use byte-identical storage helpers. The toolchain still warns about deprecated Finder Favorites APIs and the x86_64 target.

## What changed

| Milestone | Change or check | Evidence in the private QA directory |
| --- | --- | --- |
| M0 · Quick Actions | Expired, missing and future quota readings, denied listings and unresolved saves block recommendations. A renewed credential keeps the account’s holds. The app checks the queue and quota again after review. | `layout.log`, `google-drive.log`, `oauth-rotation.log` |
| M1 · Local cleanup | A directly selected file or directory now respects the local scan rules. File exclusions also apply during enumeration. Similar images, videos and audio remain separate from exact duplicates. | `checks.log`, `r1.log`, `similarity.log`, `final-sample.log` |
| M2 · Storage | A paused job can reconcile a completed upload. It cannot restart an expired upload while paused. A hold during Finder reopen or before retirement keeps the source. | `pilot.log`, `archive-protocol.log`, `archive-race.log`, `upload-bridge.log` |
| M3 · Room planning | Suggestions use private disk allocation and honor pins, projects, exclusions, ignored files and provider limits. The 9 GB to 14 GB case checks 18 GB pending, 32 GB maximum and 36 GB of traffic. Changed quota, queue or policy invalidates review. | `layout.log`, `pilot.log` |
| M4 · Finder and workspaces | Verified restore preserves executable permissions under a restrictive creation mask. Restore checks the complete backup receipt and size arithmetic. The helper now registers for eject before serving requests. A stalled read-only probe has a timeout and leaves the prior route intact. | `workspaces.log`, `finder-probe.log`, `routes.log`, `intel-routes.log`, `helper-browse.log`, `helper-saves.log`, `helper-reload.log` |
| M5 · Search and agents | The agent discards previously listed IDs and keeper metadata after a scope change. Proposal creation rechecks current permission and exclusions. The website, local guide service and packaged agents share 31 guides. | `plugins.log`, `file-tools.log`, `guide-sync.log`, `guide-service.log`, `demo.log`, `archives.log` |
| M6 · Media and documents | Invoice descriptions use the space between the label and the next column. The worker runs with network access denied and the disk-full fixture uses a separate 48 MiB image. | `media.log`, `access-export.log` |
| M7 · System tools | Tested changed approvals, active builds, clean and dirty projects, offline models, shared containers, unsent data, failed updates and unavailable sensors. The schedule guide now explains the build 36 restriction on permanent deletion. | `m7.log`, `final-system.log`, `guide-sync.log` |
| M8 · Privacy | Denied clipboard access clears retained items and queued text. Private markers, credential links, encoded callback fields and common token formats are screened. Plain text filtering is heuristic. | `privacy.log`, `tabs.log`, `final-utilities.log` |
| M9 · Release | Expiry and eligibility are rechecked for preview and seat assignment. A stale session cannot lift a pause. Quit replies are single-use. The universal build keeps the second architecture separate even with a custom SwiftPM build path. | `gates.log`, `pilot.log`, `rollback.log`, `notary-fixture.log`, `signatures.log`, `review.log` |

## Local measurements

### R1 · Scanning and browsing

A release scan of 100,000 generated files returned the first nonempty batch in 143 ms at p95 over 20 trials. One full enumeration took 71.839 seconds. The other 19 scans stopped after the first result. The test includes an unreadable directory, an exclusion and a symbolic link. File creation is outside the timer.

A local Drive API fixture listed 10,000 siblings. Warm p95 was 6.2 ms, cold progress appeared in 91 ms and cancellation took 129 ms. Preload made no content requests. The Go tests exercise concurrent metadata requests.

### R2 · Media

Both modes played a generated 20,002,769,072-byte H.264 timeline at 8 Mbps over loopback HTTPS paced at 100 Mbps and 40 ms RTT. Each completed 100 exact seeks. A server returning the entire file instead of ranges triggered the offline choice and budget check. The byte counts below measure response payload, excluding protocol overhead.

| Mode | First frame | Payload at first frame | Seek p95 | Total payload | Cache on disk |
| --- | ---: | ---: | ---: | ---: | ---: |
| Cached | 752 ms | 3,932,160 B | 226 ms | 119,603,200 B | 69,992,448 B |
| Streaming | 841 ms | 3,145,728 B | 365 ms | 159,383,552 B | 0 B |

QuickTime reported five forward and reverse seeks on a generated movie on a read-only mount. Preview opened the invoice PDF. QuickTime opened the exported MP4. FFmpeg trimmed a mounted movie and AVFoundation verified the saved clip.

### R3 and R4 · Recovery and failure handling

The simulated placement adapter passed 100 process exits at each of seven checkpoints, including a lost final reply. Generated local-folder and loopback WebDAV profiles each passed a separate eight-state process interruption round. The 429 and 503 fixtures honored the retry deadline across restart. The server recorded exactly one successful upload in each case. Local WebDAV and S3-compatible servers also tested encrypted resumption, readback and restoration. Callback and token tests used synthetic responses for Google Drive, OneDrive, Dropbox and Box.

In the final 20 separate Finder recovery drills, p95 remount time was 6.161 seconds. The queued write was verified and drained in 8.374 seconds at p95. Both timers start when the generated local destination becomes available again. See `recovery-20.log` and `recovery-timing.log`.

The first workspace run exposed permission loss during extraction and a cleanup failure. The affected temporary image was ejected. Three cleanup scripts now read the whole mount list before removing temporary directories. A deliberate failure after attaching the image confirmed cleanup on the error path. A repeated cross-volume check preserved the executable mode, Git history and signed test app and rejected a mismatched receipt and damaged archive.

The first Rosetta switch stalled after ejection. Only the detached read-only test process was stopped. That run is excluded. Subsequent native and translated checks exercise a deliberately stalled child followed by normal switch and rollback.

### R5 and R6 · Local coverage

An open file received writes across 20 simulated network changes and wakes over 180 seconds. Separate recovery drills kill a fixture helper with a pending write, export the dirty copy, fail the first reconnect, verify automatic replay byte for byte and check that a deliberate eject persists. The build 35 → 36 → 35 drill restored a file and verified vault recovery using the original kit.

The final light and dark run checked 208 layouts and 220 panels. Settled bitmap drawing took 31.5 ms at the median and 98.0 ms at p95, excluding layout, animation and encoding. The sample exercised keyboard selection, review, move, restore and reset. Separate accessibility checks covered shelf actions, PDF approval, system controls, desktop utilities and the trial preview.

The archive check compared the unpacked source with the checkout, verified all 31 articles through both agent formats and restored a sample byte for byte. The mounted disk image matched the app. Private test logs and previews stay outside the three ZIPs and the disk image.

### Historical evidence

The prior M4 package signature, checksums and helper-bound logs were checked again. The logs cover 100 rounds at eight checkpoints on each of a local folder, loopback WebDAV and loopback Nextcloud. These 2,400 observations belong to that earlier build. They are excluded from the fresh counts and do not certify any hosted provider.

## Repeat locally

Run `Scripts/test-m9.sh --audit` from a full checkout with the [M9 prerequisites](Mac-M9.md#repeat-local-checks). Each run keeps a new private directory under `dist`. The extended tests use generated content, loopback services and temporary disk images. With a local Chrome for Testing executable, playwright-core and the CLI clients installed, set `FLOPPY_TEST_CHROME`, `FLOPPY_M8_BROWSER=1` and `FLOPPY_M9_HOSTS=1` to include the optional browser and host checks. The interactive native reopen test is separate. It requires existing Accessibility access and unused Preview and QuickTime applications.

The local suite has an expected negative result. Both release reviews must return `HOLD` for the blank evidence template. A successful rehearsal means the review caught the missing evidence. The package uses the same bundle identity as the installed app. Avoid a normal launch against a personal profile.

## Release decision

Keep public distribution on hold. The [M2 field procedure](Mac-M2-Field.md#outstanding-release-evidence) and [M9 review packet](Mac-M9-Review.md) specify the outstanding evidence.

- Hosted sign-ins, provider approval and real interruption, power, offline, conflict and recovery tests are still required for each enabled provider. No provider was upgraded based on simulated results.
- Physical Intel and minimum-OS machines, installed Services and Finder behavior, sleep, reboot, actual network changes, printer and editor checks, and the 72-hour R5 soak require field work. Rosetta and simulated wake events cannot establish those results.
- Live Mail, Music, browser permission, secure input and lock-screen checks require controlled profiles. Independent privacy, extension and security partner review, distribution rights, Developer ID signing, Apple notarization and a clean first launch remain open.
- R6 needs at least 10 of 12 first-time participants to complete both routes with no unintended only-copy deletion. Broad release also requires a staged pilot and at least 99.95% crash-free sessions over 10,000 consenting sessions. The seat and price previews provide no billing, conversion or retention evidence.
