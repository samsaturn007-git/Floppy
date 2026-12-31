# Floppy competitive research and feature inventory

[Mac PRD](PRD-Mac.md) · [Windows PRD](PRD-Windows.md) · Research snapshot, 29 December 2026

**Recommendation.** Give someone with a full drive three choices on the file they recognize. They can keep it nearby, make a smaller copy, or move it to an account with enough room. Show the consequence and let them open the result. A working restore is a better reason to buy a storage utility than a large scan total.

[Product analysis](#what-happens-in-each-product) · [Milestone map](#where-the-research-lands) · [Cleaner and search](#cleaning-finding-and-care) · [Utility catalog](#quick-actions-and-offline-utilities) · [Cloud storage](#storage-expansion-specification) · [Release tests](#common-release-tests) · [Pricing experiment](#commercial-validation)

## What we checked

The nine references resolve to eight products. [y2QkrF88i0](https://t.co/y2QkrF88i0) repeats [TrashMac](https://trashmac.com/). [e9ooQMCfRL](https://t.co/e9ooQMCfRL) goes to [Mole](https://mole.fit/), [97IhfH2wHR](https://t.co/97IhfH2wHR) to [PureMac](https://github.com/momenbasel/PureMac), and [0wxxJnVx0Q](https://t.co/0wxxJnVx0Q) to [Luma Ring](https://lumaring.app/). The cleanmyios.com address currently presents OwlCleaner for Mac. Drawr targets Windows. Mole publishes separate Mac and Windows products.

We inspected public sites, interactive examples, product screenshots, help pages, release notes, selected PureMac source, Floppy source and its existing test reports. The UI observations below refer to those surfaces. We did not install competitor binaries, buy licenses, compare identical disks, inspect proprietary internals, or validate their reliability claims. Prices are displayed USD offers, subject to change. Feature IDs below identify proposed Floppy behavior. Each PRD assigns them to platform milestones. No third-party branding, illustrations, code or layouts need to be imported.

## What happens in each product

### OwlCleaner — explain an unfamiliar folder

[Product and sample workspace](https://cleanmyios.com/) · [File lookup](https://cleanmyios.com/can-i-delete) · [Developer guide](https://cleanmyios.com/guides/developer-disk-cleanup-mac) · [Docker guide](https://cleanmyios.com/guides/docker-disk-space-mac)

- The demo expands an opaque system-storage figure into tool owners. Clicking a tool changes the right pane to locations, size and risk. A project check explains lockfile, version-control state and regeneration. A second example groups operations by reversibility. Those are separate decisions. Rebuildable data can still be permanently removed.
- Docker cache, images and stopped containers get separate attention. Local model downloads, generated Xcode data, runtimes, archives, package stores and editor caches have different replacement costs. Apple-managed models and indexes route to Settings. AI histories and local secret warnings make privacy a separate task.
- The drag-to-ask sample is an especially useful entry for an unfamiliar file. Implement **Explain this file** on the real selection, showing owner evidence, last observed use, how to recreate it and what would be lost. Include a confidence state for incomplete evidence. A matching folder name alone never authorizes removal. **C3, C4, U1**.
- Free analysis and a limited $9 unlock moving to $19. A developer can see the reason to pay before granting a write.

### TrashMac — make review small enough to finish

[Home](https://trashmac.com/) · [Interactive demo](https://trashmac.com/demo/) · [Feature examples](https://trashmac.com/features/) · [Release notes](https://trashmac.com/changelog/) · [Agent controls](https://trashmac.com/mcp-server/) · [Pricing](https://trashmac.com/pricing/)

- The sample has a short text sidebar, horizontal disk strip and a selectable chart. The final sheet repeats the selected total, names, expandable locations, preview, removal from selection and a conspicuous final verb. Menu bar and floating widget link back to review. The useful interaction is deleting a row from the *plan* without changing the disk.
- The 1.2.1 notes go beyond Floppy’s [earlier 1.1 comparison](Milestones.md#trashmac-feature-comparison). Guided setup splits file and cache estimates. Compare adds probable video, music and photo matches. Deeper review includes backups and leftovers. Care covers updates, volumes and live readings. Optional usage sharing is distinct from licensing.
- The feature tour groups large files, downloads aged 90 days, captures and installers. Content comparison protects a keeper. Cache risk levels widen scope. Personal items go to Trash, some developer operations bypass it. The desktop agent shows up to 20 paths and requires confirmation. Build a shared review that displays hidden selections, preserves a keeper across groups and keeps every irreversible operation separate. **C1–C4, C6, A1**.
- Free review, sale prices of $4.19 for year one or $6.99 once, with a separate paid agent action. Avoid a second purchase for a different way to reach the same approved action.

### Drawr — find a file by what happened to it

[Home, shortcuts and tool catalog](https://trydrawr.com/) · [File tools](https://trydrawr.com/guides/windows-file-tools) · [Disk map](https://trydrawr.com/guides/disk-map) · [Privacy](https://trydrawr.com/privacy.html)

- [Home](https://trydrawr.com/assets/v7-home.webp) uses a wide search field, colored virtual folders, a reclaim strip, download sources and recent thumbnails. The [tool library](https://trydrawr.com/assets/v7-tools.webp) accepts a drop before a tool is chosen. Category filters narrow a dense labeled list. Virtual folders leave originals in place.
- The query example turns language, including mixed Hindi and English, into editable source, date, kind and size filters. Local OCR makes text inside a screenshot searchable. Source pages use download provenance. OS metadata can be stripped or refer to a redirect. Show **Unknown** and never infer who sent a file. Drawr discloses network requests for site icons. Floppy can use bundled glyphs.
- Its cleanup demonstration uses installers older than 30 days, archives idle two months, content duplicates, temporary data, Recycle Bin and files above 500 MB. The 34 offline tasks incorporate specific form constraints and print layouts. Offer the same tasks in context, without duplicating the tools by format. Keep Floppy’s connect shortcuts and offer remapping for global search. **C1, C2, F1, U1–U6**.
- Single-PC perpetual license, no trial, periodic verification and device transfer. The static price fields were dynamic, so no numeric comparison is assumed.

### CleanMyMac — one start with several independent decisions

[Product](https://macpaw.com/cleanmymac) · [Smart Care](https://macpaw.com/support/cleanmymac/knowledgebase/smart-care) · [Tool directory](https://macpaw.com/support/cleanmymac/knowledgebase/my-tools) · [Cloud Cleanup](https://macpaw.com/support/cleanmymac/knowledgebase/cloud-cleanup) · [Space Lens](https://macpaw.com/support/cleanmymac/knowledgebase/space-lens) · [Menu](https://macpaw.com/support/cleanmymac/knowledgebase/cleanmymac-menu)

- Smart Care runs a subset of five modules, including cleanup, malware checks, maintenance, updates and Downloads duplicates. People can inspect tasks before running them. Favorite tools bypass the full scan. Space Lens uses bubble size and drill-down. The completion view makes one outcome dominant with a quieter log action. Retain labels beside icons and keep failures visible beside partial success.
- Cloud Cleanup distinguishes releasing a downloaded copy, removing content everywhere and deleting a remote-only object. Use a different confirmation for each. Floppy’s opportunity is to add a fourth operation, verified placement of an ordinary local original, with a record of how to get it back.
- Monitoring, login items, permissions, browser activity, mail attachments, inbox cleanup, privacy traces, AI data, snapshots and app updates widen the job. A security setting check cannot establish that a machine is malware-free. Separate protective scanning from general storage work and gate any scanning claims on independent validation. **C1–C6, D1–D3, U1**.
- The product page advertises a trial and a starting monthly equivalent of $3.33. The comparison point is the breadth and continuity of maintenance.

### Mole — put the cost of rebuilding next to the bytes

[Mac](https://mole.fit/) · [Cleanup](https://mole.fit/mac-cleaner) · [Apps](https://mole.fit/mac-app-uninstaller) · [Maintenance](https://mole.fit/mac-optimizer) · [Monitor](https://mole.fit/mac-system-monitor) · [Windows](https://mole.fit/windows) · [Separate CLI](https://github.com/tw93/Mole)

- The Mac [scan result](https://mole.fit/img/en/clean.jpg) gives the center to one result and one review button. A separate AI page handles model and session choices. Other views cover apps, repairs, a treemap with growth since a scan, processes, hardware and a menu bar monitor. Keep the single next action and show the underlying data on demand.
- Separate disposable output from costly downloads and irreplaceable work. Show the cost of removing model weights, stale coding sessions, worktrees or an idle CLI. App identity narrows leftovers. Shared vendor data and unclear matches need review. Updates follow their source. Repairs can skip unsafe device states with a reason.
- Windows uses its own uninstallers, leftover review, startup backup, file-lock attribution, system checks, WSL explanations and tray tools. Translate the task to the OS. The GUI and open-source CLI have distinct scopes. **C2–C6, A1, U7**.
- $19 for one platform covering two computers, $29 for three across Mac and Windows on the Windows page. The Mac page describes two uses of several actions before purchase. A cross-platform household offer is worth testing.

### PureMac — show the limits of a scan

[Repository and screenshots](https://github.com/momenbasel/PureMac#readme) · [Keeper validation](https://github.com/momenbasel/PureMac/blob/453a7568f64d0987dfdd44c3d1c945f36fb1800e/PureMac/Services/DuplicateFinder.swift) · [Similarity](https://github.com/momenbasel/PureMac/blob/453a7568f64d0987dfdd44c3d1c945f36fb1800e/PureMac/Services/SimilarPhotoFinder.swift) · [Orphan boundaries](https://github.com/momenbasel/PureMac/blob/453a7568f64d0987dfdd44c3d1c945f36fb1800e/PureMac/Logic/Utilities/OrphanSafetyPolicy.swift) · [Scheduler](https://github.com/momenbasel/PureMac/blob/453a7568f64d0987dfdd44c3d1c945f36fb1800e/PureMac/Services/SchedulerService.swift)

- Grouped sidebar, illustrated scan header with expandable scope, capacity strip and labeled shortcuts. Stopping retains completed categories. A receipt separates Trash, permanent and tool-managed work. Prior and current folder results expose growth and missing paths.
- In the inspected source, exact matches have physical identity and keeper checks. Probable photos use thumbnails, luminance differences, color and shape. The latter view only compares. Orphan eligibility restricts roots and blocks sensitive subtrees. The scheduler guards against overlapping runs and a changed schedule.
- Transfer those distinctions into Floppy’s existing review, together with an exportable receipt, protection status that allows unknown, a small preview CLI and separate manual backup review. Keep macOS-managed and purgeable values out of estimates. **C1–C6, A1**.
- Free MIT-licensed utility. A basic disk scan is a weak paid differentiator.

### Luma Ring — the selection chooses the toolbox

[Interactive rings and FAQ](https://lumaring.app/#rings) · [Guides](https://lumaring.app/mac/) · [Compression](https://lumaring.app/mac/compress-video/) · [Signing](https://lumaring.app/mac/sign-pdf/) · [Merging](https://lumaring.app/mac/merge-pdfs/) · [App removal](https://lumaring.app/mac/uninstall-apps/)

- Drag a file and press Option. The ring puts the input size at its center. Highlighting a sector changes the proposed action. Six contexts cover images, PDF, video, audio, general files and an empty-hand launcher invoked with Option and Command. **More** exposes secondary commands. The website shows alternative styles, materials and accents.
- Compression asks for quality or an upper bound, displays an estimate, writes a sibling and offers reveal. PDF work uses ordered pages and a canvas for signature, dates and ticks. Privacy tools suggest faces and personal text to cover. The clipboard, paste queue, shelf and floating stack bridge applications. Undo is attached to the outcome.
- The starter tools include focus, screenshots, color, keyboard cleaning, awake timers, window and media controls. Their access differs by OS. Floppy should offer an explicit hotkey and drop target first, never require global monitoring for file actions, and never promise closed-lid operation. Surface the same command in the file inspector, wheel, search, shelf and receipt. **U1–U7, D1**.
- $14 for one Mac or $28 for three with a year of updates. The immediate benefit is completing a real task while the file is already selected.

### MacBlaze — move cold files while keeping them reachable

[Product and FAQ](https://macblaze.space/) · [Expansion guide](https://macblaze.space/guides/expand-macbook-storage) · [Streaming](https://macblaze.space/stream) · [Sign-in](https://macblaze.space/connect) · [Privacy and cache](https://macblaze.space/privacy) · [Editing](https://macblaze.space/video) · [Developer guidance](https://macblaze.space/for/developers)

- The site shows a Finder location with account folders and an eject affordance. Provider sign-in precedes browsing. Multiple accounts can be added. Its space review puts a Move or Trash action on each row under a segmented estimate. Name search, right-click organization, a Downloads review, agent approvals, uninstall and history make the drive part of the cleaner.
- It advertises eight provider families, 1 MB demand reads, video head/tail prefetch, a bounded cache and uploads surviving interruption. Treat per-file footprint, immediate playback and offline availability as vendor claims. The privacy page describes caching parts. Recently opening a file does not prove it is fully available offline. The public pages do not establish a specific driver, commit protocol, multi-writer guarantee or crash rate.
- The editing and developer guides separate archival footage from edit databases, proxies and running VMs. This is the most useful input to the planner. Prefer local or external SSD for active projects. Offer an offline pin before a trip. Do not recommend moving a working database simply because it is large.
- Floppy already has account folders, range reads, an optional cache, history and independent readback. The gap is picking a suitable source **and** destination, making partial availability obvious, and reconciling the exact revision across failures. See **D1–D3, F1, C4, A1**. The displayed introductory price is $19.99 for two Macs with a three-day trial. The FAQ specifies Google Drive licensing and review limits.

## Where the research lands

Each row links a product decision to the first implementation milestone and the later work it needs. The [Mac sequence](PRD-Mac.md#delivery-milestones) uses M and the [Windows sequence](PRD-Windows.md#delivery-milestones) uses W. The numbers identify matching outcomes across platforms. Order follows dependencies.

| Product | First useful change | Mac / Windows | Proof to require |
|---|---|---|---|
| OwlCleaner | Explain the owner and rebuild cost of an unfamiliar directory from the file selection. | M5, M7 / W5, W7 | A project with local edits and an unrecognized owner gets a reason to keep it. |
| TrashMac | Make exclusions, duplicates, previews and reversibility visible in a single review. Add compact status and scoped approvals. | M1, M5, M7 / W1, W5, W7 | Exclude one of two overlaps, verify the total and restore the correct file after restart. |
| Drawr | Find by origin and visible text, then fit a copy to a form limit. | M0, M5–M6 / W0, W5–W6 | A JPEG stays below the requested byte limit. Missing provenance remains unknown. |
| CleanMyMac | Keep one scan entry and separate local, cloud and permanent actions. Add the appropriate care tools per platform. | M1, M3, M7–M8 / W1, W3, W7–W8 | Releasing a downloaded copy leaves the provider object accessible on another device. |
| Mole | Show growth between scans and surface expensive caches, application ownership and system state. | M1, M7 / W1, W7 | A large model and a disposable build artifact have separate controls and recovery expectations. |
| PureMac | Distinguish exact copies, possible matches, uncertain scope and permanent operations. | M1, M5, M7 / W1, W5, W7 | A rotated photo or shared app directory cannot enter unattended cleanup. |
| Luma Ring | Make actions follow the selection. Start with the file wheel and image fitting, then add shell entry, media tools and an empty-selection launcher. | M0, M5–M6, M8 / W0, W5–W6, W8 | The same selection and options produce the same review from a mouse, keyboard or shell entry. |
| MacBlaze | Connect older files to usable cloud space, with explicit saves, restore, offline access and native browsing. | M0, M2–M4 / W0, W2–W4 | Interrupt an active save, resume, verify the bytes, reopen through Finder or Explorer and restore while keeping the cloud version. |

**Launch sequence.** Demonstrate a verified move and restore first. Qualify storage by provider and platform. The tool catalog can ship independently once the local workflow passes. Native shell changes, security claims and paid access each need their own release decision. M9 and W9 cover packaging and the commercial experiment.

## What should feel different in Floppy

| Situation | Entry | Result that earns trust |
|---|---|---|
| “I need room now.” | Free Up Space → choose a disk and a target | A ranked plan separates recoverable downloads, pending Trash, archive candidates and excluded work. Only observed free-space change counts as released. |
| “I don’t remember the name.” | Find → type a phrase or choose a source | Editable filters and a local preview lead directly to a file action. No provider body fetch during search. |
| “I need this smaller.” | Select a scan result or drop it on the bird | A size estimate, legible preview and a verified new file. The original stays selected until the user chooses otherwise. |
| “Can I close the laptop?” | Menu bar or tray → Transfers | Distinguish saved here, sending, verified online and needs attention. Allow a separate export before disconnecting. |
| “I changed my mind.” | Receipt → Put Back or Restore To | Show what still exists locally and remotely. Restore without overwriting. Explain exactly which copy remains. |

## Shared acceptance criteria

These requirements form part of both PRDs. They describe the target behavior. A milestone is complete only when its platform can demonstrate the relevant rows with fixtures. A platform-specific exception must be labeled in that app.

### Cleaning, finding and care

| ID | What the user can do | Acceptance example |
|---|---|---|
| C1 | Scan selected roots or a disk, cancel by category, switch ring, bars, bubbles, list or treemap, drill down, compare changes, filter by path/type/age/size and review together. Include downloads, installers, archives, captures, recordings, application data, protected system usage and bins. | A 2 GB recording that also matches age and size appears in all three lists but once in the proposal. Back restores the previous scope and scroll. Denied subtrees are unknown. A rescan calls a missing location “No longer seen” until deletion is proven. |
| C2 | Compare equal-size files by streaming digest and exact bytes. Lock a keeper, support oldest/newest or protected folder, preview, exclude or reassign. Separate likely photo, video and music matches. | Two hard links count once. Changing or filtering the keeper blocks removal of the last copy. Similarity uses oriented thumbnails, aspect and color, sampled video frames or local audio fingerprints plus duration. Show evidence and limits. Never mass-select near matches or auto-remove them. |
| C3 | Inspect closed-app and browser caches, cookies/history by profile, logs, temp, local mail downloads and device backups. Use narrow, standard or advanced scope. Schedules have dry run, exclusions, idle/power checks, threshold, next run and receipts. | Dirty browser profile, unsent mail, active app and unverified backup stay protected. Logins, history, offline media and attachments require separate choices. A manual review postpones a scheduled job. Changing a rule invalidates approval. Whole-bin emptying has its own confirmation. |
| C4 | Explain a file by drag, path or review. Show owner, evidence, generation command or owning tool, last modification, disk allocation, download cost and reversibility. Group Docker, IDEs, SDKs, package stores, projects, models, AI CLI tools, worktrees and conversations. | A dirty repo, missing lockfile, active build, shared dependency store or unknown context blocks a rebuild recommendation. For Docker, distinguish volumes, images, stopped containers and build cache. Preview exact targets and reconfirm tool-managed loss. Never remove a backing disk. Local history audit is opt-in, masks suspect strings, stores no matches, and exports only a reviewed sanitized copy. |
| C5 | Inspect installed size, data, running helpers, login entries, matching leftovers, updates by channel, reset, archive and uninstall. Offer explanations for resource use and targeted repair, browser tab management and privacy/security review. | Same-vendor install keeps shared state. Ambiguous paths default off, services defer to vendor. Browser companion needs opt-in and identifies unsaved work before closing any tab. Health checks have **Unknown**. A malware scanner requires its own maintained engine, updates, reviewable quarantine, restore and independent efficacy testing. |
| C6 | Glance at space trend, active transfers, memory, CPU, disk, network and optional supported battery/GPU/temperature/device data. Pin or inspect a process, snooze sustained pressure, open a widget, view history, export receipts, undo or restore. | A closed panel stops high-rate sampling. Unsupported sensors show unavailable. No process is killed automatically. A receipt separates skipped, failed, verified, recoverable, tool-managed and permanent items. An occupied path offers a numbered restore, with no overwrite. |
| F1 | Search names, local text, OCR, source, kind, date, size and remote metadata. View recent items, virtual collections and download-source groups in list or grid. Rename or organize in batches with preview. | “PDFs from WhatsApp last week” yields editable chips and a date range with local timezone. Changing the source updates results without a rescan. Support English and Hinglish fixtures, literal fallback and unknown origin. Revoking a folder removes derived text, thumbnails and hits. No content indexing on remote placeholders. |
| A1 | Run scoped local rules, watch new stable Downloads, ask an agent for a proposal, preview a CLI job as text or JSON, learn on resettable sample data and open relevant help. | Include explicit folder grants, a separate metadata choice, expiry, single-use approval, limits of 20 changes per review and an in-app cancel default. Revocation invalidates outstanding work. Reuse keeper, scope and revalidation checks. No agent can empty a bin or authorize permanent cleanup. |

**Inbox extension to C3.** Treat local downloaded attachments and remote inbox changes as separate tools. Support account-by-account authorization, sender/age/size grouping, samples and individual exclusions. Archive by default, support restore while retained, show unsubscribe destination before handing it off, never follow links or send requests during scan. Remote trash requires explicit per-account consent. A provider without supported permissions gets a mail-app handoff. The byte count for remote mail never contributes to device savings.

### Quick Actions and offline utilities

| ID | Target catalog for each desktop | How to demonstrate it |
|---|---|---|
| U1 | Select, drag or invoke a remappable shortcut. Contexts for image, PDF, video, audio, general files and an empty selection. App, folder and mixed groups specialize general files. Six stable actions by default, up to eight plus a searchable alternative, pinned favorites and recent recipes. | A click and keyboard route reach every action without dragging or granting global input permission. Center cancels. The same command opened from search, the wheel or an OS action produces the same review. A mixed selection shows shared operations and explains incompatible files. |
| U2 | Images. Convert JPEG, PNG, WebP and supported HEIC, resize, rotate, crop with aspect presets, compress to a byte ceiling, make collages, remove or replace backgrounds, add shadows, annotate, watermark, remove metadata, copy OCR text, read QR, detect faces and personal text for redaction. | A rotated image stays upright. Warn before flattening transparency or dropping animation or color data. A 500 KB request either reopens below 500,000 bytes at accepted quality or reports failure. Permanently rasterize chosen masks in a separate export, remove hidden layers, metadata and thumbnails, run OCR again and require manual review. Never promise perfect detection. |
| U3 | PDFs and documents. Images to PDF, PDF to images/text, merge, split, pick, rotate, reorder or delete pages, compress, number, watermark, two-up print, A4 normalization, OCR layer, draw a signature, fill fields, add dates/checks, apply password protection, export an unlocked copy with valid credentials, local Office/text/web-to-PDF and supported editable exports. | Reopen and count pages after reorder. Preserve the input, disclose layout loss, annotation flattening and signature invalidation. A drawing is a visual mark. Unsupported protected data stays untouched. Warn if a file converter needs installed Office software. Disable network loads and macros. |
| U4 | Video and audio. Batch remux/transcode, clip, split, reorder and join, speed from 0.5× to 2×, fit to size. Video also supports crop, frame export, GIF, mute, extract audio and local proxies. Cover MP4/MOV and supported codecs, WAV/M4A/AIFF/FLAC as available. | Probe local capability first. Account for audio and container overhead. Show estimate and check actual size. Verify duration, seekability and A/V sync on a test clip. Cancellation leaves the source intact. Warn on HDR, caption or multitrack loss. |
| U5 | File shelf, always-on-top stack, preview, drag out, copy name/path, safe terminal handoff, duplicate, copy/move to favorites, batch rename with numbering, ZIP, file details, nearby share, encrypted share, folder organization, app removal, verify, pin, offload and restore. | Shelf references survive rename or offer relink. Files stay in place until a deliberate action. Show the destination including account. Undo only the exact unmodified output. Share links disclose audience and revocation limits. A terminal action opens the folder without interpreting the filename as a command. |
| U6 | Form and print recipes. ID front/back on A4, deskew and remove shadows, form portrait, signature, passport photo and print sheet. Create QR codes for link/text, Wi-Fi and UPI, plus an editable GST invoice with tax breakdown and optional QR. | Include editable examples of 200×230 under 50 KB, 140×60 under 20 KB, 35×45 mm at 300 dpi and eight photos on a 4×6 inch sheet. Print at actual size. Validate QR by decoding locally, preview recipient and amount and never start a payment. No credential history. Templates need regional review before publication. |
| U7 | Starter. Opt-in searchable clipboard by kind, stars, expiry, pause, paste queue, screenshots by region/window/display, color sampling, focus dimming, timed awake, cleaning screen, theme, window overview, lock, mute, emoji and compact media controls. | Skip known sensitive clipboard formats and excluded apps. Clear on lock by default, no history sync. Paste only after explicit input. Give every overlay Escape, timeout and a visible exit. Respect system power, sleep, heat, login and secure desktop restrictions. Media metadata and licensed captions only where the OS permits. |

**Tool contract.** A command declares accepted types, count, installed capabilities, read scope, network use, temporary-space bound, effects, confirmation and recovery. Validate content and size independently of extension. A queued job freezes source identities, ordered inputs, options and destination. Use a restricted local worker with limits on bytes, pixels, pages and time. Stage beside the intended output, reopen, check format-specific invariants, publish exclusively with a collision-safe name and persist a receipt. A partial batch lists successes individually. No output is counted as reclaimed space. A second explicit review handles the original. On cloud-only input show the download and scratch requirement before fetching. Save a local derivative by default. Uploading it is a separate choice.

## Storage expansion specification

### D1 · Pick a source and a destination

1. **Choose the disk.** For each local volume record stable identity, usable free bytes, recent growth, exclusions and scan coverage. Allow a user target. Suggested target for a startup disk is 10% of usable capacity, clamped to 15–50 GB. Prioritize a user-selected disk, then the largest proportional shortfall. Use separate budgets on external disks. Never add provider quotas to physical capacity.
2. **Separate the operations.** A clean cached download can release local blocks while keeping its provider object. A local file can be copied, verified and optionally retired. A temporary cache can be rebuilt. An irreversible provider delete has its own cloud-space review. Estimate each result independently.
3. **Choose files.** Start with local ordinary media and finished archives at least 100 MB, unchanged for 90 days. Prefer reliable last-use evidence and label date uncertainty. Group by parent and project. Exclude open or dirty files, pins, active projects, links, hydration stubs, vaults, key material, managed/synced folders, sparse VM disks, mail databases, protected libraries and keeper conflicts. Check outliers manually. Deduplicate by physical identity and avoid summing uncertain shared blocks.
4. **Choose accounts.** Enforce user policy and account ownership first. A personal file must never default into an employer tenant. Require permitted destination, fresh quota, write and independent readback, file limits and compatible naming. Subtract reservations for queued jobs and leave the larger of 1 GB or 10% of the proposed upload. Never pool two accounts for one file. Treat unknown quota as unknown. For equally allowed options, prefer a user-pinned account, a verified existing revision, recently successful service, estimated transfer time, then remaining capacity and stable ID. Show the strongest two reasons and why the next alternative lost.
5. **Plan and explain.** Within one disk, prioritize clean evictions, then ranked cold groups until the target is met. Recalculate after each checkbox. Include upload and verification traffic, local scratch and time on the current connection. Offer an SSD for active or offline work, **Keep here**, **Never suggest**, **Change drive** and **Check again**. A shortfall stays visible. Recheck both ends and approval scope at commit.

**Worked fixture, decimal units.** A 256 GB disk has 9 GB free. The user wants 30 GB free. Releasing 5 GB of clean downloaded blocks leaves an estimated 16 GB gap. An 18 GB completed export can move. A 12 GB account fails, a work account is excluded by policy, and a personal account with 50 GB free and 4 GB queued passes because 46 GB covers 18 GB plus 1.8 GB reserve. A fresh upload and full readback cost about 36 GB of traffic. The plan shows 14 GB estimated free after eviction, 18 GB pending in the bin, and at most 32 GB estimated free after bin release. If the file changed, the plan falls back to 14 GB. Never empty the bin to meet a target. Remeasure each time.

### D2 · Keep a verified copy across failures

| Durable state | Persist before advancing | Restart or error behavior |
|---|---|---|
| Reviewed | Job and item IDs, stable source and parent identity, size, modification stamp, desired account, destination, exclusion policy and consent revision | Revalidate identity, write eligibility, free space and account. An edited selection requires another review. |
| Uploading | Unique remote staging path or reserved ID, provider session reference in protected storage, acknowledged offset, content digest and retry time | Query authoritative ranges. If a session expired, reconcile by ID first. Restart safely if the provider lacks resume. Never interpret a timeout as proof of failure. |
| Uploaded, checking | Object ID, immutable revision when available, size and source digest | Reopen through an independent provider connection, stream and compare full content, recheck revision and local identity. A mismatch holds the original and marks any remote residue. |
| Verified | Durable receipt, tested route to reopen and plan to retain or retire source | Default to keeping it. A move needs explicit consent bound to these exact bytes and destination. Cancellation after upload retains the source and reports the copy. |
| Retiring local copy | Intended native recovery location, link or placeholder identity and operation ID written before each side effect | Reconcile original, bin, link and remote version. Resolve uncertainty with **Keep both** or **Save As**. Never replay a deletion blindly. |
| Complete or needs review | Per-file result, space observation, current restore route, conflict copies and outstanding work | Restore to an empty or numbered target and verify. After a bin is emptied offer restore from a still-available verified copy. Never remove the cloud object as a side effect of Put Back. |

A drive save needs a separate durable write journal. Acknowledge a completed local save only after its staged data and recovery metadata are durable. Show **Saved here**, **Waiting for connection**, **Uploading**, **Checking**, **Verified online**, **Conflict** or **Action needed**. A rejected save must be reported to the editor. Export a complete dirty file even if credentials lapse. Do not expose a partial or sparse cache as a complete recovery copy.

Retry transport errors with bounded backoff and jitter, honor server retry instructions, stop on deliberate eject and suspend on metered policy. Require sign-in after a failed credential refresh. Stop automatic writes on quota, permission or revision failures. Keep both versions on conflict. Block destructive account removal, cache reset and driver migration while unsent writes remain. Resume one worker per account and operation. Persist intent over sleep, upgrade and restart. Disabling a failing adapter stops new work and leaves readback, recovery and local export available.

### D3 · Keep cloud storage usable

- **Browse.** One Floppy root and one namespace per account when the backend supports it. Cache directory metadata by immutable identity. Share concurrent requests and fetch pages lazily. Show stale data with an age, purge unauthorized metadata on revocation and never infer deletion from an incomplete listing. Search indexes names only by explicit choice.
- **Open.** Cache ranges by account, object, revision and offset. Start with 1 MiB windows and bounded adjacent reads. Sample head and tail only for media after an open. Cancel obsolete prefetches on seek. Verify range responses. If a server returns the full object, offer a complete download after checking space. A changed version invalidates clean chunks, never dirty edits.
- **Offline.** Distinguish online-only, partial cache, fully pinned version, local edits pending and conflict. A pin is complete only after a full integrity check. Budget clean cache, pins and unsent edits separately. Evict clean unpinned ranges by last use. Protect a local write reserve. When it runs out, fail new writes clearly and preserve existing edits.
- **Cloud cleanup.** Inventory large objects and redundant downloads using metadata first. Verify suspected duplicates before any remote review. **Remove download** affects local bytes, **Move to provider trash** affects connected devices and **Delete permanently** requires a separate operation. Use the provider’s supported controls for iCloud and third-party sync roots. Shared files need ownership and impact information. Explain when quota will not return to this user.
- **Recovery.** Keep a reconnectable record independent of display name, hard-coded drive letter and UI process. Never take over another application’s sync root. Support account add, rename, reauthorization and removal with no unrelated session interruption where possible. Otherwise schedule a controlled remount after writeback with an explicit impact preview.

### Provider qualification

| Provider family | First adapter test and fallback |
|---|---|
| [Google Drive](https://developers.google.com/workspace/drive/api/guides/manage-uploads) | Resume by server-confirmed offset and reconcile an uncertain create with a [pre-generated ID](https://developers.google.com/workspace/drive/api/guides/create-file) where supported. Test shared folders, native documents and revoked grants. Native documents need explicit export. |
| [OneDrive](https://learn.microsoft.com/en-us/graph/api/driveitem-createuploadsession) | Persist expiration and query missing ranges. Exercise conflict policies and tenant denial. Protect session URLs like tokens. |
| [Dropbox](https://developers.dropbox.com/en-us/error-handling-guide) | Exercise namespace contention, throttling, revision conflict and retry delay. Use supported session APIs and verify after commit. |
| [Box](https://developer.box.com/reference/chunked-uploads-resources) | Verify part/session expiry and delayed commit. Disclose Floppy’s [Box token exchange service](../BoxService/README.md) separately from file transport. |
| [Nextcloud](https://docs.nextcloud.com/server/stable/developer_manual/client_apis/WebDAV/chunking.html) and other WebDAV servers | Probe chunk assembly, independent reads, conditional changes, range behavior, quota and provider trash. Generic WebDAV gets only proven capabilities. Missing safe write behavior means copy-only or read-only. |
| [pCloud and Drime](https://macblaze.space/connect) | New integrations requested from the competitor comparison. Validate official SDK/API access, auth, regional endpoints, terms, quota, range reads, revision handling and recovery on disposable accounts. Do not promise dates or infer these capabilities from another app. |
| Direct destinations and sync folders | Preserve platform-specific existing adapters. A local sync path proves local staging only. Never treat it as remote verification. Local, direct, mounted and vault destinations keep different labels. |

### Common release tests

Use generated files with known content, a repeatable provider simulator and then disposable hosted accounts. Measure cold and warm results separately on named hardware. Proposed targets below are release criteria, never measurements of the competitors.

| Test | Pass condition |
|---|---|
| R1 · 100k local entries, 10k remote siblings, 100 simultaneous metadata requests | First useful local result within 2 seconds p95 on reference SSD. Warm listing within 150 ms p95. One provider request per needed page per revision. A cold delay shows progress within 300 ms and cancel works within 1 second. No content requests during browse-only test. |
| R2 · 20 GB video, 100 random seeks, server with and without range support | On a 100 Mbps, 40 ms RTT fixture with a compatible 8 Mbps clip, first frame under 3 seconds and seek under 2 seconds p95. Initial playback reads under 32 MiB. Full-response fallback requests consent. Report bytes on wire and disk separately. |
| R3 · Offline start, loss during save, sleep, helper kill, UI crash, reboot at every transition | Run 100 injected interruptions per state per adapter plus real power-cycle drills on test hardware. Zero lost acknowledged writes, incorrect digests, silent overwrites, duplicate commits or repeated source retirement. Every job either completes or offers a precise recovery action. |
| R4 · Auth revoked, quota exhausted, 429, 5xx, competing edits, disk full, eject while busy | No retry storm. No automatic switch of destination. Changed files survive. Verified dirty export works offline. No background remount after explicit eject. After connectivity stabilizes, eligible jobs resume within 30 seconds p95, excluding server backoff. |
| R5 · 72-hour soak and staged beta | Include account add/remove, 20 network changes, 20 sleep cycles, long edits and upgrade/rollback. Zero data-integrity incidents. Halt new placements after one confirmed incident. Target at least 99.95% crash-free sessions over 10,000 consenting beta sessions before broad release. Publish denominator and limitations. |
| R6 · Usability and accessibility | At least 10 of 12 first-time participants per platform select the right disk and account, predict offline access, explain the bin and restore the file without help. Repeat keyboard-only with assistive technology. Any participant unintentionally deleting the only copy blocks release. |

### Commercial validation

Test a free foundation of scan, explanations, existing manual workflows, recovery and export. Trial the new placement planner, native integration, batch tools and advanced automation after the first usable preview. Compare **$19 one platform, two devices** with **$29 mixed platform, three devices** as one-time offers including a year of feature updates. These are hypotheses. Provider storage is separate. Do not configure billing, alter existing access or claim perpetual service until entitlements and support costs are approved.

Give the trial a sample folder and one complete real move and restore. Offer purchase only after a confirmed outcome. Show seat transfer and offline grace. Expiry must leave existing files, in-progress writes, exports, keys, receipts, unmount and restores usable. Never put a purchase screen inside incident recovery.

Evaluate the two platforms separately. Start with moderated sessions, then a consented beta and a pre-sized offer test. Track first verified reopen per eligible trial, restored test file per completed move, week-four repeat use, purchase per activated trial, refund rate and support contacts per 100 activations. Proposed targets are 60% verified reopen, 10% purchase within 14 days, below 5% refunds and no unresolved integrity failures. Use local counters or consented aggregate events. Never export paths, filenames, content, queries, OCR text, account identifiers or clipboard data. With insufficient evidence, report uncertainty and extend the test.

