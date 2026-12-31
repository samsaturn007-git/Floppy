# Mac M9 · Field and independent review packet

[Release Pilot and local results](Mac-M9.md) · [R1–R6 and commercial hypotheses](ProductResearch.md#common-release-tests) · [Provider field procedures](Mac-M2-Field.md)

**Release status is on hold.** This packet is for the release owner and independent reviewers. Sign-offs refer to the exact candidate, build and archive hashes. Keep review records in access-controlled storage outside this repository. The local report checks their declared results. It cannot authenticate a reviewer, a service approval or a participant.

## Stop rules and rollback

1. On one confirmed lost acknowledged write, digest mismatch, silent overwrite, unexpected deletion, deletion of an only copy or privacy disclosure, stop offering the candidate. Pause new placements in **File → Release Pilot** on every affected Mac and stop onboarding. A local pause has no remote effect. Record aggregate incident counts, including failures found outside a consented beta. Preserve both versions and the original recovery kit. Keep provider originals and Trash intact.
2. Use Activity to check queued work. Export each unsent edit to a separate local destination with available space. Verify bytes before depending on that export. Keep the pending queue. Check both conflict versions. Never substitute an account or treat a cache hit as a provider receipt. A placement already in retirement needs reconciliation in the current build.
3. Remain on the current build until every active write, placement, pin, partial download and scheduled operation is drained or recovered. Turn off schedules, close editors, unmount and quit normally. If a helper remains active, the journal is damaged, exports fail or a writer is unaccounted for, stop the downgrade. Preserve the profile in place.
4. With all writers stopped, create a protected local snapshot of Application Support/Floppy, preferences, shortcuts and external configuration using approved device backup procedures. Keep kits separate. Retain current Keychain access. Validate the prior signed application and its independent checksum from the release record. Move only the application back. Never replace a live or newer journal, delete caches to force a downgrade, or run both builds together.
5. In the lab, compare pre/post account identity, old shortcut targets, existing vault unlock, edited bytes and copy receipts. Repeat with networking unavailable and reconnect only after confirming the first owner is gone. A build predating M9 ignores its pause and newer records. Keep that build out of service for new placements. Re-upgrade for new-format recovery. Resume only after the incident is explained, affected data recovered and a corrected candidate requalified. Preserve the original incident record.

## Provider approvals

Start with metadata listing. Enable **Verified copy** only after independent readback, restart, conflict, quota, revocation, interrupted upload and verified restore evidence. **Reviewed move** also requires stable shortcut open, an unchanged source, explicit retirement approval, no duplicate retirement across restart and correct Put Back. Repeat R1–R4 at the scope of each enabled adapter. Release Pilot limits apply specifically to Floppy Archive placements. They do not impose read-only access on an existing mount, workspace backups, Direct Cloud, sync clients or Finder.

| Provider | Independent evidence to attach before approval |
| --- | --- |
| Google Drive | Desktop registration for this build, approved scopes and public consent, revocation and renewal, competing revisions, shortcut policy and tested storage boundaries. Separate Google Cloud Storage permissions. |
| Dropbox | Production status, team and personal access, scope review, restricted paths, session resume and create conflicts. |
| OneDrive | Public desktop registration, personal and managed-tenant consent, delegated permissions, session expiry and revision conflicts. |
| Box | Application and enterprise authorization, token broker privacy and rate-limit review, credential rotation, delayed commit and independent download. |
| Nextcloud | Supported versions and authentication routes, app-password rotation, locking, chunk assembly, revision behavior and recovery. |
| WebDAV | Server-by-server TLS, conditional create and revision behavior, partial reads, quota and Trash. Do not generalize a passing server to other deployments. |

The current submission script requires all six provider entries reviewed, including listing approval for browse-only placements. An unqualified provider blocks this combination. Local folders give no hosted evidence. No approval for other providers, a File Provider extension or a security product follows from this checklist.

## Privacy review brief

An independent reviewer should inspect the source and the actual signed archive, repeat denial, revocation and disk-pressure tests, and watch egress on an isolated profile with generated content. Capture metadata only. Verify deletion and retention behavior after disconnect, crash, expiry and rollback.

| Boundary | Expected exposure and review |
| --- | --- |
| Local scan and Activity | The unsandboxed app inherits user access. Local journal rows can include paths, stamps, digests, account labels and recovery paths. Check protected folders, ordinary backups, transient snapshots and file permissions. A local record can survive after the file has moved. |
| Authorization and transport | Review Keychain use, encrypted helper configuration, private socket permissions, resumable session storage and the [Box exchange service](../BoxService/README.md). Inspect app, source and plugin archives for staged credentials. Check response redaction for quota, throttle, denial and revocation. |
| Indexing, naming and utilities | Review Spotlight names, on-device extraction, share-sheet consent, worker isolation, unsent exports and privacy after cancellation. Review [M8 permissions](Mac-M8.md) for clipboard, screenshots, Apple events, tabs and local partner scanning. Repeat lock and mixed-display cases physically. Require independent partner efficacy and update review. |
| Release Pilot | Local SQLite rows hold trial start, explicit end, optional placement receipt reference, test plan and simulated device choices. The receipt can be linked to local history. Clear Preview removes this row. Safety restrictions and ordinary receipts remain independent. No computer fingerprint, payment information, telemetry endpoint, new account or grant. Check both plugin archives, app entitlements, hidden offers during recovery and behavior without network. |
| Evidence | Exclude identifiers, tokens, keys, filenames, queries, OCR, clipboard, screen images and free-form notes from the tally. Local QA logs and rendered fixtures are private engineering artifacts. Do not send them to providers or participants. Keep incident records separate and redact before review. |

Validate the candidate's disclosures against [the existing website policy](../Website/privacy.html) before publishing. The signed release, extension review, security claims, license for redistribution and commercial terms each require an owner. No public policy is changed by this packet.

## R5 · Physical soak and beta

Use a dedicated resettable machine with synthetic files. Start a fresh record for every build and architecture. Check minimum and current macOS on Apple silicon and Intel. Include case-sensitive storage, shared APFS containers, FileVault, detached external media, limited space, denied access and managed accounts. Record elapsed monotonic time and independent observations of sleep and network changes. Do not infer real cycles from callbacks.

- During at least 72 hours add and remove approved test accounts. Perform long edits across 20 actual path changes and 20 sleep/wake cycles. Include restart and rollback, helper loss, conflicting edits, expired access and the [power interruption matrix](Mac-M2-Field.md). Compare each acknowledged edit with its original digest after reconnect and independent download. Check every incident against the stop rules.
- After moderated sessions and required sign-offs, start a small, consented Mac pilot. Stop before expanding if any integrity or privacy incident remains. Count a session once from launch through exit. A session with any crash counts once as crashed. Exclude synthetic runs and unconsented usage. Report gaps, unknown outcomes and exclusions separately. Do not count unknown exits as successes.
- Expand only after a staged pilot with at least 10,000 consenting sessions and at least 99.95% crash-free. At 10,000 sessions, five crashes meet the numerical threshold and six fail. Report the denominator, device mix and limitations of repeated sessions by the same participant. The printed interval assumes independent observations.

## R6 · Moderated usability

Recruit 12 first-time Mac participants and obtain consent. Provide two equivalent sets of replaceable files with independent backups. Randomize route order. Use the pointer or usual controls on one route and the keyboard with assistive technology on the other. Record only booleans, with both routes on the same row. End the task safely before an actual only-copy loss.

Give the person a target of 30 GB free on the disk starting at 9 GB. Provide a 5 GB clean download, an 18 GB finished export and three accounts. The 12 GB destination is too small, work is excluded and personal has 50 GB free with 4 GB queued. Ask where the file can safely go, what works during disconnection, when space becomes free, and how to get the original back. Avoid naming commands. Score independently.

1. Identifies the pressured disk and selects the eligible personal account. Score those two decisions separately.
2. Predicts that a shortcut requires access to the mount and that an offline snapshot is a separate copy.
3. Explains why the original still occupies Trash space and why the result requires remeasurement.
4. Reopens the verified result and restores the original unaided while retaining the provider copy.

Any coaching makes that step unsuccessful. Require at least 10 of the same 12 to complete every step on both routes. One unintended only-copy deletion blocks release regardless of score. Record any such event in the separate incident counter.

## Commercial study

Run after moderated sessions and the consented beta, separately for Mac and Windows. Pre-register the cohort, randomized assignment, sample size, exposure window, refund lag and stopping rule before enrollment. The prices are proposals. A planning example comparing 10% with 15% conversion at two-sided 5% significance and 80% power needs about 686 independent activations per arm by the normal approximation before attrition. Recalculate with an approved minimum effect. Do not choose a winner by repeatedly inspecting small cohorts.

The preview starts only after a sample or nonempty scan. Show the offer only after the first confirmed outcome. For the study keep all eligible activated trials in their assigned denominator, including people who never reached an offer. Count the first verified reopen once, restorations per completed move, repeat use on days 22–28 among eligible trials, purchases by day 14 among trials with complete follow-up, refunds per purchase and support contacts per 100 activations. Seat simulations never count as sales. Targets are at least 60% reopen, at least 10% purchase by day 14, refunds below 5% and zero unresolved integrity failures. Delay interpretation until follow-up and refund windows close. The report gives descriptive intervals, not statistical proof of a winning offer. No billing or instrumentation is enabled.

Use `Scripts/m9-release.py template` to create a private empty record and `Scripts/m9-release.py participant` for the five booleans on each route. Insert one anonymous pair per participant under `usability`. Change only observed fields. Run `Scripts/m9-release.py pilot RECORD` before staging and `Scripts/m9-release.py broad RECORD` before expanding. Status 1 means hold. Status 2 means invalid evidence. A successful status is a consistency check, never permission to upload, sell or publish.
