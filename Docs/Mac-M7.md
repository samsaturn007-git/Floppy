# Mac M7 · System tools

[Mac plan](PRD-Mac.md#delivery-milestones) · [Shared criteria C3–C6](ProductResearch.md#cleaning-finding-and-care) · [Development history](Mac-Implementation.md)

Open **Free Up Space → System Tools** or **Applications → System Tools**. The development package in `dist/Mac-M7-Development` uses the existing Floppy identity and profile paths. It is ad hoc signed for Apple silicon. The automated tests use synthetic files and separate journals. Do not run two Floppy builds against the same profile.

## C3 · Review and schedules

- **App caches** and **Developer** start at Standard, with a seven-day age requirement. Conservative requires 30 days. Advanced also shows recent caches and eligible idle npm installations. Nothing starts selected. Review the path and size before approving. Trash is recoverable while retained. Manual **Skip Trash** bypasses recovery. **Empty Trash** is a separate whole-bin choice.
- **System Tools → Storage** measures one group on request. The Profiles group separates site data, cookies, history and logins for accessible Chromium and Firefox profiles, plus known Safari stores. Browser data stays in the browser. A lock, pending database journal or abnormal Chromium exit can block even the separate cache review. Quit first. No browser tabs are changed.
- **Library** covers logs, temporary data, device backups, local Mail data, downloaded attachments, Photos and offline media. Treat missing results as unknown. Unsent work and unverified backups remain protected. Manage downloads, attachments and devices with their owners. The app requests no mailbox authorization here.
- **Automations → Cache cleanup** starts with **Dry run only**. Choose a weekly check or a daily check below 5, 10, 20, 50 or 100 GB. **Dry Run Now** gives a current estimate. A due schedule waits for AC power, five idle minutes and the end of a manual review. The app must be running. Sleep can delay the next check.
- **Changed approval policy**. Earlier plans require a fresh approval. Changing targets, frequency, threshold, exclusions, home identity or execution mode invalidates approval. App caches, package stores and projects are preview-only in schedules. Automatic permanent deletion is disabled. A directory approval cannot establish who owns future files.
- Turning off **Dry run only** selects only the Go build cache. A run can move at most 100 verified package archives to Trash. Floppy checks the shard, SHA-256 filename, package header, age, local disk, process state, current approval and file identity. Other files stay in place. Check the last 20 schedule results and use **Recently Deleted → Put Back** for completed moves. Free-space readings can differ from allocated bytes, especially with APFS clones, snapshots and Trash.

## C4 · Explain, developer tools and AI

Choose **Explain** in Free Up Space, use **Explain this file** on a scan result, drop a file or folder on the Explain panel or enter an absolute path. The panel shows the path, owner evidence, last modification and estimated allocation. A known path is a clue. **Ignore** dismisses the finding. Use **Scan Options** for a persistent folder exclusion.

For an npm review, scan the project, quit build tools and open **Developer → Advanced**. A standalone local Git worktree must be clean with tracked manifests, ignored dependencies, a coherent version 2 or 3 npm lock and matching installed package names and versions. The project must be idle for 30 days. A linked worktree, unsupported project, unverified process state or missing Git installation blocks a recommendation. Git runs without optional locks in a read-only sandbox with networking and child processes denied. Selecting a project root checks its installation too. Floppy never runs npm scripts. A later manual `npm ci` can download packages and run scripts. Local edits inside ignored dependencies can be lost, so keep a backup and prefer Trash.

**Storage → Developer** distinguishes build data, package stores, IDEs, SDKs, simulators and archives. **Docker** reads a local Unix socket only. Review an exact stopped container or image, confirm again and wait for a fresh inventory check. The tool uses [container removal](https://docs.docker.com/reference/cli/docker/container/rm/) without force or volume flags and [image removal](https://docs.docker.com/reference/cli/docker/image/rm/) with `--no-prune`. Docker operations have no Put Back. An image or container can contain unique work. Volumes, shared build cache and the backing disk are protected. Docker estimates include shared layers.

**Storage → AI & models** recognizes common local model and session roots. Keep weights needed offline. A matching download might be unavailable. The owner decides whether a model is needed offline. Floppy does not infer this from access times. **AI history** separately requires consent for one local UTF-8 file up to 4 MiB and 50,000 nonempty lines. The audit flags possible credentials, addresses, paths and long identifiers. It masks every entry and retains no raw matches or prompts in the journal. Review the visible masked summary before saving a new copy. The warning count can miss secrets or include false positives. No source message is copied into the export.

## C5 · Applications and care

- Expand **Applications** to inspect bundle size, related data, visible helpers and update source. **Archive Copy** verifies an eligible app bundle. It omits support data. Archive-only removal also tests recovery.
- Quit the app and helpers. **Reset or Repair** leaves the bundle installed. For a broken window, try saved state first. Select preferences for a settings reset or caches for a rebuild. A preferences service may recreate settings. Keep independent copies. **Uninstall & Review Data** starts with only the app selected. Review every related location, then check the exact paths in the confirmation.
- **Storage → App data** lists possible leftovers, shared containers and user login agents. A matching signing team or shared bundle ID prefix can indicate a second app from the same vendor. Several apps may use its data. Group containers, ambiguous names, unverified paths and background services stay protected. Review login items in System Settings and use the vendor’s uninstaller for services. The inventory covers the usual Applications directories, so it cannot establish that an app on another disk is gone.
- **Updates** routes App Store, macOS and vendor-managed updates to their owners. For Homebrew, choose **Check Homebrew** to query [outdated packages](https://docs.brew.sh/Manpage#outdated-options-formulacask-). Review a single formula or cask and its versions. The app rechecks the offer, calls Homebrew for that item and verifies the installed version. Package managers can download dependencies and run installers. A failed update can leave partial changes. Check Homebrew and the vendor before retrying. The app never updates software in the background.
- **Health** reports readable protection settings and access without requesting extra grants or changing policy. Unknown means the check could not verify the state. Check Privacy & Security for permissions. Open Disk Utility for First Aid after making a backup. These checks do not scan for malware.

## C6 · Live status and receipts

Open **Live status** in System Tools or in the space history sheet. The overview samples CPU, wired RAM, available space, reporting disk counters, active network interfaces and battery charge every two seconds. Some hardware supplies no readable sensor. VPN traffic can count twice. **Processes** shows executable names, per-core CPU and resident memory. Pin a process for this session. Floppy checks its start time to distinguish reused process IDs. A high CPU reading sustained for 20 seconds offers a 15-minute snooze. Pause or close the panel to stop sampling. Activity Monitor handles deeper inspection. The existing widget and free-space history remain available.

**Receipts** combines recorded outcomes with the current availability of Trash items. Export creates a separate TSV of dates, outcomes and recorded sizes. Paths, package identities, command output and history content stay out of that export. A file verification describes the time of completion. A tool-managed change has no Floppy undo. An interrupted tool action remains unconfirmed until checked. Use **Recently Deleted** for recovery. If an ordinary file occupies the original location, choose a numbered restore. App data and directories require the original path to be vacant.

## Repeat the checks

Run `Scripts/test-m7.sh` for the focused workflow checks, or `Scripts/test-m7.sh --suite` to create an isolated debug package, run the packaged and layout suites, exercise accessibility and repeat the media and Spotlight checks. The runner uses nice 19 and utility scheduling with two Swift build jobs. The suite requires a trusted Accessibility host for its offscreen child windows. It exercises real Trash and Put Back only on generated fixtures. The media test attaches and then detaches a temporary 48 MiB disk image. The scripts do not install an app, update packages or change account settings.

For a host without Accessibility permission, use the focused command, then `Scripts/test-layout.sh` without accessibility flags. The [workflow fixtures](../Scripts/M7Checks.swift), [signed application and Git checks](../Scripts/FlowCheck.swift) and [layout suite](../Scripts/LayoutChecks.swift) cover the main safety cases.

| M7 case | Evidence |
| --- | --- |
| Shared container and vendor | A shared group is read-only. Related apps with matching ID prefixes or a common signing team retain their data. The signed fixture resets one preference, restores it and exercises app removal and recovery. |
| Active build | A running Node process or unavailable process reading suppresses the recommendation. A late launch blocks the move. |
| Dirty worktree | A newly initialized temporary Git repository passes while clean. Adding an untracked README invalidates the previous review and produces a reason in Explain. A missing lock, loose file and escaping link also prevent approval. |
| Offline model | The local Ollama fixture shows the offline dependency warning. The audit rejects missing consent, exclusions and links, and its approved copy omits even unflagged text. |
| Failed update | A simulated Homebrew failure records the reason. A verified retry keeps both outcomes after reopening the journal. The export omits package identity. |
| Unavailable sensor | The live view identifies unsupported GPU and temperature sensors. A failed health check returns Unknown. The pressure test uses sustained measurements and a 15-minute snooze. |
| Scheduled safety | The fixture changes a rule, varies AC and idle state, simulates manual review and an active build, checks exclusions and replaces an old approval. Only a matching generated archive moves. The modified archive and personal file remain. Put Back restores the original bytes. |
| Docker scope | Deterministic CLI replies cover all four groups. The tests refuse a volume, missing reconfirmation and a newly started container. Only one exact stopped-container ID reaches the simulated removal command. |

## Local results · 31 December 2026

The Apple silicon debug build on macOS 27.3.1 passed all six M7 exit cases with local fixtures. The commands ran at nice 19 with background or utility scheduling and at most two Swift build jobs. The development package includes 20 light and dark previews and the following logs in `dist/Mac-M7-Development/QA`.

| Check | Result |
| --- | --- |
| `regression.log` and `m7-final.log` | 62 packaged regression checks passed. The focused rerun passed 21 checks. Both include the same eight M7 groups. |
| `layout.log`, `system-access.log` and `access-regression.log` | 208 window renders and 206 panel checks passed. Four accessibility workflows passed, including the new System Tools workflow. |
| `search.log` and `media.log` | Eight search and tool groups and 36 media and similarity checks passed. One earlier search run failed the combined OCR assertion. The unchanged suite passed in isolation. See `search-first-attempt.log`. The system language model reported that it was not ready. |
| `go-fixture.log` and `local-integrations.log` | An isolated Go build produced an archive that matched the automatic cleanup rule. A network-denied check read 16 eligible offers from the local Homebrew catalog. No packages changed. |
| `Verification.log` | The saved bundle passed strict signature verification, six checksum checks, a byte comparison of the tested app executable and a packaged Spotlight indexing, query and cleanup test. Google desktop credentials were omitted. |

Docker was unavailable on this Mac. Docker responses and Homebrew upgrade failures and retries used simulations. Live removals, installers and changes to user services or permissions were outside this run. Trash and recovery checks used generated files. The installed app and personal profiles were left in place.

This is a local development result. [M2 provider and dedicated-machine checks](Mac-M2-Field.md) remain open. M8 covers the optional browser companion, mailbox access and security partner integration.
