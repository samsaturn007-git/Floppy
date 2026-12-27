# Floppy for Mac · storage and Finder milestones

**Floppy 1.4.0 (build 35)** targets Apple silicon and Intel on macOS 26.2 or later. This comparison covers the Mac app. Windows, storefronts, payments and licensing are separate work.

## What changed in build 35

- **Scan This Mac** combines disk measurement with a broader home-folder review. Launch choices, duplicate minimums, tagged screen captures, filterable review and a hidden-selection check are in the [Mac guide](Mac.md#review-and-recovery).
- **Free-space history** includes minute readings, an interactive chart, four weeks of recorded cleanup and an optional reminder with snooze.
- **App caches and Developer** include additional browsers and tools. Manual and scheduled permanent deletion require explicit choices. Personal file review still uses Trash.
- **Practice and support** include sample app removal, cache cleanup and Trash, a [browser demo](https://samsaturn007-git.github.io/demo.html), [searchable guides](https://samsaturn007-git.github.io/guides.html) and [read-only MCP worker](../GuideService/README.md). The demo and guides are on GitHub Pages. The optional guide worker is available to self-host.
- **Agents** adds optional type, date and duplicate metadata and reviewed groups of up to 20 Trash proposals. See [permissions](Mac.md#optional-local-agent-interface).

### Local verification for build 35

The Mac workflow tests used temporary files and disposable cleanup targets. They covered broad and personal scans, exclusions, duplicate protection, stale cache rollback, opt-in permanent cleanup, schedules, Put Back and weekly totals. The layout suite rendered 190 window configurations and checked 136 panels in light and dark mode.

The offline browser tests exercised the demo at 1260 and 375 pixels wide, including mixed selections, protected files, sample permanent deletion and recovery. The read-only service returned all 21 guides. Claude Code connected locally. Codex discovered eight tools, read the guides and requested two Trash approvals without moving either file. These checks used isolated client settings. See [how to repeat them](Mac.md#check-the-demo-guides-and-assistant).

## What changed in build 34

- **Overview → Free Up Space → Scan My Files** checks six personal folders together. Choose a folder to narrow the search. Review categories are ranked by size. The summary counts duplicate extras and overlapping categories once. Direct **Review Files** starts with nothing selected. A link to Recently Deleted appears when Floppy can verify items in Trash.
- **Cloud Drive** adds a named favorite in Finder and an alias on the Desktop. Both point to the mounted volume. The accounts menu can set the default folder and copy its Finder path. A failed mount or storage helper restart now schedules another attempt without waiting for a network change. Eject stops automatic remounting. See [recovery and Finder shortcuts](CloudDrive.md#connection-recovery).

## Implementation status

| Milestone | Implemented | Further checks |
|---|---|---|
| 1 · Finder | Shared listings, reusable pages, asynchronous capacity requests, bounded waits and Google folder preloading two levels ahead and an in-app Folder Speed check | Measure Finder rendering and memory pressure on larger accounts. Exercise Spotlight, Quick Look, sleep, wake and Wi-Fi changes. A previously reported crash remains unreproduced. |
| 2 · Cleanup | First-run choices, scan and comparison progress, exclusions, six review categories, combined review with oldest or newest duplicate protection, capture gallery, file review and Put Back | Check the first run with restricted permissions and an upgrade from an older installation on a separate Mac. |
| 3 · Storage tools | Interactive cache chart, per-app storage, launch-agent review, browser and tool caches, idle npm projects, folder comparisons and System Data | Check additional managed installations and shared app data on a managed Mac. |
| 4 · Daily use | Menu bar, floating widget, local free-space history, alerts, optional scheduled cleanup, cancellation and restore | Observe real sleep and wake cycles, disk changes and long-running schedules. |
| 5 · Finish | Chart selector, sample cleanup, sound and motion preferences, offline guides, desktop exports and universal packaging | Verify VoiceOver navigation and contrast by hand, install the MCP bundle in Claude Desktop and test on Intel hardware. Developer ID signing and notarization remain release steps. |

## Google Drive performance

[Earlier live account results](CloudDrive.md#read-only-live-account-check) cover eight nested folders after a two-second pause at the account root. Seven opened in under 100 ms. Median first listing time was **2.45 ms** and the slowest took **140.49 ms**. Forty repeats had a median of **0.06 ms** and a 95th percentile of **0.24 ms**. The separate read-only mount ejected with zero queued writes.

On installed build 33, navigating immediately at mount time gave **5 of 8** first nested listings under 100 ms. The slowest took **586 ms**. The in-app check on the same folders after loading gave **8 of 8** under 100 ms, both before and after a manual Finder check. See the [installed build results](CloudDrive.md#installed-build-33-on-december-28).

The optimization reads folder metadata. It covers a limited number of visible folders per level and shares requests with Finder. A fast click, cold mount or expired folder can still require a network round trip. [Measurements and limits](CloudDrive.md#finder-browsing) explain how to reproduce the checks and disable preloading. These observations exclude Finder painting, previews, actual file downloads and account-wide scans.

## TrashMac feature comparison

Rechecked December 28, 2026 against TrashMac 1.1.0 using the [home page and FAQ](https://trashmac.com/), [sample demo](https://trashmac.com/demo/), [comparison](https://trashmac.com/compare/), [pricing](https://trashmac.com/pricing/), [privacy terms](https://trashmac.com/privacy/) and [feature tour](https://trashmac.com/features/), [cleanup workflow](https://trashmac.com/how-it-works/), [1.1 release notes](https://trashmac.com/changelog/), [guides](https://trashmac.com/guides/) and [desktop integration](https://trashmac.com/mcp-server/). The comparison uses published descriptions. It does not establish identical results on the same disk. See [Floppy’s cleanup instructions](Mac.md#review-and-recovery) for controls and recovery steps.

| Workflow | TrashMac 1.1 | Where to find it in Floppy | Floppy behavior and differences |
|---|---|---|---|
| Initial scan and permissions | Choose a folder or scan the Mac. With Full Disk Access, launch scans include background duplicate checks. | First launch and Settings → Files | Full Disk Access is optional. Choose disk measurement, a launch folder scan and background local comparison independently. Scan My Files combines local Downloads, Desktop, Documents, Movies, Pictures and Music. Scan This Mac measures disk usage and reviews visible home files. Content checks are limited to the chosen scope. System and other user files stay outside home review. |
| Disk breakdown and folder exploration | Ring and bar charts, capacity versus scanned files, file type and folder comparisons and drill-down. | Overview → Disk usage and Space Map | Ring or bars, APFS coverage, drill-down, folder and file type comparisons, paths and Finder reveal. Unmeasured bytes can include restricted locations. |
| Large files, downloads and installers | Large files start at 100 MB. Old downloads use 90 days. Installers have a separate list. | Free Up Space → Categories | Files from 100 MB, Downloads unmodified for 90 days, and installer images or packages. Categories can overlap. |
| Screenshots and recordings | Separate categories for stills and videos, a screenshot gallery and Quick Look. | Free Up Space → Screenshots or Screen recordings | List, gallery and Space for Quick Look. Common names and macOS capture tags. Untagged, renamed items may require All Files. |
| Exact duplicates | Compares contents starting at 1 MB. Shows paths and keeps at least one copy. | Free Up Space → Duplicates | Size grouping, content hashes and byte comparison. Choose all nonempty files or a 1, 10 or 100 MB minimum. Retains one unchanged copy per known group even when filters hide it. |
| File review and protection | Filter and review choices together. Locks protected items, rechecks changes and can preselect extras. | Review Together → Review Files or Review Trash | A ranked list shows the largest categories. Direct Review Files starts unchecked. Combine categories without counting a file twice. Inspect paths and selections. Rechecks changes, key files, libraries, links, sync locations and vault protection. Exclusions apply to scans, disk measurement and cache review. |
| App breakdown and uninstall | App cache chart and related data, including containers and launch agents. Name-only matches start unchecked. Apple apps are locked. | Applications → Measure Data and Uninstall & Review Data | Hover for cache contribution, select paths, inspect support files, preferences, containers and matching user launch agents. Name-only and launch-agent matches start unchecked. Apple apps and detected managed apps are protected. |
| App and browser caches | Recognized caches for closed apps, with three risk levels. High-risk extras start unchecked. | Applications → Compare Caches or Free Up Space → App caches | Explore the chart by folder. Filter available items and review closed apps and recognized browser cache directories. Browser profiles stay in place. Conservative requires 30 idle days, Standard seven. Advanced can include recent caches. Nothing starts selected. |
| Developer caches and idle dependencies | Tool caches and node_modules from projects idle for 30 days. Developer junk bypasses Trash. | Caches & System Data → Developer | Selected npm, Homebrew, pip, Go, Yarn, Xcode, SwiftPM, CocoaPods, Cargo and uv paths. Advanced can move verified node_modules for local npm projects idle 30 days. Requires a matching v2 or v3 lockfile. Other package managers and workspaces are skipped or view-only. |
| System Data | Read-only breakdown of backups, simulators and other large system data. | Caches & System Data → System Data | Read-only estimates for backups, simulators, archives, device support, media caches and other Library folders. |
| Scheduled cleanup | Optional paid auto-clean weekly or daily below 20 GB. Checks the license online for each run. | Automations → Cache cleanup | Off by default. Weekly or daily below 20 GB while Floppy is open. Select tool caches, individual app cache paths and npm projects. Rechecks activity, exclusions, installation or project identity and recent changes. The latest 20 summaries are local. |
| Trash, permanent deletion and recovery | Personal files go to Trash. Use Finder to restore them. Emptying all Trash requires separate confirmation. | Recently Deleted → Show Trash, Put Back or Empty Trash | Manual and scheduled cache and dependency cleanups default to Trash. Each has an optional permanent mode with explicit confirmation. Put Back only applies to Trash moves. Permanent emptying is a separate confirmation covering all Finder Trash, including other apps and connected disks. |
| Space monitoring | An hour of readings in the menu bar, a floating widget, optional weekly reminders and four weeks of activity. | Overview, menu bar and Settings → Desktop | Minute readings for one hour, hourly readings for 30 days and four weeks of cleanup activity. Optional weekly reminders, floating widget, low-space alerts, reduced motion and sounds. |
| Practice and help | Browser-based practice, public guides, sample app removal, cache and Trash interactions. | Free Up Space → Try Sample Cleanup and built-in guides | Resettable app and browser simulations with 21 guides. No personal files are touched by the simulation. |
| Desktop helpers | Claude Desktop extension and other MCP setups. Scan and list for free. Approved file moves require a separate purchase. | Agents → Desktop plugin | Local MCP tools, Codex export, portable ZIP and Claude Desktop MCP bundle. Two guide tools require no scan. Six file tools use scoped grants, optional filenames and cleanup details. Review up to 20 Trash proposals in Floppy. The separate public guide worker is available as source. |

### Other differences

| Area | TrashMac | Floppy for Mac |
|---|---|---|
| Scan and cleanup access | Free scanning and preview. Cleanup requires an online check and a paid plan for one Mac. The site lists $5.99 yearly or $9.99 lifetime and $4.99 separately for local MCP cleanup. Account includes checkout and license recovery. | Local cleanup works offline without a purchase, account or payment flow. The optional cloud features use each provider’s access and quota. |
| Platform and distribution | macOS 13+, separate Intel and Apple silicon downloads. The changelog reports notarization. | macOS 26.2+, universal binary. This release is ad hoc signed. |
| Data and reporting | Describes an in-memory scan, online license checks, action reporting and optional Clarity analytics. MCP output is available to the connected AI service. | Scans run locally. The journal keeps operation records, scan summaries, settings and approved locations. Optional Spotlight stores cloud names. Agent grants can expose metadata to a connected client. |
| Learning and support | Interactive browser demo, sample caches, sample Trash, mascot, public web guides and a support form for the user’s mail app. | App and browser demos, interactive bird, offline guides, web search, support email draft and GitHub issues. |
| Assistant access | Standalone Claude Desktop extension, Node-based local setup for other hosts, a published 20-item limit for moves and a separate hosted guides service. | Bundled local agent with per-folder permissions, in-app approvals, a Claude bundle and Codex export. Self-hostable read-only guides service. The local file tools require Floppy for grants and approvals. |
| Other storage tools | The reviewed pages focus on local analysis, cleanup and recovery. | Also offers a multi-account Finder volume, verified offloading with shortcuts, offline snapshots, copy and restore, vaults, sharing, rules and cloud workspaces. |

The comparison is based on the published product descriptions and Floppy’s implementation. TrashMac’s installer and checkout were not exercised. No same-disk comparison of speed or recovered bytes was performed.

## Reproduction and release checks

### Build 35 checks

- Run the Mac flow and layout checks below. New fixtures use temporary folders for broad scans, changed cache contents, permanent cleanup, reminder timing, restored items and agent batch approvals.
- Run `Scripts/export-guides.sh --check` and `node GuideService/test.mjs` for catalog consistency and worker checks. With Chrome and playwright-core installed, `node Scripts/test-demo.cjs` checks sample selection, protected rows, cancel, restore, empty, reset and guide search at desktop and phone widths.

### Build 34 checks

- A disposable Finder volume recovered after its helper was killed during a queued 131,077-byte save. The source was unavailable for the first retry. Once it returned, the timer remounted the volume without a network event, the queue drained and the bytes matched. Eject through Floppy and a simulated Finder eject both stayed in effect after a simulated wake.
- The Finder test inserted, read back and removed a named favorite. A Desktop alias in a temporary directory resolved to the mounted volume, and an existing item with the same name survived. Favorites relies on a deprecated macOS API. Where it is unavailable, drag the drive to Favorites as described in the [Drive guide](CloudDrive.md#connection-recovery).
- The cleanup tests verified personal folder scope across rescans, excluded and registered sync folders, switching back to a single folder, overlapping categories, duplicate protection, cancellation and Put Back.
- The local Google Drive simulator exercised up to 10,000 entries, simultaneous edits, a stalled directory refresh and a failed space check. The last known capacity was retained, the original file remained readable and a fresh reading arrived automatically on the same mount.
- The interface checks passed for 190 rendered layouts and 130 panels. The disk image passed signature, architecture, content and checksum checks. The app archive restored successfully and rejected a damaged copy.
- The packaged Drive checks passed on Apple silicon and with the Intel helper under Rosetta. These covered two-account mounts, Finder writes, Spotlight, recovery after helper termination, upload retries and eject protection. A physical Intel Mac remains untested.
- These are controlled tests. They do not measure long-term uptime on a live Google account, actual Mac sleep and wake, or an Internet provider outage.

### Run the checks

- Run `Scripts/test.sh --app` after building. The fixtures exercise changed and hidden duplicate keepers, protected files, scan exclusions, cancellation, project and cache moves, Put Back, rejected links, ambiguous apps, active tools, late launches, partial batches and scheduling. Keep the personal Trash intact when testing the separate permanent action.
- Run `GOFLAGS=-race Scripts/cloud-helper.sh --test-browse` and `Scripts/test-google-drive.py`. The loopback server checks 10, 1,000, 3,000 and 10,000 entries, ordering and one request per page. The read-only preload phase checks both nested branches before navigation and rejects hidden listings and downloads. Simulated stalls, saves and conflicts use temporary files.
- Run `Scripts/test-cloud-drive.sh --packaged` and, on Apple silicon with Rosetta, `Scripts/test-cloud-drive.sh --packaged --intel`. Check stale mounts, reconnects, failed uploads, replay and independent readback. Use the [disk activity procedure](CloudDrive.md#measuring-helper-disk-activity) for thumbnail and idle comparisons. Capture a process sample if Finder stalls.
- Run `Scripts/test-layout.sh --drive-recovery` for a disposable mount, simulated crash, unavailable source, recovery timer, verified save and intentional eject. Set `FLOPPY_CHECK_FAVORITE=1` to insert, check and remove a temporary Finder favorite on the test Mac. The Desktop alias test always uses a temporary folder.
- Run `Scripts/test-layout.sh` for compact and full windows in light and dark appearances. Run `python3 Scripts/test-mcp-hosts.py` for local host discovery and approval checks. Use `Scripts/verify-artifacts.sh` after packaging to verify architectures, archive contents and the agent exports.
- The release uses an ad hoc signature. Keep a signed File Provider extension, eviction policy and Finder sync badges as a separate evaluation. Developer ID signing and Apple notarization remain open.
