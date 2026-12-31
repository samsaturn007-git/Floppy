# Floppy for Windows x64 · Preview 5

**1.1.0-preview.5 · 31 December 2026 · Unsigned development build**

The [Windows PRD](PRD-Windows.md#delivery-milestones) remains open. The local Windows build is suitable for disposable test data. The desktop runtime, WinFsp driver and Cloud Files callbacks have not been exercised on a Windows PC for this build. No release was published, no live account was connected and no payment or production activation service was enabled.

The [user guide](../Windows/README.md) explains the controls and recovery precautions. The [build guide](../Windows/BUILD.md) covers reproduction, signing and the test commands. The [previous record](Windows-Implementation.md) retains Preview 4 results for comparison.

## Changes and release decisions

| Milestone | Preview 5 implementation | Remaining acceptance work |
|---|---|---|
| W0 · Windows build | The [build](../Windows/package.sh) includes a separate x64 Cloud Files broker. [Verification](../Windows/verify.py) checks the installer's embedded ZIP, executable architecture, broker imports, native module, app, fonts, notices, source inputs and checksums. | Exercise the signed installer and portable package on physical Windows 10 and 11 x64 desktops. |
| W1 · Local storage | Compact navigation, a single-column small-window layout, keyboard focus and contrast refinements. [Keeper reconciliation](../Windows/app/search-index.js) requires the same volume, file identity and content digest to follow a rename. Missing and ambiguous matches stay unresolved. | Validate disk removal, remapped letters, hard links, NTFS, exFAT, BitLocker, redirected folders, Recycle Bin retention, restart, Narrator and DPI scaling. |
| W2 · Transfers | [Upload recovery](../Windows/app/uploads.js) rechecks uncertain direct commits without repeating the create. Expired resumable sessions use bounded retries, backoff and account binding. Verification checks remote revision and full readback before writing a receipt. | Real expiry, lost replies, grant revocation, conflicts, provider limits, sleep, power cuts and recovery latency. Ambiguous or changed copies can still need intervention. |
| W3 · Planner | [Account access](../Windows/app/access.js) queues direct operations, pauses a clean shared mount and attempts reconnection. Pending saves prevent switching. Managed-account signals override a personal preference. Duplicate known subjects are refused. | One credential configuration and one combined drive still serialize unrelated accounts. Drive-letter changes require a clean eject. Some providers return unknown ownership. Verify tenant signals, quotas and live grants. |
| W4 · Native drive | An opt-in [Cloud Files broker](../Windows/native/CloudRoot.cpp) and [app controller](../Windows/app/cloud-root.js) implement a fixed-NTFS root, revision-bound placeholders, 1 MiB callback chunks, cancellation, pinning, change notifications, limited preview reads, provider status, progress and shell refreshes. Clean release checks the remote revision and uses an exclusive handle. [Browsing](../Windows/pages.go) returns 100 rows at a time. | See the route limitations below. Qualify both drivers under Explorer, Search, Office, media readers and antivirus. Confirm actual badges, preview traffic, offline behavior and failure recovery. |
| W5 · Search and shell | Opt-in persistent OCR and source search stores authenticated encrypted text with a user-protected key. Local paths and identities remain in the database. The [Explorer command](../Windows/native/ExplorerCommand.cpp) filters non-filesystem selections and supplies the installed app icon. The [packaging script](../Windows/native/explorer.ps1) checks publisher identity and timestamps. | Windows 11 MSIX signing, registration, shell invocation and removal need the Windows SDK and trusted publisher. Test assistive technology, protected profiles and managed policy. |
| W6 · Studio | Standalone split-by-page and range exports, edge-based subject separation, [structured Office conversion](../Windows/app/office.js), five additional script fonts, GST and service drafts, receipts, estimates and additional [media formats](../Windows/app/media.js). | Segmentation uses edge colors and gradients. Complex images need visual checks. Office output approximates structure and omits advanced layout and charts. Verify shaping, printing, invoice conventions, HEIC and device codecs on Windows. |
| W7 · PC care | More application and browser profiles, package directory inventory, extra project and cache measurements, Windows startup delay reports, SFC verification and DISM component scans. | Test real Windows diagnostics, missing event access, elevation refusal, locked caches and vendor workflows. Inventory alone never authorizes removal. |
| W8 · Privacy | Individual clipboard and queue removal, additional text filters, IMAP header paging up to 1,000 messages, profile metadata and Windows privacy settings links. | Test consented mailboxes, browser integrations, secure desktop, display changes, lock, sleep, Windows clipboard history and user switching. |
| W9 · Release | Publisher and timestamp checks, an [optional signed device lease client](../Windows/app/activation.js), a [provider exercise](../Windows/tests/provider.js), [packaged broker exercise](../Windows/tests/cloud-root-win.js) and [72-hour process and read monitor](../Windows/tests/soak.ps1). | No certificate, commercial approval or production endpoint was available. Billing and activation are off. Signed installation, update, downgrade, removal, a real soak and consented beta remain unqualified. |

## Native route limits

WinFsp remains the normal mounted drive. Native mode pauses the combined drive and maps selected, nonempty files from one verified connection into a separate flat folder. A previously verified upload can be mapped after fresh remote readback and a revision check. Its receipt is retained, and the created placeholder is reopened by identity. Existing shortcuts keep their WinFsp targets.

The trial does not mirror a whole tree or upload local edits automatically. Export edited versions separately before switching back or disconnecting an account. Rollback disconnects the broker and retains the folder, its registration, pins and local changes. Reopen it with the original connection. A new account ID cannot adopt old placeholders. Never delete the data directory to resolve a drive problem.

A paged backend can stop after the first 101 entries. Continuations currently replay and check the prefix. An adapter without paged listing can still load a full directory. The preview does not guarantee one network request per page. The background preview policy filters known host processes and cannot prevent every third-party read.

## Validation on the macOS arm64 build host

| Check | Observed result |
|---|---|
| Node and Electron | 84 Node tests passed with zero skips. First launch, OCR search after a rescan, PDF order, cloud paging forward and back, seven workspaces at 1280×800, 820×610 and 520×560, and desktop workflows including relaunch passed. [New cases](../Windows/tests/preview5.test.js) include interrupted uploads, grant changes, dirty placeholders, stale revisions and migration refusal. |
| Forced exits | 1,200 child-process terminations across six checkpoints and two simulated adapters, 100 repetitions per case. The [restart fixture](../Windows/tests/restart.js) checks the original, object count, digest and recovery state. |
| Helper and DAV | Archive, OAuth, browse, save and range tests passed. [Loopback HTTPS](../Windows/tests/dav.py) exercised WebDAV and Nextcloud modes with the real helper. Metadata fetched zero bodies. Wrong subjects, stale versions, ignored ranges, conflicting ETags, changed versions during reads and weak ETags were rejected. |
| Local and remote scale | 100,000 local files, first 32 entries at 1.12 ms p95 over 20 trials, full enumeration in 352.17 ms. For 10,000 synthetic remote siblings, 100 concurrent reads at 77.04 ms p95, warm listing at 2.79 ms p95, one list and zero content requests. |
| Random access and playback | 100 random 1 MiB reads from a virtual 20 GB object at 132.04 ms p95. A separate simulated 8 Mbps MP4 decoded first frame in 182.82 ms using 1,536,945 payload bytes. All 100 seeks matched at 265.57 ms p95. HTTP responses used 221,108,344 bytes including headers. The generated video occupied 95,518 bytes. These are loopback fixtures without a Windows driver. |
| Media and recovery | The [synthetic codec matrix](../Windows/tests/codec-matrix.js) passed MP3, Ogg Opus, Opus, H.264, HEVC and AV1. Swift and Node recovered three vault entries and three encrypted shares in each direction. |
| Build inputs | LLVM MinGW cross-compiled the broker, SDK probe and Explorer DLL. The DLL exported both COM entry points. Eleven PowerShell scripts parsed. npm audit reported zero known vulnerabilities. Requiring signing with no credentials failed as expected. |

## Verified local artifacts

The [manifest](../dist/Windows/SHA256SUMS) covers these three local artifacts. The installer contains the exact portable archive. The [checkpoint drill](../Windows/test-release.py) seeded two partial downloads with Preview 4, resumed one in Preview 5 and the other in Preview 4, then reopened both receipts after simulated removal. The extracted Preview 5 application and tests passed all 84 Node tests with no skips. This used the macOS helper and a simulated provider. Windows Setup itself was not run.

| Local artifact | SHA-256 |
|---|---|
| [Floppy-Windows-x64.zip](../dist/Windows/Floppy-Windows-x64.zip) | `dd5dae4023cc1d90a382eb3ea13943f4f2d8e16a184d739558e8fc2749c51ba8` |
| [Floppy-Setup-x64.exe](../dist/Windows/Floppy-Setup-x64.exe) | `38a0574132fe1e9b3c805571ca33487ca810f90fec123c3f6b6bec4493b979dd` |
| [Floppy-Windows-Source.zip](../dist/Windows/Floppy-Windows-Source.zip) | `aa9c9cbcff37503e80e00c0c57bda32b43a00945795b1a0fadda4696988b321e` |

## Provider and release gates

- Google Drive needs live transfer and recovery testing plus desktop OAuth approval. Validate OneDrive Personal and Business separately, including a changed tenant and a revoked grant.
- Dropbox and Box require hosted commit, retry and recovery drills. Nextcloud and WebDAV need real server, authentication and quota combinations. A simulated server cannot establish compatibility.
- pCloud and Drime are experimental Direct Cloud adapters. They are excluded from automatic placement and mounting. A verified local alias confirms only the local transfer path.
- Run the [common R1–R6 checks](ProductResearch.md#common-release-tests) on the actual signed candidate. Include live driver measurements, fault injection, network transitions, sleep, long edits, update recovery, the full 72-hour run and first-time accessibility testing. No consenting beta sessions were counted for this preview.
