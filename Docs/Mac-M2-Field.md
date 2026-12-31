# Mac M2 field record

**Status on 30 December 2026 — open.** [M2 in the Mac PRD](PRD-Mac.md) requires [R3 and R4](ProductResearch.md#common-release-tests) on each enabled provider. The Mac used for these checks was an Apple M4 with 16 GB on macOS 27.3.1. No power interruption, sleep, account revocation or system network change was performed on the working Mac.

The **WebDAV and Nextcloud process matrices are complete** for the M2 helper beginning `c154ae4d`. Each has 100 observations per state. The [M3 development package](Mac-M3.md) in `dist/Mac-Development` has a different helper. It received separate regression runs. The full M2 counts belong only to the recorded binary. The installed app and its running mount were left untouched.

## What passed

### Google Drive

The owner authorized read-only checks and generated uploads in one new folder on the existing connection. The separate browse volume finished 39 concurrent listings and ejected with no pending writes. Eight nested first opens measured 112.10 ms p95 and 40 repeats measured 0.11 ms p95. This small sample describes the tested account only.

The field runner copied the encrypted configuration into a private test profile. It located the unique generated folder under the account root and passed the folder ID to each subsequent helper. A direct read and a mounted read of the generated marker had to match before any test batch could start. The first attempt to discover the folder ID returned a synthetic root without an ID. The corrected lookup reused the original folder and marker.

| Packaged helper | Checks | Result |
| --- | --- | --- |
| Before the Finder fix, SHA-256 beginning `3f89706b` | One process interruption each at queued, uploading, lost reply, checking, verified, retiring, complete and pending Finder save | Seven verified copies and one explicit review of the uncertain move. All sources remained intact. |
| Same helper | Resumable upload | The persisted offset was 10,485,760 of 22,020,132 bytes. A fresh process completed the upload, then the direct and mounted file digests matched. No wire trace was captured. |
| Rebuilt helper, SHA-256 beginning `c154ae4d` | Pending Finder save and competing create | Offline exports matched. A busy eject was refused. A second process uploaded a different version while the mount was stopped. Both versions survived under distinct names and matched through Finder and direct reads. |
| Rebuilt helper | Fresh online audit with the mounted volume stopped | 11 generated batches, 12 visible data files totaling 23,462,320 bytes, one expected conflict and one marker. No duplicate visible paths. All contents matched independently reconstructed data. |

The runner removed its local profiles. The generated Google folder remains in the account. No other remote folder was used for write tests. The competing writer ran on the same Mac. The lost-reply case stops between successful helper return and journaling the receipt. A real network interruption and a separate device are still needed.

The first partial recovery took 64.093 seconds. The two checks with the rebuilt helper took 48.641 and 40.183 seconds. These wall times include setup, remount, provider reads and full Finder verification. They do not isolate the time from stable connectivity to resuming eligible work. The R4 target of 30 seconds p95 excluding server backoff remains unmeasured.

### Finder recovery and WebDAV

A repeat of the local HTTPS WebDAV test found a timing-dependent read failure after a pending save was recovered. The offline export, direct provider digest and server contents were correct. The mounted read returned all 131,108 requested bytes with a different digest. A restored virtual file could still lack a backing object when the first open raced the directory refresh. The helper now registers the virtual file before starting recovery and updates that same file with the committed object. It avoids reinserting a renamed or removed entry.

The regression test opens that node directly without refreshing its parent directory. Immediate and delayed writeback each passed 100 repetitions under the Go race detector. The rebuilt debug and release packages contain the same helper, SHA-256 `c154ae4da9927e15c7bc31182e77e7afe960713477832b549af5b1b3e5e28c49`.

The stress fixture uses a real disposable Apache server over loopback TLS. Each case creates one unique batch. The verifier checks the original, reopens the journal, reads the server and Finder file, checks the visible names and requires no new Trash operation. The Python controller also compares new server bytes directly, then rechecks all prior files at the end of each round. Only completed rounds count.

**800 confirmed WebDAV process checks.** Seven disposable profiles contributed 12, 11, 12, 12, 10, 22 and 21 complete rounds. Each process observation ID was unique and matched the result and elapsed time in its journal. The 700 verified recoveries and 100 required review outcomes retained their original files. The measurements below run from the start of the recovery checks through readback, before final eject. They include remount and verification time and exclude unsuccessful or incomplete rounds. They are local process measurements only.

| Interruption | Confirmed | Median seconds | p95 seconds |
| --- | ---: | ---: | ---: |
| Pending Finder save | 100 | 3.688 | 4.298 |
| Queued | 100 | 1.040 | 2.275 |
| Uploading | 100 | 1.091 | 2.098 |
| Reply lost before journaling | 100 | 1.083 | 2.655 |
| Checking | 100 | 0.916 | 2.046 |
| Verified | 100 | 0.902 | 2.176 |
| Move pending review | 100 | 0.479 | 1.085 |
| Complete | 100 | 0.483 | 1.212 |

The first parallel run ended with four interrupted runners and a transport failure during verification in a fifth profile. The server still held the correct file on that failure. Floppy persisted an unavailable-account pause and the job was waiting with a retry count of one. In a separate controlled rerun, Apache returned 503 and a 12-second Retry-After, then the disposable server was stopped and restarted. The first deadline survived relaunch and blocked an early file request. The second failure generated a bounded transport delay. After both delays, the automatic recovery path verified the original file with exactly one PUT across the test. The first version of the request counter split the space in “Floppy Archive” and could not verify the PUT count. The corrected parser checks both the initial successful PUT and the final request log.

The packaged WebDAV authentication test also passed. Revoked access paused a pending save. Cancelled sign-in, an invalid credential, a different valid account and a helper restart preserved the original identity and draft. The replacement grant restored the save and interrupted archive transfer. An independent server read confirmed the result.

The shared transaction suite repeated 100 process exits at all seven transaction boundaries. The archive protocol tests passed with the race detector. The helper's save-pause suite repeated 100 times. The packaged tests covered conflict recovery, archive verification, quota changes and resumed downloads.

### Nextcloud

A fresh local Nextcloud 33.0.12 server used TLS, PHP 8.5.14 and a generated test user. The second chunk received a deliberate 503. Browser consent issued a replacement app password. The account ID, saved 10 MiB offset and retry deadline survived renewal. Server logs showed the first chunk once, the second rejected and retried, and the third once. The recovered transfer kept its source. A separate DAV client checked the edited text and uploaded binary.

**800 confirmed Nextcloud process checks.** The earlier complete round and three new profiles of 32, 32 and 35 rounds used the same packaged M2 helper. The 99 additional rounds ran at nice level 17 on this Mac with isolated server trees, generated users and Nextcloud app passwords. Each profile passed its final direct server audit. All earlier test files remained intact. Each accepted interruption had a unique ID, the expected result and a matching journal duration. Exactly 700 verified copies and 100 explicit Trash reviews retained their sources.

| Interruption | Confirmed | Median seconds | p95 seconds |
| --- | ---: | ---: | ---: |
| Pending Finder save | 100 | 3.668 | 4.395 |
| Queued | 100 | 1.122 | 1.778 |
| Uploading | 100 | 1.110 | 1.754 |
| Reply lost before journaling | 100 | 1.097 | 1.762 |
| Checking | 100 | 0.925 | 1.446 |
| Verified | 100 | 0.911 | 1.664 |
| Move pending review | 100 | 0.512 | 0.818 |
| Complete | 100 | 0.504 | 0.797 |

These timings use the same recovery window as WebDAV. The audit reads each injected ID, state, result, duration, round boundary, profile and helper digest. It rejects duplicate profiles, including a deliberate repeated-input test. Nextcloud also requires the final journal count and two final server checks. The package contains filtered event logs in `QA/M2-Nextcloud`. The logs contain synthetic observation IDs and measurements only.

Three other Nextcloud attempts received **zero credit**. One could not reopen a server-verified file through Finder. In another, a Finder save failed before the interruption was armed with Cocoa error 513. A 4 KiB AppleDouble sidecar remained dirty. The runner refused to discard that cache. The generated fixture and original sources were retained privately for diagnosis, and its expired local test credential was removed. A separate test stopped at a Keychain prompt after a credential rotation across differently signed runners. None of their partial results or earlier completed rounds enter the table. No cause is assigned to the two intermittent Finder failures. The completed profiles used the same runner throughout each profile and the server-issued app password for DAV calls. A subsequent same-runner credential change passed.

### Additional local recovery checks

Twenty helper crashes were followed by an unavailable source, an automatic retry and a restored source. Timing started at restored availability. Remount took 6.153 seconds median and 6.556 seconds p95. The queued file was verified and the queue drained in 9.089 seconds median and 9.492 seconds p95. All twenty runs also verified a collision-safe offline export and that an explicit eject remained in effect after the wake handler ran. This is a local folder fixture. The wake handler was invoked in the harness. No physical sleep or network change was performed.

Both HTTP 429 and 503 preserved their server deadlines across process restarts and blocked early retries. Closing the loopback endpoint produced a bounded wait. On recovery, the independent request log contained a single PUT in each case. The updated helper repeated both tests. An isolated 160 MiB APFS disk image also reached a real out-of-space failure during both an active copy and an offline export. The 48 MiB copy rechecked 28 MiB of saved data. The 24 MiB export preserved its dirty queue and succeeded after space returned. Neither failure published a partial destination. The image was ejected and removed.

The M3 helper ran a separate eight-state smoke round on each local server. In additional profiles, an interrupted Finder create and a competing writer retained two distinct versions on each server. The original pending save was exportable offline and normal busy eject was refused. Nextcloud also passed a renewed sign-in and a process interruption with a durable 20,971,520-byte checkpoint in a 22,020,132-byte transfer. The final object matched the generated input. These cases use separate journals and are excluded from the M2 matrices.

### Other providers and limits

The browser launch and cancellation tests passed for Google Drive, OneDrive, Dropbox and Box. The Box service health check responded. These checks establish neither a live grant nor successful file transport for OneDrive, Dropbox or Box. The [earlier M2 record](Mac-Implementation.md#m2-evidence-and-remaining-gates) lists the separate protocol, authentication and fault simulations.

## Repeating the checks

Build the field runner from the package being qualified. It verifies the bundle signature, copies the shipping helper unchanged, checks the copy byte for byte and pins its digest in the profile. Keep the runner and test profile intact through the recovery.

```sh
export FLOPPY_DIST="$PWD/dist/Mac-Development"
Scripts/test-m2-field.sh build
python3 Scripts/test-m2-field-guards.py
Scripts/cloud-helper.sh --test-browse
Scripts/cloud-helper.sh --test-reload
python3 Scripts/live-local.py --field --rounds 1
python3 Scripts/live-local.py --field --retry-field
python3 Scripts/live-local.py --field --retry-field --throttle
python3 Scripts/live-local.py --field --extra-field
FLOPPY_DIST="$PWD/dist/Mac-Development" Scripts/test-layout.sh --drive-recovery 20
Scripts/volume-test.sh --cloud
python3 Scripts/live-local.py --drive --packaged --repair
python3 Scripts/live-nextcloud.py /path/to/fresh/nextcloud --rounds 1
python3 Scripts/live-nextcloud.py /path/to/fresh/nextcloud --extra-field
python3 Scripts/audit-m2-rounds.py loopbackNextcloud "$FLOPPY_DIST"/QA/M2-Nextcloud/*.log
```

The Apache fixture needs macOS Apache, OpenSSL and the built runner. The optional Nextcloud fixture also needs a clean server tree, compatible PHP and PHP-FPM, nginx, Playwright and Chromium. Use `--rounds 100` for a fresh eight-case process matrix on each isolated server. Save each run to a separate log and audit complete rounds for one helper digest at a time. Run `--extra-field` separately so its additional profiles stay out of the eight-state audit. A test server started inside the process cannot serve as an independent server during a physical power test.

### Dedicated accounts and interruption procedure

Use a separate lab Mac and disposable sign-ins for the hosted matrix. Run `Scripts/test-m2-field.sh new google` or substitute `onedrive`, `dropbox`, `box`, `webdav` or `nextcloud`. Use the provider window or interactive DAV prompt. The Google sign-in build requires a desktop client registration through the package or `FLOPPY_GOOGLE_DESKTOP_CLIENT` at runner build time. Store credentials on the test machine. Never put tokens, passwords, client secrets, session URLs or account configuration into reports.

1. Save the printed profile UUID. Each profile has its own journal, mount, cache and configuration under the user's Application Support directory. The runner locks each profile and refuses to reuse an unfinished case.
2. Use `Scripts/test-m2-field.sh process PROFILE STATE` and expect exit 73. The runner terminates its own test mount helper and exits. Use `Scripts/test-m2-field.sh verify PROFILE` from a fresh process. A different exit code or a failed verification needs investigation.
3. Exercise `finderSave`, `queued`, `uploading`, `lostReply`, `checking`, `verified`, `retiring` and `complete`. Add `partial` for chunked transfers and `competingCreate` for a peer create. A pending Finder save must still be exportable before remount. A successful retirement interruption requires explicit review with the original intact.
4. For a controlled authentication test, revoke only a disposable grant. Check for a sign-in hold, preserved originals and pending work. Use `Scripts/test-m2-field.sh renew PROFILE` and verify the original account identity and resume behavior. The existing personal Google profile cannot renew a grant or arm a power test.
5. Save `Scripts/test-m2-field.sh report PROFILE` before `Scripts/test-m2-field.sh finish PROFILE`. Finish removes the completed local test profile and leaves hosted files in place. Preserve failed evidence for diagnosis.

### Physical evidence still required

Use a dedicated resettable Mac with no personal data or unrelated work, a separate server and a second device or operator recording the event. Run `Scripts/test-m2-field.sh observe PROFILE STATE` on the test machine. The runner prints a unique observation ID after the journal is saved. It contains no shutdown code. A lab operator controls the interruption. For a pending save the helper can drain within seconds, so a missed window cannot count. The separate `partial` case uses a controlled process interruption only.

After the machine starts again, unlock the same test account and run `verify` and `report`. The verifier rejects an unchanged boot session, expired or unarmed observation, duplicate result, changed helper, missing save, mismatched original or incorrect digest. A changed boot session alone cannot distinguish an ordinary restart from power loss. Match the observation ID to time-stamped external evidence of the actual event before counting any power-loss result.

In a negative test on this Mac, a local observer reached its armed state. A concurrent run was blocked. After the observer exited, verification rejected the unchanged boot session and ordinary cleanup refused the unfinished case. The synthetic fixture was discarded separately. Physical tests counted so far — zero.

## Outstanding release evidence

- Disposable Google Drive, OneDrive, Dropbox and Box accounts with approved access for repeated writes, quota tests and revocation. Use a second device for independent edits. Provide a controlled way to exercise throttling and temporary failures without stressing shared services.
- A dedicated Mac, independent power observation and reachable test WebDAV and Nextcloud servers for interrupted saves, sleep, wake, reboot and network changes.
- Per-provider interruption counts, idle and busy eject behavior, offline start, disk pressure, conflict handling, automatic recovery latency and zero integrity failures. Retain explicit failure and retry observations alongside successful samples.
