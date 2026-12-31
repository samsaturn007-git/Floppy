# Floppy for Windows · Product requirements

**Decision draft · 29 December 2026**

**Implementation update · 1 January 2027.** See the [current x64 integration and test record](Windows-Integration.md) for the local build and outstanding release gates. The initial implementation and validation sections below describe the starting point.

Baseline [Windows x64 Preview 1](Windows.md) · Electron, Node workers, SQLite, WinFsp and the Floppy storage helper

[Competitive evidence and shared requirements](ProductResearch.md) · [Mac counterpart](PRD-Mac.md) · [Windows build and test guide](../Windows/BUILD.md)

[Try the build](#try-the-development-build) · [Interface](#windows-experience) · [Windows architecture](#windows-engineering-decisions) · [Milestones](#delivery-milestones) · [Validation](#validation-and-rollout)

## Product decision

An owner with a full C: drive should be able to tell whether to clean caches, move a finished file to their existing cloud account or leave it on a fast local disk. The plan must explain **which volume gains space**, **which account receives the file** and **what will work on the next flight**. Explorer stays the everyday file manager. Floppy adds a searchable library, local file tools, a reliable transfer queue and a recovery history.

**First paid milestone.** A person selects a large export in Explorer, sees two suitable destinations, verifies a move, reopens the cloud file, goes offline and restores it on a chosen drive. A smaller first win is fitting a photo or PDF to an upload limit without sending it to a website. Local review and recovery remain available with no purchase.

| Primary user | Trigger | Success |
|---|---|---|
| Laptop owner with C: nearly full and D: available | Space warning while downloading a project | Only actions that release C: space count toward the goal. Active work goes to a fast SSD or stays put. |
| Creator with personal and employer cloud accounts | Large recordings occupy Downloads | A personal recording never defaults into the employer tenant. The user can seek, pin, unpin and export a verified copy. |
| Student or office worker | “The invoice from last week” or an upload form with a size limit | Review editable query filters, see OCR results, convert locally and open a correctly sized copy. |
| Developer using WSL, Docker and multiple IDEs | System usage is climbing again | Explain the disk image without removing it. Review only confirmed generated artifacts after checking project state. |

## What exists and what changes

| Component | Existing behavior and source | Gap to close |
|---|---|---|
| Shell | [UI](../Windows/app/ui.js), [browser](../Windows/app/browser.js), [tray](../Windows/app/tray.js) and [native bridge](../Windows/app/main.js). Sidebar, folder browsing, bubble map, tray, optional edge drop and Send to already exist. | The current overview uses a tab for suggestions. File review puts cloud move behind More. There is no complete type-specific utility library or persistent source search. |
| Local engine | [Files](../Windows/app/files.js), [engine](../Windows/app/engine.js), [naming](../Windows/app/naming.js) and [PowerShell integration](../Windows/app/windows.ps1). Scans, exact duplicates, verified copies, organization, OCR, bin recovery, app inventory and portable archives. | C: measurement and a folder scan have different scope. Multiple volumes, browser caches, project proofs, media similarity and a full plan need explicit Windows implementations. |
| Drive | [Cloud](../Windows/app/cloud.js), [transfers](../Windows/app/transfers.js), [writeback](../Scripts/cloud-writeback.go) and [UI](../Windows/app/tools.js). WinFsp supplies a fixed-letter drive. Direct download tracks checkpoints. Existing offload creates a .lnk and sends the original to the Recycle Bin. | Current move requires eject and a free drive letter. The shortcut depends on that letter. Interrupted uploads can restart. Reconcile uncertain commits and protect edits before enabling native placeholder migration. |
| Initial implementation | **New in source.** [Space planning](../Windows/app/space-plan.js) finds one large idle media/archive candidate, excludes known sync and local alias paths and ranks reported capacity. Quick Actions includes preview, copy, Explorer and organization. Cloud move now verifies the remote bytes as a stream against the local file and previously reviewed digest. | This preview does not increase disk capacity or add an Explorer driver. It compares eligible accounts on request. Eject is still required for the move. Policy, multi-file placement, fresh reservations and OS-wide invocation are future work. |

![Windows client Quick Actions in the Electron layout fixture, with a suitable, full and unavailable account](Media/QuickActions-Windows.png)

*Development UI rendered on macOS with a synthetic selection and mock capacity reports. Validate system integration on Windows hardware.*

### Try the development build

1. In **Free Up Space**, scan a folder on a fixed or removable local drive. For a qualifying item the suggestion shows the drive letter, available space and estimated space still tied up until the Recycle Bin is emptied. Select a single result to open **Quick Actions** at any time.
2. Choose **Compare space**. With a mounted drive, read the helper’s status. When unmounted, request each supported provider’s capacity. A pending save, stale result, unknown quota or insufficient margin suppresses the corresponding move. **Review** shows the destination and requires a separate confirmation. Floppy checks the selected account again and never falls through to another one. A disconnected or stale status prevents a clean eject.
3. Select a local JPEG or PNG and choose **Fit image**. Choose 100, 500, 1,000 or 2,000 KB and a longest edge of 1,024, 1,600 or 2,400 pixels. Preview the exact JPEG and byte count. **Save a copy** writes a separate file beside its source. **Show in Explorer** locates it.

[Image export](../Windows/app/image-export.js) accepts supported single-frame JPEG and PNG up to 8 MiB and 48 megapixels. The renderer applies orientation, draws on white in sRGB and encodes without copying the original metadata. The file worker rechecks the source identity and size ceiling, then verifies staged bytes before publishing without overwriting. A limit that cannot be met leaves the original intact. Other formats, batches and redaction remain in W6.

![Windows preview of a fitted JPEG, including file limits and actual bytes](Media/FitImage-Windows.png)

**Current selection rule.** Windows scopes the recommendation to the chosen scan drive. It prioritizes the largest reported allocation among media and archives of at least 100 MB with no access or change recorded within 90 days. It excludes known sync and local account roots, links and common system locations. Allocation can fall back to file size and access dates can be stale. A move always needs a person to review it. Automatic comparison across local drives, keeper reconciliation across scans and ownership policy belong to W1–W3.

## Windows experience

### Home, search and review

- Keep the bird and the landscape identity. Replace repeated large banners on working pages with a compact drive header, an actionable free-space target and a **Review plan** command. Preserve full artwork on first launch and sample completion. Use Segoe UI Variable with system fallback, platform focus and accent, rounded Fluent-style controls, solid high-contrast backgrounds and native window controls.
- Left navigation groups **Home, Files, Free Up Space, Cloud Drive, Activity**, expandable **This PC** volumes and **Tools**. Files holds recent, source, kind, Organize and Sharing. Free Up Space includes categories, Space Map and application breakdown. Activity contains transfers, Recently Deleted, restore and rollback. Keep Settings anchored below. Preserve legacy routes, tray commands and keyboard bindings during migration.
- At 1,280×800 logical pixels use a 224 px navigation pane, a flexible list and a 320 px inspector. At 820×610 collapse secondary details into a side sheet. At high scaling use one scrolling column and a sticky review footer. Test at 100%, 125%, 150% and 200%, including a monitor switch during a drag. Make every command reachable through the keyboard and Narrator.
- Keep Ctrl+F for search, Ctrl+K for connecting, Ctrl+O for scan, Ctrl+U for copy, Ctrl+Shift+R for restore. Propose Ctrl+Shift+P for commands. Global search is configurable and off until registered successfully. Avoid taking Alt+Space from the system menu or another launcher. F2, Space, Enter, Backspace, Ctrl+Shift+N, selection, copy and paste follow Explorer conventions within the file view.
- The first run offers sample files, a picked folder or a profile scan. State which known folders will be read, including OneDrive redirection, before requesting access. Keep slow network roots and placeholders out by default. A blocked path counts as unmeasured. Do not require admin rights for an ordinary scan.

### Journey A · Make room on C:

1. Select **C: · 9 GB free** and choose **30 GB free**. Display actual available volume space and drive label separately. Never offer to expand an NTFS partition or merge cloud quota into the number shown for C:.
2. Show **5 GB of clean downloads**, **18 GB of finished exports** and **Keep here** for the active editing cache. Files on D: remain searchable and outside the C: total. The [worked example](ProductResearch.md#storage-expansion-specification) is the expected arithmetic.
3. Compare a connected personal account with 50 GB free against a 12 GB account and a restricted work tenant. Show identity, fresh quota, queued bytes, offline implications and upload plus verification cost. Include D: as a verified local alternative when suitable. Never store an entire plan under a single unrestricted cloud grant.
4. Show the exact before and after names. Offer **Copy and verify** or a separately confirmed **Move and keep shortcut**. In the compatibility route, state the fixed drive letter needed to reopen. A new sync root should show **Available online** and **Keep on this device**. Arbitrary user folders must never be converted into sync roots.
5. Put progress and cancel in Activity and the tray. On unplug, show the staged location and **Save a copy** if complete. After verification, open in Explorer and demonstrate **Put Back**. Recycle Bin still consumes space. Remeasure for the 14 GB intermediate and possible 32 GB final result. If the volume lacks reliable recycling, retain the original and offer copy-only.

### Journey B · Find and transform a document

Type “last week’s PDFs from WhatsApp” or “pichle hafte ke PDF” into Files. Show chips for source, type and absolute local dates. Keep unsupported words as literal text. A source tag is evidence about a download, never proof of the sender. Parse available origin metadata locally, keep only a normalized host or app and show **Unknown** when absent. Preserve Mark of the Web. Do not fetch site icons.

Open the result with Space, select multiple files, choose **Merge PDF**, reorder, preview page count and save a separate copy. For scanned pages offer searchable text, form fill and a visible signature. For a screenshot offer **Fit under 500 KB**, show dimensions and actual bytes and warn about flattening transparency. Every resulting file opens in its normal application. Cancellation, duplicate names and a full disk must leave the input unchanged.

### Journey C · Act from anywhere

Explorer selection → **Floppy** → a short list of applicable actions. A tray hotkey or drag to the optional shelf opens the same six-context wheel. No selection opens Starter. Use a labeled list with the same action IDs for keyboard and screen readers. Escape, center click or outside release cancels. A drag across monitors must retain the correct item count and pointer location. A shortcut conflict, disabled extension or elevated source window leaves the tray and in-app route usable.

The tray shows one free-space number for the pinned disk, upload status and an alert only for sustained pressure or intervention. Explain a file lock by identifying the owning program where available. Provide **Open app**, **Try again** and **Skip**. Do not terminate another process automatically.

## Windows engineering decisions

**Compatibility first.** Keep the Electron renderer for UI, existing workers for file logic and the Go helper for WinFsp. Do not put mounting, content indexing or privileged maintenance in the renderer. Validate commands in the main process or worker, including source identity, normalized path, permission, current destination and action scope. The UI is never an authority to delete an arbitrary path. The preview’s optional WinFsp installation remains a separate step.

**Native experiment.** Prototype a signed per-user helper using the [Cloud Files API](https://learn.microsoft.com/en-us/windows/win32/cfapi/build-a-cloud-file-sync-engine). Register an isolated Floppy-owned sync root on a supported local volume. Evaluate [hydration policies](https://learn.microsoft.com/en-us/windows/win32/api/cfapi/nf-cfapi-cfregistersyncroot), identity-based callbacks, cancellation, pin states and reparse behavior with Explorer, Photos, Office, Defender, Search and video editors. Measure bytes actually read during thumbnails, search and playback. Only evict complete in-sync, unpinned data. An unavailable callback must produce a bounded error and a recovery route.

**Architecture choice.** Use the native root for qualified document workflows if R1–R5 pass. Keep WinFsp for a streamed drive or machines where integration is unavailable. Always allow app-only verified copies. A given account tree has one writable owner at a time. Map paths by volume GUID, account ID, provider object and revision. Before migrating, drain outstanding work, snapshot the manifest and links, confirm the switch, test reopening, then retire the old route. Retain rollback mappings. Never rewrite arbitrary .lnk files.

**Shell launch.** Follow [Microsoft’s packaged Explorer command guidance](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/integrate-packaged-app-with-file-explorer). For Windows 11, evaluate app identity plus a tiny [IExplorerCommand](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nn-shobjidl_core-iexplorercommand) implementation. Pass only the selected shell items to a user-scoped broker. Do not run a scan or remote request inside Explorer. Keep the existing Send to path for Windows 10, portable builds and policy-restricted PCs. Remove registrations cleanly on uninstall.

**Data and recovery.** Extend [state](../Windows/app/state.js) with versioned transactional records for files, transfers, intended changes and recovery. Protect credentials and session URLs with OS user protection. Preserve the matching vault format and independent recovery reader. Distinguish allocated bytes from logical fallback. Exclude junctions, reparse/sync roots, other profiles, hard links, EFS or alternate streams that cannot be preserved, app data, WSL disks, active VM images, Windows-managed paths and executable content from suggested offloads. Validate reserved names, case-insensitive collisions, long paths, UNC roots and target normalization. Verify a recoverable bin entry before claiming **Put Back**. When uncertain, preserve both copies and give explicit instructions.

**Providers.** Certify Google Drive, Dropbox, OneDrive personal and business, Box, Nextcloud and WebDAV independently. Add pCloud and Drime after [adapter qualification](ProductResearch.md#provider-qualification). Preserve S3 and Google Cloud Storage direct workflows as separate destinations. Let the owning application handle third-party sync roots, including OneDrive Files On-Demand. Emptying provider trash, releasing a local download and retiring an original have separate verbs and permissions.

## Delivery milestones

P0 covers the reliable storage release. P1 brings the daily tools to parity. P2 covers optional OS, privacy and account integrations. Each row includes the corresponding [shared requirements](ProductResearch.md#shared-acceptance-criteria) and the Windows-specific difference.

| Milestone and owner | Depends on | Increment | Exit demonstration |
|---|---|---|---|
| **W0 · P0 · Windows client and build** | Preview | Fix shared helper compilation. Add single-file Quick Actions, conservative capacity ranking and streaming remote verification. Establish repeatable UI and worker fixtures. | Windows x64 installer payload matches source and checksum. Test unavailable quota, active transfers, wrong digest, protected folders and no-account state. Validate on a physical PC before public release. Initial source work in this branch. |
| **W1 · P0 · Design and local storage** | W0 | C1, C2, C6. Per-volume measurement and targets, profile scan, capture gallery, treemap and change comparison, exact keeper lock, similar media review, durable selection, exclusions and bin receipts. | Test redirected Downloads, C: and D:, hard links, unsupported allocation, moved mount point and protected folders. Recycle a disposable file, reboot and restore. No double-counted bytes. |
| **W2 · P0 · Transfer engine** | W0 | D2. Persist writeback and resumable sessions, supervisor heartbeat, recover on login, network change, sleep and helper failure. Handle expired sessions, changed revisions, insufficient space and drive-letter collision. | Pass R3 and R4. A competing edit produces two intact copies. Restart after each commit boundary. A pending export works without an account token. A purposeful eject stays ejected. |
| **W3 · P0 · Planner and cloud** | W1, W2 | D1. Add source-drive ranking, user targets, safe groups, personal/work boundaries, queue reservations, editable destinations and cloud-only cleanup. Eliminate mandatory eject only with serialized account access. | Complete Journey A. Remove the preferred SSD, fill a remote account after selection and revoke one grant. Keep every affected original. A blocked provider must not freeze unrelated folders. |
| **W4 · P0 · Windows integration** | W2, W3 | D3. Qualify native sync root and WinFsp fallback, provider capabilities, range reads, Explorer badges, pinning, change tracking, thumbnail behavior and upgrade/rollback. | Pass R1–R5 with supported drivers. Verify no body fetch on metadata-only browsing, clean eviction, complete offline pins, dirty export, remount and single-writer migration. |
| **W5 · P1 · Shell and search** | W1 | F1, U1, U5, A1. Command palette, configurable global entry, Explorer command, Send to, shelf, OCR and local source library, batch file operations, resettable samples, local agent and CLI preview. | Journey C works with no shell extension. Search a sample screenshot, correct a source filter, preview organization and undo after restart. A revoked grant fails closed. |
| **W6 · P1 · Tools and codecs** | W5 | U2–U4, U6. Image conversion, compression, privacy and annotation, PDF tools, audio/video conversion and editing, print/ID, invoice and QR templates. Use native codecs or vetted offline workers. | Complete Journey B offline. Validate output limits, alpha/orientation, searchable documents, signed-copy disclosure, ordering and A/V sync. Handle unavailable HEIC/HEVC and abort without damaging originals. |
| **W7 · P1 · PC care** | W1, W2 | C3–C6. Browser/profile and application caches, dumps, installers, Delivery Optimization, NuGet, Gradle, Node, Python, Docker, WSL and AI histories. Scheduled review, app removal and updates, leftover evidence, startup and supported repairs, process and hardware status. | Demonstrate a locked cache, a shared vendor directory, a non-rebuildable project, offline model and a UAC refusal. Never bulk-remove registry entries, driver stores or VHDX files. Use installed-app, Store or supported package-manager workflows. |
| **W8 · P2 · Privacy and integrations** | W5, W7 | U7 and remaining C3/C5. Opt-in clipboard, paste queue, Snipping Tool, color, focus, awake and cleaning, window/media controls, optional mail and browser connectors, Windows Security status and supported scan handoff. | Test multiple displays, secure desktop, Fast User Switching, Clipboard History disabled, sleep policy and locked sessions. Show unavailable status accurately. Require a validated engine for any in-app malware claim. |
| **W9 · Release engineering and product** | W0–W4 for storage beta, W5–W8 for full suite | Authenticode signing, clean installer, update recovery, uninstall and seat transfer. Test [offer and recovery access](ProductResearch.md#commercial-validation). | Pass R5 and R6. Update with a paused transfer and restore after downgrade. Disabled billing leaves recovery and exports usable. Release per adapter and driver, with rollback. |

### Specific care boundaries

- Show installed applications by vendor, footprint, updates and startup impact. Invoke the registered uninstaller, verify completion, then scan for restricted residual caches. A copied program folder cannot restore a service or registration. For reversible startup changes record the original value and confirm its current owner before undo.
- Prefer supported Windows settings and maintenance tools. Explain why a task is relevant before a Search repair, icon cache refresh, DNS reset, storage optimization or image check. Ask for elevation only for the named action, report the actual outcome and never weaken Defender, firewall or update settings. Battery and sensor data are hardware-dependent.
- Preview scheduler scope, exclusions and next run. Honor metered networks, battery saver, Office lock files, browser profiles, offline content, source-control state and current user. Separate cleanup from sign-in data, privacy history, backups and remote mailbox changes. Respect existing organizational policies.

### Validation and rollout

**Development checks on macOS, 29 December 2026**

| Check | Observed result | Remaining limit |
|---|---|---|
| [Worker and storage tests](../Windows/tests/engine.test.js), [capacity rules](../Windows/tests/space-plan.test.js) and [cloud helper tests](../Windows/tests/cloud.test.js) | All 19 tests passed. Covered missing and stale reports, a cancelled quota check, failed digest, resumable downloads, image limits and collision handling. | The quota command and readback used a temporary local backend. Provider behavior still needs live qualification. |
| [Electron walkthrough](../Windows/tests/layout.js) | A queued write disabled every account. After a recheck, only the eligible account opened a confirmation. The test also resized a sample image below 100,000 bytes without changing its original. | Synthetic capacity, a Mac-hosted renderer and no actual recycling. Test Explorer, PowerShell, local drive identification and WinFsp on Windows. |
| [Installer verification](../Windows/verify.py) | The x64 installer contains the expected portable archive. The executable architecture, source contents, assets and checksums passed validation. | Unsigned development package. No Google desktop credentials were bundled for this build. |

Run [Windows build checks](../Windows/BUILD.md) plus [the common R1–R6 suite](ProductResearch.md#common-release-tests). Use a physical Windows 11 x64 laptop and desktop, a Windows 10 x64 compatibility cohort where supported, standard and managed users, fresh install, preview upgrade, NTFS, exFAT, BitLocker, OneDrive redirection, multi-monitor scaling, low battery and intermittent Wi-Fi. Server automation and a Mac-hosted Electron run do not certify a Windows desktop. ARM64 is a separate qualification decision.

Roll out one provider in copy-only mode, add verified restoration, then allow reviewed retirement. Pause that operation on any incorrect digest, unauthorized placement, unexportable dirty save, duplicated commit or misleading space total. Do not uninstall a driver, delete a cache or clear user data to recover from a failed test. Publish the supported account and driver matrix before charging.
