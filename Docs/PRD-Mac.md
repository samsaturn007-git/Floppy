# Floppy for Mac · Product requirements

**Decision draft · 29 December 2026**

Baseline [1.4.0, build 35](Mac.md) · macOS 26.2+ · SwiftUI, AppKit, SQLite and the Floppy storage helper

[Competitive evidence and shared requirements](ProductResearch.md) · [Windows counterpart](PRD-Windows.md) · [Existing drive behavior](CloudDrive.md)

[Try the build](#try-the-development-build) · [Interface](#interaction-design) · [Mac architecture](#mac-engineering-decisions) · [Milestones](#delivery-milestones) · [Validation](#qa-rollout-and-decision-record)

## Product decision

Make **Free Up Space** the place a Mac owner decides what stays local. When a finished project is the biggest thing on disk, show the eligible files, the account that can hold them, how long verification may take and how to get them back. Let the person open the result in Finder before retiring their original. Give smaller everyday jobs a direct route from Finder, the menu bar and the selected file.

The first paid experience should demonstrate a full round trip with a real file. A free scan can explain a large directory. A verified, recoverable move with a working Finder entry and an offline option earns the upgrade.

**Release rule.** The app must remain useful without cloud access. A dropped connection may delay work. It must never turn a partial download into a complete file, silently replace an edit or make the user guess whether the original is safe. No promise of extra physical capacity, universal offline playback or zero crashes.

### Who comes first

| Person and trigger | Successful session | Main risk |
|---|---|---|
| Creator with a nearly full startup disk | Keep a Final Cut library and proxies on SSD, move finished exports to a personal account, scrub one in Finder and restore one offline | Broken references, surprise downloads or upload interruption |
| Developer with rising System Data | Explain Docker, simulator, package-store, editor and model growth. Rebuild only proven generated output. Archive completed exports | Mistaking source, uncommitted work, a database or a shared dependency for cache |
| Everyday owner with a Downloads pile | Find a receipt by text, merge and sign pages, compress a copy for a form, then find it again | Exposing private content or damaging the original |

## Starting point and changes in this branch

| Surface | Evidence from this checkout | Work still needed |
|---|---|---|
| Overview and cleanup | [Overview](../Sources/Floppy/Overview.swift) hides suggestions behind the third segment. [Cleanup](../Sources/Floppy/Cleanup.swift) already combines six categories, scope choices, gallery, duplicate checks, exclusions, sample practice and recovery. | Make a target and a ranked action visible before the charts. Preserve the existing category and exact-file paths. |
| System and apps | [Maintenance](../Sources/Floppy/Maintenance.swift), [project cleanup](../Sources/Floppy/ProjectCleanup.swift), [application review](../Sources/Floppy/ApplicationTools.swift) and [schedules](../Sources/Floppy/CacheSchedule.swift) cover many existing local tasks. | Add evidence for rebuild cost, cross-app ownership, AI data, close matches, growth, updates and targeted care. |
| Drive and recovery | [CloudHub](../Sources/Floppy/CloudHub.swift) supervises a private NFS mount. [CloudDisk](../Sources/Floppy/CloudDisk.swift) uses an independent readback. [Trash records](../Sources/Core/Trash.swift) track the original and shortcut. [Drive recovery](../Sources/Floppy/DriveContinuity.swift) handles reconnect and intentional eject. | Persist the complete placement lifecycle, support per-account restart, retain both concurrent edits and prove native Finder behavior. A shortcut needs the mount. Offline snapshots have different edit semantics. |
| Quick Actions | **New in source.** [Discovery](../Sources/Floppy/Discovery.swift) suggests one older large media file or archive. [Quick Actions](../Sources/Floppy/QuickActions.swift) compares reported space and offers a six-action wheel for a selected file. [The file browser](../Sources/Floppy/FilesView.swift) routes the chosen account to the existing confirmation. | The initial rank considers capacity. It has no tenant policy, target budget, prediction of future use, system-wide overlay or complete conversion catalog. A disconnected account requires Cloud Drive setup. |

![Mac Quick Actions with sample destinations, a capacity margin and a shortcut warning](Media/QuickActions-Mac.png)

*Development build with synthetic accounts. “Most room” means highest eligible reported free space. Privacy and upload performance require separate checks.*

### Try the development build

1. Scan a local folder in **Free Up Space**. If a large eligible export is found, the suggestion names the source disk and shows the space still tied up until Trash is emptied. For an arbitrary file, open its context menu and select **Quick Actions**. Scanning never authorizes an upload.
2. Choose **Manage Cloud Drive** to connect an account. The sheet ranks mounted accounts by their latest usable capacity report. For an approved move, Floppy checks the report again before upload. Quota is a snapshot and providers can change it during a transfer. The existing verification and Trash checks still apply.
3. Select a local image and choose **Fit image**. Choose 100, 500, 1,000 or 2,000 KB and a longest edge of 1,024, 1,600 or 2,400 pixels. Review the encoded preview and byte count. **Save a copy** writes a separate JPEG beside the input and **Show in Finder** reveals the result.

[Image export](../Sources/Floppy/ImageExport.swift) accepts supported single-frame JPEG, PNG, HEIC, WebP and TIFF images up to 32 MiB and 48 megapixels. It applies orientation, flattens transparency onto white and renders sRGB pixels without copying the source metadata. A limit that cannot be met at the chosen size gives a correction. Saving never retires the original. For batch conversion, privacy review and visual signature marks see the [M6 development build](Mac-M6.md).

![Mac preview of a fitted JPEG, including file limits and actual bytes](Media/FitImage-Mac.png)

**Current selection rule.** For scanned local writable volumes use the largest proportional shortfall from a suggested free-space goal of 10% of capacity, bounded to 15–50 GB and capped at the disk size. Among equally pressured volumes prefer larger eligible allocations. The first pass looks for media or archives of at least 100 MB, with no recent modification or known use for 90 days. It skips flagged duplicates, links, vaults and known synced locations. Access dates can be unavailable. The suggestion is a reason to review the file. Selecting an account is always explicit. Unknown space, stale quota, active saves and a reserve violation suppress the move in this panel.

## Interaction design

### Overview and first launch

1. Keep the bird and lake, shrink the banner after the first completed scan and put **Scan My Files**, **Choose Folder** and **Try Sample** on the first screen. Show the scope before prompting. Full Disk Access is an optional follow-up to missing coverage. Preserve existing preferences on upgrade.
2. Use five primary destinations in a native sidebar. **Overview**, **Free Up Space**, **Files**, **Cloud Drive**, **Activity**. Keep drives and vaults below. Put Space Map within Free Up Space with an optional pinned shortcut. Files contains Organize, Sharing and Utilities. Activity contains Recently Deleted and Restore. Keep Applications, Automations and Agents under expandable Tools. All existing View menu routes still resolve.
3. Pin the selected volume, free bytes and scan coverage above a short plan. Favor a solid neutral list and a single jade action. Keep a small category tint, icon and text per row. Use aligned tabular sizes and dates. The banner should never push an unfinished save or primary action below the fold.
4. At 1,080×746 pt show a 208 pt sidebar, a flexible result list and a roughly 300 pt inspector. At 760×540 use an overlay inspector and a pinned review footer. Keep titlebar search, Back, Space for Quick Look and standard keyboard traversal. Preserve ⌘O for scan, ⌘K for connect, ⌘U for copy, ⇧⌘R for restore and ⌘F for find. Propose ⇧⌘P for commands after shortcut conflict testing.
5. Follow system appearance on new installs. Respect saved themes, Increase Contrast, Reduce Transparency and Reduce Motion. VoiceOver reads item, storage class, effect, reason, selection and disabled state. Every chart has a corresponding sortable table. Announce phase changes once. Use short highlight and selection transitions with no motion required for comprehension.

### Journey A · Make 30 GB available

| Screen | What the owner sees | Required behavior |
|---|---|---|
| Overview | “Macintosh HD has 9 GB free.” **Make room** opens a target field. | Default to the disk under pressure and let the owner choose another APFS volume or external SSD. Display shared-container scope so siblings never count twice. |
| Plan | “5 GB of downloads can be removed locally. 18 GB of finished exports could live in Personal.” | Separate current, estimated and pending space. Expand each folder into eligible files and excluded reasons. Exclude project libraries and the 12 GB destination that cannot fit the export. |
| Inspect | Original path and preview on the left. Personal, Studio and alternative SSD on the right. | Show provider and account identity, remaining quota, last check, approximate upload plus readback traffic and offline effect. An employer account is excluded unless deliberately allowed for this source. |
| Confirm | **Copy & Verify** keeps originals. **Move and Keep Shortcut** shows the exact changed paths and Trash consequences. | Default to copy. A move is a separate choice. Show an option to test reopen before retirement. Never silently switch accounts due to a quota change. |
| Activity | “Saved here”, “Uploading”, “Checking”, then **Open in Finder** and **Put Back**. | After successful clean eviction the estimate is 14 GB free. The export occupies Trash until released. Remeasure before calling it 32 GB free. Put Back keeps the cloud copy and removes only an unchanged Floppy shortcut. |

The [capacity example and failure states](ProductResearch.md#storage-expansion-specification) are binding. A second mode, **Cloud space**, groups cloud-only objects and local downloads by account. Its delete action must identify other devices affected. No cloud deletion belongs in **Make room on this Mac**.

### Journey B · Use a tool without leaving Finder

Select one screenshot, open **Quick Actions** from Services or the drop tray, choose **Share a redacted copy**, review on-device detections, manually add or remove opaque masks and preview the exported pixels. The system share sheet receives a separate sanitized file only after approval. If permissions or the detector are unavailable, offer manual masking. The receipt offers **Show in Finder** and **Open original**.

- Keep the center dedicated to the selected file or batch count. In the full implementation, a file drag plus optional modifier opens a nonactivating panel within the current screen, away from the menu bar and Dock. Dragging without the modifier behaves normally. Center, Escape and releasing outside cancel. Destructive commands can open a review but never run on pointer release.
- Provide an equivalent searchable list and a preferred-actions editor with reset. Single image, PDF, video, audio, general and no-file contexts follow [U1–U7](ProductResearch.md#quick-actions-and-offline-utilities). Multi-file tools show order before merging or encoding. App drops open the existing uninstaller review. A folder drop offers scan, organize, compare, pin and backup.
- Reuse Quick Look, Finder reveal, existing rename review, local Vision recognition, PDFKit and AVFoundation where supported. Put expensive operations outside the main actor. If a codec or editable Office export requires another product, show the requirement before a download or conversion. Never insert a cloud conversion fallback.
- In the menu bar, keep free space, queue status, current task, recently completed work and a single **Review** action. A desktop widget drills into the same active plan. A persistent floating shelf is optional. Closing the main window retains the approved transfer supervisor. Quit explains outstanding saves.

### Journey C · Explain System Data

Choose **Developer** or drop an unfamiliar folder on **Explain**. Show path, owning tool and evidence, allocation, last change, regeneration cost and the actual operation. For example, a stale npm install needs a coherent lockfile, clean worktree, no active builder and a verified project boundary. If the owner is uncertain, show **Reveal** and **Ignore**, with no destructive default. Docker volumes, local model weights, chat transcripts, app settings, Time Machine data, Mail and Photos libraries remain outside routine cleanup.

## Mac engineering decisions

**Finder integration.** Keep the current private-socket mount as a compatibility route. Compare a signed [replicated File Provider extension](https://developer.apple.com/documentation/fileprovider/replicated-file-provider-extension) and its [partial content interface](https://developer.apple.com/documentation/fileprovider/nsfileproviderpartialcontentfetching) against the current mount. Use a disposable domain to test enumeration anchors, placeholders, badges, pin/eviction, coordinated writes and measured range behavior. The OS controls local storage in a replicated domain. Evaluate [FSKit URL resources](https://developer.apple.com/documentation/fskit/fsgenericurlresource) only if a volume-style integration remains necessary. These are candidate architectures. MacBlaze’s marketing does not establish which technology it uses.

**Selection rule.** Prefer the native domain for general documents if it passes recovery and UX gates. Keep a streamed media route if native opens materialize entire assets. Never present two writable owners for the same account tree. Pause migration, drain and verify edits, snapshot mappings, validate old shortcuts and obtain confirmation before switching. Preserve existing paths during rollback or provide a tested repair tool.

**Storage.** Use stable volume and file identity, parent identity, flags, dates and current permissions. Preserve resource forks, tags and extended attributes or decline source retirement and explain the loss. Skip managed packages, aliases, special files, links, cloud placeholders and cross-volume boundaries unless explicitly supported. Separate APFS free space from estimated allocation, purgeable space, snapshots and clone sharing. A receipt must survive process death before Trash is touched.

**Drive control.** Extend [Journal](../Sources/Core/Journal.swift), [Jobs](../Sources/Core/Jobs.swift), [Drive status](../Scripts/cloud-live.go) and [writeback](../Scripts/cloud-writeback.go) with durable per-item states, stable object IDs, acknowledged ranges and conflict records. Keep secrets and resumable authorization outside plain activity rows. Protect temporary files, avoid storing content snippets in logs and offer local redacted diagnostics. Never revoke access merely because an entitlement check failed.

**Providers.** Qualify Google Drive, Dropbox, OneDrive, Box, Nextcloud and WebDAV independently. Add pCloud and Drime as new adapters only after [provider qualification](ProductResearch.md#provider-qualification). Hand iCloud eviction to supported system controls. Preserve Direct Cloud, vaults, encrypted sharing, migration, offline reader and external-drive workspaces. Keep games and code streaming experimental. Working project roots, running VMs and catalogs are ineligible for automatic offload.

## Delivery milestones

P0 is the safe storage release. P1 completes the daily desktop workflow. P2 adds advanced utilities and separately validated integrations. Dependencies are gates, not calendar estimates. The [shared acceptance criteria](ProductResearch.md#shared-acceptance-criteria) define the complete feature inventory.

| Milestone and owner | Depends on | Increment | Exit demonstration |
|---|---|---|---|
| **M0 · P0 · Mac client and QA** | Baseline | Record current navigation, scan coverage, drive failures and UI performance. Add the one-file Quick Actions entry and capacity comparison. | Render light/dark sheets at minimum size. Simulate stale, full, busy and absent accounts. Cancel without network writes. Existing copy and Trash flows remain reachable. Initial slice in this branch. |
| **M1 · P0 · Design and local engine** | M0 | C1, C2, C6. Redesign Overview, plan, map, selection and receipt. Add treemap and scan deltas. Preserve exact duplicates and introduce separate similarity review for photos, clips and audio. | Run overlap, hidden keeper, restricted folder and changed-file fixtures. Restore a file after restart. Keyboard and VoiceOver complete the sample. |
| **M2 · P0 · Storage and QA** | M0 | D2. Persist upload and save state, independent readback, two-writer conflict handling, unsent export, retry, stop and recovery. | Pass R3 and R4 with a simulated account and each enabled live provider. No bin move without a verified record and tested access route. |
| **M3 · P0 · Storage and Mac client** | M1, M2 | D1 and cloud cleanup. Add disk target, project groups, policy, alternatives, queue reservations, per-file selection, offline planning and restoration. | Run Journey A with 9 GB free and two disallowed destinations. Change quota during review and edit a source during verification. Both cases retain the original. |
| **M4 · P0 · Finder integration** | M2, M3 | D3. Run native-driver comparison, account migration, cached listings, pinning, Spotlight indexing, streaming, conflict status and provider certification. | Pass R1–R5 on selected architecture. Open and scrub footage in QuickTime and an editor, sleep and resume, eject deliberately and roll back without duplicate writers. Unsupported backends remain explicitly limited. |
| **M5 · P1 · Mac client and search** | M1 | F1, A1, U1, U5. Finder Services, optional drag gesture, command search, local OCR, virtual source folders, shelf, file operations, sample mode, reviewed agent and CLI actions. | Find a screenshot by visible words, correct an inferred date, move a selection from the shelf and undo after relaunch. No global access needed for the menu route. |
| **M6 · P1 · Media and documents** | M5 | U2, U3, U4, U6. Image and privacy tools, document and PDF tools, audio/video batch jobs, form, print, QR and invoice recipes. | Reopen outputs in Preview and QuickTime. Meet size, page, ordering, visual privacy and cancellation fixtures. Run with networking disabled and test the full-disk case. |
| **M7 · P1 · System tools** | M1, M2 | C3–C6. Cache levels, rules, Docker and developer ownership, AI histories and models, reset/uninstall, orphan review, Homebrew and vendor updates, login items, targeted repair, permissions and live status. | Demonstrate a shared container, active build, dirty worktree, model used offline, failed update and unavailable hardware sensor. All explain the reason. No personal or protected data enters an automatic run. |
| **[M8 · P2 · Integrations and privacy](Mac-M8.md)** | M5, M7 | U7 and remaining C3/C5. Clipboard and paste queue, capture, focus, awake, cleaning and media controls, optional mail/browser permissions and scoped security partner integration. | Verify pause, timeout, secure input, denied permission, battery and lock-screen behavior. Require independent engine review before malware claims. Never force lid wake, alter system protections or log a clipboard secret. |
| **[M9 · Release engineering and product](Mac-M9.md)** | M0–M4 for storage beta, M5–M8 for full suite | Signing, notarization, provider approvals, rollback, independent privacy review, trial and seat transfer. Validate [commercial hypotheses](ProductResearch.md#commercial-validation). | Meet R5 and R6. A lapsed trial can still export unsent edits, unlock existing files, restore, disconnect and quit. Pilot before expanding distribution. |

### QA, rollout and decision record

**Development checks on Apple silicon, 29 December 2026**

| Check | Observed result | Remaining limit |
|---|---|---|
| [Workflow checks](../Scripts/test.sh) and [file review](../Scripts/FlowCheck.swift) | The packaged-app test passed, including archive integrity, metadata checks, duplicate protection, cancellation, interrupted transfers, Trash recovery and vault restoration. | Local debug app with ad hoc signature. Google sign-in was disabled in this package because no desktop OAuth client was configured. |
| [Layout tests](../Scripts/LayoutChecks.swift) | 190 window layouts and 140 panel checks passed across appearances. The fixtures also exercise the reserve, full and stale quotas, blocked writeback, sync exclusion, source changes, JPEG byte ceiling and name collisions. | Synthetic data. Repeat with assistive technology and real users. |
| [Recovery test](../Scripts/DriveRecoveryChecks.swift) | An isolated mount recovered after killing its helper with a queued save and failing the next reconnect. The restored file matched byte for byte. Intentional eject stayed ejected through simulated wake. | A local folder backend exercises the mount and retry path. It cannot demonstrate hosted account durability. |
| [Simulated Google Drive](../Scripts/test-google-drive.py) | A loopback API retained both simultaneous creates and conflicting offline edits. A failed quota query left file reads available and later recovered without remounting. The 10,000-entry listing completed in about 97 ms on this run. Preloading visible folders downloaded no file bodies. | Synthetic token, test helper and local network timings. This checks correctness under controlled failures. It does not measure public internet performance, live OAuth or crash-free session rate. |

- Exercise the minimum supported OS and a current release on physical Apple silicon and Intel. Include APFS shared containers, case-sensitive volumes, external SSD removal, FileVault, low space, denied Full Disk Access, two network paths, no network and managed accounts. Test a migration from build 35 with shortcuts and pending writes.
- Repeat [Mac build and test procedures](Mac.md#build-and-verify) and [cloud verification](CloudDrive.md#verification). Existing local fast-listing results are useful regression fixtures. Measure full Finder paint, Quick Look, editor open and verified restore separately.
- Start new providers in browse-only mode, then verified copy, then reviewed retirement after independent readback and restore qualification. Disable a failing phase per provider without stranding existing data. Stop rollout on a lost acknowledged save, silent overwrite, unexpected deletion or privacy leak.
- Baseline release is ad hoc signed. Developer ID, notarization, applicable extension approvals, Google and Dropbox readiness and a distribution license are unresolved launch work. Proposed pricing and thresholds require validation. No new tracking or paywall is authorized by this document.
