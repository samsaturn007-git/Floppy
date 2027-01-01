# Cloud Drive in Floppy 1.4.0

Open **Overview → Cloud Drive → Add Account** and choose a provider. Floppy suggests the provider or folder name and numbers extra accounts automatically. Enter an optional Finder name before choosing a provider to use a custom name. Floppy mounts a writable volume named **Floppy** by default. Each account is a top-level folder. Adding or removing an account remounts the volume. Close files first. You can add several accounts without restarting the app.

**Upgrading from build 23 or earlier?** Wait for pending uploads, eject the existing volume and reconnect. Earlier mounts serve NFS on a local TCP port that other Mac users can reach. Build 24 uses a private Unix socket for both NFS and the mount service. Apps running as you can still read or change mounted files. Use a trusted Mac. Eject when finished. Keep independent backups. A Finder deletion can delete the cloud object. Floppy cannot undo arbitrary actions taken through Finder or another editor.

## Development build for Mac

The [M4 development build](Mac-M4.md) keeps the private Finder volume. **Rename Account Label** leaves the Finder path unchanged. Under **Local cache**, switch between cached reads and streaming after finishing pending saves. Floppy checks tracked shortcuts on a read-only mount before switching. Use the same control to switch back. **Finder support and limits** lists provider-specific restrictions. A partial read that the server cannot verify offers a separate **Keep Offline** download.

In the [M3 development build](Mac-M3.md), open **Overview → Make room** to choose a disk and a free-space target. Choose **Account policy** to mark personal accounts and authorize a work account for a specific scanned folder. Check the files and select a destination. **Copy & Verify** keeps the originals. **Move & Keep Shortcut** can put verified originals in Mac Trash. The default reopen check lets you keep both copies. **Activity → Put Back** restores an available original and keeps the online copy.

**Remove downloads** releases unpinned cached data on this Mac. **Cloud space → Check files** lists online metadata for one account. Online removal has a separate review, may affect collaborators and other devices, and ejects Cloud Drive first. Check the account, path and recovery warning. If removal is unconfirmed, inspect the provider before attempting another change.

## Everyday use

Choose **Cloud Drive → Rename** for the whole volume. Use letters, numbers, spaces, hyphens or underscores up to 64 UTF-8 bytes. A mounted drive will eject and reconnect. If a save or an open document blocks ejection, the old name stays in place. The volume name changes independently of account folder names and the stable mount path used by offload shortcuts.

Floppy hides the private NFS server that Finder used to display as `<`. After upgrading, eject any old mount and reconnect. Drag the drive label under **Finder & Spotlight** to **Favorites** in Finder to show the named volume in the sidebar. Use the bird in the menu bar for quick access, including mount and eject. **Open in Finder** can go straight to a preferred account. Choose **Drive root** to see all accounts together. Turn off **Open Finder after a manual mount** to connect quietly.

Open **Floppy → Google Drive** in Finder and save a small document there. Make an edit in your usual Mac app, close the file and check the upload queue in **Cloud Drive**. You can also check pending saves in Overview or the menu bar. Open the document on the provider’s site to verify the result. To try the other direction, edit it there and reopen it from Finder. Avoid editing the same file on two devices at once.

| What to expect | How Floppy handles it |
|---|---|
| Disk space | Files are read on demand. You can retain recently read data in the local cache or stream new reads without keeping cache copies. Each account keeps its own storage limit. Floppy shows available space when the provider reports it. Google’s available figure accounts for other usage on the same plan. A synced folder shows its source disk’s space. The Mac’s internal disk capacity stays the same. |
| A save from your Mac | The helper normally starts the upload about two seconds after the last write closes. Large uploads, provider limits and retries can take longer. Close editors before ejecting. |
| An edit from another device | The helper asks supported providers for changes on a five-second interval. It also rechecks folder listings on access after ten seconds. Finder and editors can keep their own caches. These intervals do not guarantee end-to-end delivery times. |
| Refresh Drive | Expire directory listings for the next access, check account space and retry failed uploads. Open files and pending copies remain in place. Spotlight’s filename index has its own **Refresh Index** control. |
| Offline or awaiting retry | Leave Floppy running. It requests a refresh after wake or network recovery. Check your connection, provider space and account access. Uncached data requires the provider. For a complete pending file, choose **Unsent copies → Save As** to preserve a separate copy. In 1.4.0 this appears below the connection status. Earlier versions show it under **Local cache**. This leaves the original upload queued. |

If the connection drops, Floppy can reuse a recently loaded folder listing. If a refresh takes more than 75 ms, Finder can use the last complete listing while the request continues in the background. The listing may be stale. A folder opened for the first time still needs a connection. Use **Keep Offline** to retain files you need without a connection.

If an editor reports a failed save, **save a copy outside the mount before closing the editor**. A rejected save may never have reached the upload queue. Keep a separate copy before working offline, avoid simultaneous edits when possible and wait for pending saves to clear before ejecting.

## Connection recovery

Floppy 1.4.0 adds a **Finder Favorites** entry using the volume name and a **Desktop alias** called “Floppy Drive” for the default name. These lead to the mounted root, including all accounts. An existing Desktop item is preserved. If macOS asks, grant Desktop access to use the alias. The named shortcuts keep the private socket server out of Finder’s Locations list. Floppy leaves Finder’s global server settings alone. Use **Cloud Drive → Finder & Spotlight** to switch them off or **Restore Shortcuts** to try again. Finder’s older Favorites API can be unavailable. In that case drag the named drive into Favorites. The account menu offers **Open by Default**, **Copy Finder Path** and, for Google accounts, **Folder Speed**.

While Floppy is open, network recovery or wake refreshes the volume in place. After a helper exits unexpectedly, the app checks for a stopped mount, preserves the upload cache and retries after approximately 2, 5, 10, 20, 40, 60 and then 120 seconds between attempts. A successful minute resets the delay. A network outage pauses cloud remount attempts. A missing activity report alone never triggers a forced eject. Only a verified stopped helper with a matching mount record permits forced detachment. A denied Keychain request needs user action.

Space checks normally run every five minutes. When a provider fails to report available space, **Last known** marks the previous reading. Floppy checks the affected account again after about a minute. Once the provider responds, Floppy refreshes folder listings and retries failed uploads even if the Mac stayed on the same network. A successful space check alone does not confirm a save. Wait for pending uploads to clear.

Choose **Retry Now** to try sooner or **Stop Retrying** to pause. Eject deliberately to keep the drive disconnected until your next manual mount. Under **Cloud Drive → Finder & Spotlight**, turn on **Restore mounted drive at launch** to reconnect when Floppy opens. This replaces **Mount at launch and resume uploads** and preserves your previous choice. It starts on for new settings. **Launch at login** is separate. Use **Move to Menu Bar** to close the workspace and keep the helper supervised. Quitting Floppy normally ejects the drive. Revoked credentials, provider outages and disk failures can still require intervention. Check unsent files before removing any account.

## Finder browsing

At mount time Floppy requests the first Google account’s top-level names. **Cloud Drive → Finder & Spotlight → Preload Google Drive folder names** lets it look two levels ahead while you browse any Google account. The helper reads metadata for up to six folders at an account root, up to four inside an opened folder and up to two children of each. It skips dot-prefixed folders and skips lookahead from listings with more than 512 entries. File contents stay on demand.

Six workers share a budget of 24 speculative listings per ten-second window across accounts. A listing can require multiple pages. A failed background read pauses new suggestions for 30 seconds. Finder can join an in-flight request. This is a bounded in-memory optimization. A new mount, a fast click, a folder outside the window or an expired listing may still need a provider response. Turn the option off to reduce background traffic on a metered connection. Changes take effect on the next mount.

**Cloud Drive → Google Drive → ••• → Folder Speed** measures the current mount on demand. Choose **Run Check** to list the account root, up to four top-level folders and two nested folders in each. It looks for visible folders in the first 50 entries at each level. The panel shows median listing times, the slowest nested sample and the number under 100 ms. The check uses metadata only. Repeats can use existing caches. Finder drawing and downloads are outside the timing. The preload status is the number of completed background listings across Google accounts since mounting. Listings can expire.

Concurrent lookups share one provider request. Finder’s space checks reuse asynchronous account reports, so capacity can lag. A paginated directory read reuses an in-memory snapshot of names and attributes for up to 15 seconds. The snapshot cache is bounded at 32 folders and 65,536 total entries. Larger folders can still take longer.

When a refresh exceeds 75 ms the helper can return the last complete listing while the request continues. A reported access denial disables this fallback. For a new folder, the helper waits up to three seconds per listing attempt. Finder may show a temporary error or retry. The original request can continue for up to two minutes. Reopen the folder after the connection recovers. Finder, NFS retries and the provider can add delay. Reading previews or file contents still requires cached bytes or network access.

### Local measurements

On December 27, 2026 the test enumerated the same 3,000 names through a macOS NFS mount backed by a loopback Drive API serving three pages. The table shows one baseline run and three successful preview runs. This measures directory enumeration, without thumbnail rendering or internet latency.

| Listing through the mount | 1.3.2 baseline | First preview | Second run | Third run |
|---|---:|---:|---:|---:|
| First open | 2.177 s | 0.099 s | 0.123 s | 0.162 s |
| Immediate repeat | 2.066 s | 0.0012 s | 0.0012 s | 0.0013 s |

In the third run a six-second response returned a temporary error after 3.002 seconds and the next read recovered the entry. A cached read and local save during a 12-second stall took 0.196 seconds. Upload completion was checked separately after reconnection. Reproduce with `Scripts/test-google-drive.py`. Run `GOFLAGS=-race Scripts/cloud-helper.sh --test-browse` for concurrent reads, quota and page handling and `Scripts/test-cloud-drive.sh` for the isolated local mount and recovery tests.

The December 28 loopback test checked every name and its ordering on repeat. Each provider page was requested exactly once. A six-second first response returned control at 3.001 seconds and then recovered. Reading the cached document and creating a new file during the stalled refresh took 88 ms. The fixture verified the saved data and both competing edits independently. A separate read-only phase waited for the server to observe two nested listings before navigating to either folder. Each visible folder was listed once. The server observed no hidden-folder requests or file downloads during this phase.

| Entries | First listing | Repeat |
|---:|---:|---:|
| 10 | 1.74 ms | 0.11 ms |
| 1,000 | 25.00 ms | 0.32 ms |
| 3,000 | 35.26 ms | 0.45 ms |
| 10,000 | 79.49 ms | 1.10 ms |

### Read-only live account check

In the initial tests on December 27–28 the installed version and three preview mounts were sampled on the same Mac and Google account. The installed version used a long-running writable mount with a read-only workload. Each preview used a fresh read-only mount and a two-second pause at the root to let preloading run. These are individual observations under different cache and network conditions.

| Folder operation | Installed version | One level ahead | One nested child | Two nested children |
|---|---:|---:|---:|---:|
| Initial root read | 493 ms | 553 ms | 505 ms | 711 ms |
| Four top-level folders | 545–1,223 ms | 0.31–0.76 ms | 0.29–0.84 ms | 0.64–1.47 ms |
| Four nested folders | 485–563 ms | 502–748 ms | 0.26–0.84 ms | 0.41–0.96 ms |
| Root after 11 seconds idle | 987 ms | 77 ms | 76 ms | 77 ms |

Both nested trials opened the first visible nested folder in each of four branches. With one child preloaded, median first open was 0.38 ms and the sample 95th percentile was 0.84 ms. With two children preloaded, median first open was 0.73 ms and p95 was 0.96 ms. For 20 immediate repeats in the latter trial, the median was 0.09 ms and p95 was 0.19 ms. All 27 concurrent listings completed and the temporary mount ejected with zero queued writes. The second child was verified separately in the loopback test.

On December 28 a second test expanded the sample to two nested folders in each of four branches. The build 32 helper, also packaged in build 33, took 505 ms to read the account root on a separate read-only mount. After two seconds at the root, seven of eight first nested listings took less than 100 ms. The median was 2.45 ms and the slowest took 140.49 ms. Forty repeats had a median of 0.06 ms and p95 of 0.24 ms. All 39 concurrent directory reads completed. The root took 77 ms after 11 seconds idle. The temporary mount ejected with zero queued writes.

An earlier build 31 trial without the two-second pause had four of eight first nested reads below 100 ms, a median of 103.40 ms and a slowest read of 643.94 ms. Timing and preload concurrency changed between these tests. Neither sample isolates the impact of concurrency alone.

#### Installed build 33 on December 28

The original Google account was remounted from the installed app with folder preloading on. A read-only timing script started as soon as the normal Finder volume appeared. It read names immediately, without the two-second wait. Five of eight first nested listings finished in under 100 ms. Three were still waiting for Google and took 511–586 ms. The median was 1.33 ms. All 40 repeats took less than 15 ms, with a median of 0.05 ms, and all 39 concurrent listings completed. After 11 seconds idle the median across the twelve top-level and nested folders was 77.45 ms and the slowest took 145.14 ms.

On the same mount, **Cloud Drive → Folder Speed** showed eight of eight nested listings under 100 ms with a 0.2 ms median and 0.7 ms maximum once cached. Two sibling folders opened successfully in Finder. A later check after navigating between them showed eight of eight under 100 ms with a 76.4 ms median and 77.9 ms maximum. Floppy reported no pending uploads. No file contents were requested by the timing script.

These figures measure mounted directory reads. They exclude Finder drawing, thumbnail generation and downloads. A small sample cannot predict all accounts. Further stress testing on larger accounts and across sleep and wake is needed.

With the account owner's authorization, run `Scripts/test-cloud-drive.sh --google-browse` to test the first configured Google account. Use `Scripts/test-cloud-drive.sh --packaged --google-browse` to check the bundled helper after a two-second root pause. Substitute `--google-rapid` for `--google-browse` to descend without the pause. Both sample up to eight nested folders and repeat each five times. The command uses a temporary directory with a copy of the encrypted configuration and asks Keychain for the existing app key. Both the helper and mount are read-only. It reports entry counts and timings without printing names. It does not eject the existing mount. Use the simulated test above for saves, conflicts and interrupted writes.

### Measuring helper disk activity

In Activity Monitor, identify the PID of the mounted Floppy app’s rclone helper. Run `swift Scripts/MeasureDrive.swift <PID> 60` with that number. Repeat for the same duration while browsing in list view, then in icon view with previews. Record other activity such as saves or downloads. The script reads macOS counters at the start and end, checks that the same helper is running and reports its physical memory footprint and local disk I/O. It does not open any mounted files or read process arguments. These counters cannot tell how much data Google transferred or which operation caused a write.

In two one-minute observations the installed helper wrote 16 KiB to local disk in each interval. The first interval had no test reads. In the second, three rounds of metadata-only navigation across nine folders completed all 81 concurrent reads. The physical footprint increased by about 0.8 MiB during browsing. This short check does not cover thumbnails, downloads or prolonged use.

## Games and projects

Open **Cloud Drive → Workspaces**. The Floppy menu also shows **Workspaces** after your first addition.

### Run from Cloud

Mount your account in Cloud Drive. In Workspaces choose **Run from Cloud** and pick a folder inside a cloud provider. Use unpacked files. A compressed backup, disk image or ZIP needs extracting first. Local folder accounts use **Add Existing**.

**Cloud Game**

1. Put the Mac game app and its assets in their own folder, such as `Games/Orbit/Orbit.app`. Wait for uploads to finish. Choose **Cloud Game**, select the enclosing folder and then the app inside it.
2. Click **Stream & Play**. Check the exact path and only approve a game if you trust everyone who can change that folder. The game runs on your Mac with your user permissions. Keep the network connected and the folder unchanged while playing.
3. Choose **Open With Folder** so macOS passes the selected directory to the game. This lets compatible games open external maps and textures. Choose **App Only** if a game rejects folders or treats them as documents to import.
4. If loading stalls, open **Asset Help**, check for a macOS prompt and review the game’s Network Volumes setting in **System Settings → Privacy & Security → Files & Folders** if listed. Check connectivity. Quit the game and end its stream before retrying.
5. Quit the game, choose **End Stream**, then eject Cloud Drive. Floppy opens one private, read-only network mount for the selected game folder. The main Finder drive stays non-executable. The game needs to save to a separate location such as Application Support. A read-only mount does not sandbox the app.

**Cloud Project**

1. Choose **Cloud Project** and select a project folder. Use **Run File** to select a Python, JavaScript, Ruby, Swift, shell, C or C++ source file. Review the path before confirming. The source and dependencies execute with your Mac account’s permissions. Only run trusted projects.
2. The working directory is the project root. Floppy uses an installed interpreter or compiler. C and C++ compile a single file to a private temporary folder. Floppy displays the last 32 KiB of output after execution. Use **Stop** to request cancellation. Programs that start independent background processes may leave them running.
3. Use **Terminal** for arguments, interactive input, environment managers, or multiple build steps. The row menu opens VS Code, Xcode or another editor. Cloud Drive syncs changes, including deletions. Wait for uploads to finish before disconnecting. For compiled programs, choose a local build output directory. Keep build caches, dependencies that need symlinks, and Git operations requiring reliable POSIX locking on a native disk.

**What transfers.** Floppy does not pre-download the project or game folder. The game stream fetches blocks up to 1 MiB as needed. To avoid repeatedly downloading executable code and assets, it keeps up to 16 recent blocks in memory while playing. Ending the stream releases this cache. Floppy does not save a persistent game copy. Project reads use Cloud Drive’s normal cache. Turn on **Stream reads without keeping new cache copies** before mounting to minimize retained reads. Writes, toolchains, caches, game saves and build products can still consume space. The OS may read every signed resource to verify an app. An editor, game, Git client or build tool can request a full scan. Performance and download volume depend on provider range support, latency and what the application reads. The CPU and GPU work happens on your Mac.

**Compatibility.** Treat cloud game streaming as experimental. Games with symlinks, missing bundle metadata, licensing clients, mandatory updates, local installation checks, in-place writes or anti-cheat requirements may fail. Some apps need permission to read files outside their bundle, especially games that read assets before handling the folder-open event. A lost connection can stall or stop a game. Keep a separate copy of important work and saves. Removing a cloud entry only forgets the local reference in `CloudWorkspaces.json`.

### Local workspaces

No cloud account is required for these options.

| Goal | Steps |
|---|---|
| Play from an SSD | Install a compatible Mac game on the SSD, then choose **Add Existing → Game**. Select the app or its folder. For a folder, choose **Choose App** and select the game inside it. Click **Play**. To switch launchers, use the row’s menu. |
| Copy a game or project off the startup disk | Add it in place, close it, then use **Copy to Disk**. Choose a separate folder on the SSD. Floppy adds the verified copy as another entry. Check the path and test the copy before deciding what to do with the original. |
| Start a project on the SSD | Choose **Clone Git**, enter an HTTPS repository URL without a token, and select a destination. This requires command-line Git. For SSH or interactive authentication, clone with your usual tools and choose **Add Existing → Code**. |
| Build and edit | Choose **Terminal**, **VS Code** if installed, or the row menu for Xcode or another editor. Standalone repository copies include the hidden Git directory and its origin settings. Relative remotes and tools with absolute paths may need adjustment. |
| Store assets or mods | Choose **Add Existing → Folder**. Use **Open** to browse the folder. Select it in the game or creative app’s own library settings when required. |

Use a writable local disk, preferably APFS. If you select a mounted Floppy folder account, Floppy resolves it to the original local folder after pending writes drain. The cloud network mount stays non-executable. Workspaces use the actual local files, so builds, executable permissions and Git locks work independently of the cloud cache. Avoid editing the same files through the mount at the same time. Stop games and builds before unplugging a drive. If the folder identity changes, Floppy disables launch until the original returns or you add the replacement.

**Compatibility.** Use games you trust. macOS still checks apps at launch. Store clients, DRM, anti-cheat systems and games with fixed install paths may require their own storage migration or launcher. Use that client to install or relocate its library. Saves, settings, dependencies or assets stored elsewhere are separate. Floppy does not change game licences, install dependencies or redirect other paths.

### Back up and restore a workspace

1. Connect a cloud provider under **Cloud Drive**. Stop the game or build and close editors. Review the entire folder for secrets, including hidden files such as `.env` and Git configuration. Ignore files do not exclude anything from the archive.
2. Choose **Back Up To** and the destination account. Each manual backup creates a separate compressed `.tar.gz` under **Floppy Archive**. Floppy adds no encryption. The temporary archive uses the source disk by default. Choose **Use Temporary Folder** to stage it on another disk. Allow the uncompressed folder size plus 512 MB for staging.
3. Floppy reads the uploaded archive back and compares its SHA-256 digest. This costs download bandwidth. A cancelled or failed upload can leave a remote file. Keep an independent backup.
4. Choose **Restore a Copy** on the original entry, even with the original drive unplugged. Pick a version and a destination with space for the archive, expanded files and 512 MB of headroom. The original account connection is required. Floppy verifies the archive against its local record before extraction, compares file contents, paths, modes and link targets, then publishes a new folder without replacing an existing one.
5. Removing a library entry forgets its restore links and leaves local and cloud files alone. If the connection or catalog is lost, you can still download the archive from the provider. Keep the local catalog at `~/Library/Application Support/Floppy/Workspaces.json` private. It records paths, launch choices and backup details.

Copies and restores require compatible filesystems. Standalone Git folders are supported. Use linked worktrees in place. Vaults, nested volumes, sockets and external symbolic links can prevent copying or backup. Floppy does not compare every extended attribute or ACL. Always test a restored app or checkout before relying on it.

## Account setup

| Choice | Setup |
|---|---|
| Google Drive | Choose **Sign in with Google**. Review the requested full Drive access for browsing and editing in Finder. The consent page should identify Floppy. Google may show a warning while verification is outstanding. Only continue if you understand and accept the requested permissions. Read [Floppy’s privacy policy](https://samsaturn007-git.github.io/privacy.html) before connecting. Google Cloud Storage in Direct Cloud is a separate service. |
| Dropbox | Choose **Dropbox**. Confirm you see **Floppy for macOS** before approving. The app is in development and Dropbox may warn that it has few users. |
| OneDrive | Choose **Sign in with Microsoft**. Check for **Floppy for macOS**. Microsoft may show an unverified publisher notice. Review file and offline access. The signed-in user’s default drive is used. Organization policies can block access. |
| Box | Choose **Sign in with Box**. Confirm **Floppy for macOS** and the correct account before granting file access. No developer key is needed. If your organization restricts Box apps, ask your administrator about access. |
| Nextcloud | Paste the HTTPS address from Files in your browser, a Nextcloud WebDAV link or the server address including any installation path. Choose **Sign in with Nextcloud**. Floppy keeps the installation path and omits folder selections from browser sign-in. [Nextcloud Login Flow v2](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow/index.html) creates an app password in the browser. If unavailable, select **Use an app password** and enter a username and app password. This option also accepts a full Nextcloud WebDAV URL. |
| WebDAV | Enter the server and folder path, username and app password. Floppy adds HTTPS when the scheme is omitted. The server must support listing and writes. Range requests are needed for efficient seeking. |
| Local or sync folder | Choose a folder outside Floppy storage and private vaults. A disconnected disk needs to be reattached at its original path. A sync folder relies on its desktop client and may download whole files. |

Choose **Reopen Browser** to return to an active browser sign-in. Choose **Cancel** to stop waiting. Floppy checks folder access before saving a connection. If your organization blocks the login or the provider has disabled its client, **Local or Sync Folder** can connect an existing desktop sync folder. Disconnecting an account and revoking its access are separate actions.

A local Keychain item protects the rclone configuration. Google client secrets and WebDAV credentials also use Keychain. Account labels, chosen local paths, cached data and the optional search manifest remain readable in the user’s Application Support folder. **Disconnect** removes the local connection and its transient cache after saves have drained. Copies you kept offline remain on the Mac until you remove them under **Offline copies**. Revoke external access at the provider separately. The command-line helper is dedicated to Floppy and uses a separate configuration from any existing rclone installation.

## Finder, editing and recovery

- **Open, save and drag** inside an account folder. The combined volume root is read-only to prevent saves without a destination. Cross-provider moves can involve a full copy and deletion. Avoid relying on the cloud copy until the upload completes.
- **Play Movie** starts playback on demand. **Edit Movie** opens the same player paused. AVFoundation chooses which ranges to read. Scrub in the player, then choose **Set Start** and **Set End** at the points you want. You can also use the sliders. Check the clip length before saving. **Save Clip** writes a new QuickTime movie in the same directory. Passthrough editing depends on the source format and cuts may snap to keyframes. **Open in Editor** sends the mounted URL to a selected application. Some editors require local libraries, proxies or whole-file downloads.
- **Local cache** controls [rclone VFS caching](https://rclone.org/commands/rclone_mount/#vfs-file-caching). Eject before enabling **Stream reads without keeping new cache copies** or changing the target or retention period. **Keep unused cache for** defaults to seven days. Space pressure can evict unused copies sooner. Pending saves and snapshots kept offline are separate. Streaming uses the write cache for edits and preserves pending uploads. Those saves can exceed the target. Recently read data from a previous mount can stay cached until it ages out or the helper needs space. Apps may also store their own local copies. **Recently cached** offers **Quick Look** and **Save As** for complete cached files while they remain available. Quick Look uses temporary disk space for a full copy.
- **Offline copies → Keep Offline** downloads a read-only snapshot into a separate storage budget. It checks available disk space and verifies the download before publishing it. Open the snapshot from **Offline copies** after ejecting or disconnecting. To get later edits, remove the snapshot and download it again.
- **Wait for uploads** before quitting or ejecting. Floppy checks both the live queue and on-disk records, including AppleDouble sidecars. Finder can eject independently. Reconnect the same accounts to retry pending cached writes after an interruption. Enable **Mount at launch and resume uploads** to do this automatically when Floppy opens. To open Floppy when you sign in, also enable **Launch at login** directly below that option. A failed upload may restart from the beginning. If Floppy cannot verify the cache, keep the cache, credentials and account intact while recovering work.
- **Find cloud filenames in Spotlight** opts into a local index. Floppy refreshes the connected accounts every three hours while mounted. **Refresh Index** requests an earlier refresh. If an account is unavailable, Floppy keeps its previous names, updates the others and tries again in 15 minutes. Old results may refer to moved or deleted files. Stop cancels a scan. Only names and account labels go to Core Spotlight. An opaque identifier resolves through the local path manifest. A result may ask to remount the drive. Hidden items, app bundles and vault contents are skipped. Disable the option to remove the entries. Indexing does not download files through Floppy, though third-party sync clients can have their own behavior.
- **Free Up Space → Move** uploads selected files to a unique directory under Floppy Archive and verifies them with a provider readback before replacing each original with a same-name shortcut. The shortcut is a symbolic link to the stable path on the Floppy mount. Open it with Cloud Drive mounted. Enable **Mount at launch and resume uploads** if you want the mount to reconnect when Floppy opens. Empty Trash to reclaim the original's disk space, or use **Recently Deleted → Put Back** to replace the shortcut with the local original. The cloud copy remains either way. A failed or cancelled transfer can leave a remote copy. Local sync folders are excluded from this action.

## Google Drive conflicts and crash recovery

When Floppy detects two competing saves to an ordinary Google Drive file, it keeps separate copies. For example, you might see `Budget.xlsx` and `Budget (Floppy conflict 15fe7924c301c5c177f0).xlsx`. Open both files, combine the changes you want, and verify the result on Drive before deleting either copy. Either edit can occupy the original filename.

If the app quits unexpectedly, reopen it. A running storage helper can keep the volume mounted. If the helper itself stopped, close documents on the old volume and reconnect the same account. Floppy checks the process and mount identity before detaching a stale volume. The helper reuses the existing cache to retry pending saves. Leave the cache in place and choose **Unsent copies → Save As** for any complete copy that stays pending.

This protection depends on the local cache, access to the original file and the revisions Google makes available. It covers ordinary uploaded files. Keep using Google's editors for native Docs, Sheets and Slides. Changes in unsaved application memory, concurrent deletions, file replacements by rename, a damaged local disk and unavailable provider history can still cause loss. Keep a separate backup.

## Implementation notes

`Scripts/cloud-writeback.go` checks a fresh Drive listing against the cached fingerprint and compares checksums on retry. An advisory lock coordinates writes to the same path from helpers on one Mac. Separate devices do not share that lock. `Scripts/cloud-revisions.go` records the visible revision IDs before updating an existing file, checks them again after upload and copies a displaced edit to a sibling file. This adds requests and can increase upload latency. If Google requires it, Floppy marks a displaced revision **Keep Forever** to download it. Retained versions may consume quota. Google documents [revision retention](https://developers.google.com/workspace/drive/api/guides/manage-revisions) and [limitations of revision listings](https://developers.google.com/workspace/drive/api/reference/rest/v3/revisions/list).

The Finder volume uses the bundled rclone helper and macOS NFS. The helper patch in `Scripts/cloud-socket.patch` accepts only an absolute Unix socket path in an owner-only directory. Each new mount uses a fresh 0700 directory in `/private/tmp` and a 0600 socket. Both the mount and NFS connection use Darwin’s local stream transport. The helper refuses TCP addresses. The separate temporary, read-only vault preview still uses loopback WebDAV. Its local access warning still applies. The two-second app monitor reads a private `Live.json` snapshot of counts and account capacity. The helper queries space through its existing provider sessions. A local `Refresh` marker requests a refresh without exposing a remote-control service. `Scripts/cloud-live.go` and `Scripts/cloud-vfs.patch` implement these changes in the checksum-pinned build. Cache fingerprints use each account’s available modification time and fast hashes so mixing providers does not reduce every check to file length. A provider with coarse timestamps and no hash can still miss changes with the same size and timestamp.

## Publisher configuration

Dropbox uses the **Floppy for macOS** scoped Full Dropbox registration. Its public app key is in `DriveClients`. The redirect is `http://localhost:53682/`. Enable public clients and request account info read, file metadata read/write and file content read/write. The [Dropbox OAuth guide](https://developers.dropbox.com/oauth-guide) describes offline access and PKCE. On 19 December 2026 the [Dropbox console](https://www.dropbox.com/developers/console/apps/ze370m4twlq3qtx/settings) confirmed the production request, including a request for early review. The console showed **Awaiting review pending app eligibility** and one linked account out of 500 development slots. The [standard review threshold](https://docs.dropboxapi.com/dropbox-api/docs/developer-resources/developer-guide#production-approval) is 50 linked users. Production access remains pending.

Microsoft uses **Floppy for macOS**, a public desktop registration for organizational and personal accounts. The redirect is `http://localhost:53682/`. The only configured Graph permissions are delegated `Files.ReadWrite` and `offline_access`. No shared client fallback is used for new OneDrive connections. The app requests [the signed-in user’s default drive](https://learn.microsoft.com/en-us/graph/api/drive-get?view=graph-rest-1.0) directly in `Scripts/cloud-onedrive.patch`. Choosing the first entry from the drive list produced a Graph 400 error in a live test. Floppy verifies access before saving the connection.

Box uses the **Floppy for macOS** User app with the [Box file scope](https://developer.box.com/guides/api-calls/permissions-and-errors/scopes) `root_readwrite`. The [Box service](../BoxService/README.md) on Cloudflare Workers handles the confidential client [token exchange](https://developer.box.com/reference/post-oauth2-token) and [renewal](https://developer.box.com/guides/authentication/tokens/refresh). Box redirects to `https://floppy-box-auth.ox-ervice.workers.dev/callback`. The service sends a short-lived, encrypted code to Floppy at `http://127.0.0.1:53682/`. The desktop helper must provide the matching PKCE verifier to redeem it. The service processes tokens in memory. Floppy transfers files directly to and from Box.

Older direct Box connections still use their original Keychain credential for renewal. To migrate, wait for uploads to finish, eject the volume, disconnect the old account and sign in again. Keep the previous redirect registered while supporting older builds.

The build uses Go 1.26 or later and verifies both the rclone module and source archive checksums. `Scripts/cloud-pkce.patch` enables S256 challenges and public-client token exchange for dedicated Dropbox and Microsoft IDs and the exact hosted Box endpoints. New Google Drive sign-ins also use S256 PKCE with Floppy’s registered desktop client. Existing accounts retain their original refresh credentials. `Scripts/cloud-main.go` selects the backends and commands. Review the patch and rerun the Cloud Drive checks when updating rclone.

The configured build uses the **Floppy for macOS** desktop client in the Floppy project. The Drive API is enabled. The external audience moved to **In production** on 18 December 2026. Production removes the [seven-day Testing expiry](https://developers.google.com/identity/protocols/oauth2#expiration) for newly issued Drive refresh tokens. A grant issued in Testing may still need a one-time reconnect. Google can still expire or revoke tokens for other reasons, including inactivity or account policy. The seven-day cache cleanup setting is independent of sign-in.

Google's [unverified app restrictions](https://support.google.com/cloud/answer/7454865) still apply until Google approves the full Drive scope. The console showed a lifetime limit of 100 users for unapproved scopes. Google Trust and Safety confirmed receipt of the branding and Drive scope review request on 18 December 2026. On 19 December, the verification page flagged homepage ownership. Search Console showed the project contact as a verified owner for the exact URL. Allow time for the status to propagate and wait for the review email before replying. Check [Verification Center](https://console.cloud.google.com/auth/verification?project=floppy-518110) before announcing general availability. The [homepage](https://samsaturn007-git.github.io/) and [privacy policy](https://samsaturn007-git.github.io/privacy.html) are hosted on the verified site. Keep the Search Console verification tag in place.

A failed refresh may require a new sign-in. Existing grants stay tied to their original client. Finish pending uploads and keep a separate backup before disconnecting. To switch an older account to Floppy’s own client, reconnect it through **Add Account**.

New Google connections require a bundled desktop client. The build reads the local developer configuration at `~/Library/Application Support/Floppy Developer/GoogleDesktop.json`. The owner-only file stays outside this repository. Set `FLOPPY_GOOGLE_DESKTOP_CLIENT` to override its path or to the empty string to omit Google sign-in for an unconfigured test build. Users never select credentials.

For broad distribution of the [Google desktop app](https://developers.google.com/identity/protocols/oauth2/native-app), complete the [applicable scope review](https://developers.google.com/workspace/drive/api/guides/api-specific-auth). The Finder mount uses full Drive access. The separate Direct Cloud bucket flow uses read-only and read/write Cloud Storage scopes. Verify those separately before offering bucket OAuth broadly. Keep the downloaded developer file outside the source tree. Build with the following command.

```sh
FLOPPY_GOOGLE_DESKTOP_CLIENT="$HOME/Developer/Private/Floppy-Desktop.json" Scripts/build.sh
```

The build packages only the desktop client ID and its corresponding desktop client secret. Both can be read from a distributed app. Never supply a web application secret, service account key or user token. A build without a desktop configuration removes the resource and refuses new Google sign-ins. The app reads the bundled configuration for new Google accounts. Accounts added in 0.8.0 retain their own Keychain entries.

## Verification

### Cloud execution in build 29

The build 28 GUI check stalled on a macOS permission request for a file outside the game bundle. The earlier command-line check missed this behavior. The new check launches a signed app through Launch Services with its folder. That process reads one byte at offset 64 MiB in an external file. The HTTPS WebDAV log records the range and confirms that two unused 512 MiB files remain untouched.

[Orbit Relay](../Samples/OrbitRelay/) is a playable six-sector game with a separate map and texture for each level. The automated replay launches the mounted app, collects six stars and clears the first two sectors. The WebDAV test checks that the server delivered the executable, maps and textures for the first two sectors, with no content requests for the remaining four. Project checks cover Python imports, shell scripts, C compilation, cancellation and a cloud edit.

The universal game folder measured 9,615,295 bytes. Before the memory cache, macOS caused 89 reads of the same executable on both WebDAV and Google Drive. With the cache, the packaged helper read the executable once and the WebDAV server sent **3,370,896 bytes** in total. The test ran on Apple silicon and with the Intel helper under Rosetta.

A live Google Drive test used a separate temporary game folder for each run. The replay verified the running app’s path on the read-only network mount. In the final run, the helper opened the executable once and fetched maps and textures only for sectors 1 and 2. The game helper’s inbound network counter measured **3,451,912 bytes**, down from 30,433,664 bytes with repeated executable reads. This counts network overhead and excludes the initial upload, the main Finder mount and the local build used to prepare the test. The game ran on the Mac. The replay did not use an SSD or a full-folder download.

macOS can still read the entire app bundle to verify it, including a 64 MiB bundled resource in a separate check. Commercial games, different provider implementations and slower connections may behave differently.

### Workspaces in build 27

On one Apple silicon Mac, `Scripts/test-workspaces.sh` copied a signed test app and a Git project to a disposable APFS disk image, launched the app, ran an executable through a symbolic link, pushed to the test origin and checked behavior after eject. A separate run with `FLOPPY_WORKSPACE_TEST_REPO` set to this repository’s HTTPS URL checked cloning. The tests also rejected a damaged backup, an existing target and a replaced destination.

`Scripts/live-local.py --drive` backed up and restored a project through an authenticated local HTTPS WebDAV server. `Scripts/test-cloud-drive.sh --packaged --intel --workspaces` exercised the packaged Intel helper under Rosetta. These checks used a synthetic app and a disk image. Physical SSDs, individual commercial games, other hosted providers’ workspace backups and sustained large game transfers need separate validation.

### In-place offload and offline copies

On one Mac with a live Google Drive account, Floppy verified an uploaded test file and left a same-name shortcut. Finder opened it in TextEdit both before and after ejecting and remounting. A download one byte over the offline budget was rejected. The same file fit at the exact budget, and Finder opened the read-only snapshot after ejecting. Put Back restored the original file and left the cloud archive accessible. The test then removed the snapshot and the generated Drive folder.

In streaming mode, reading 12,583,001 bytes from Google Drive took 26.2 seconds in this run and left no persistent read-cache file for the streamed item. A write through the same mount reached Google Drive and matched an independent read. The disposable HTTPS WebDAV check also passed offload, remount, streaming, the offline budget and Put Back.

### Build 24 on one Apple silicon Mac

On 19 December 2026 one writable Finder volume mounted **all six providers together**. The test used the packaged universal helper and Floppy’s CloudDisk code in an isolated process. Google Drive used a copy of the existing encrypted test connection. Dropbox, personal OneDrive and Box used new browser authorizations. Nextcloud 33.0.12 and Apache WebDAV ran as separate disposable HTTPS servers on this Mac. A separate Nextcloud run exercised the browser login and app password flow. The first combined run supplied only the temporary test certificate authority, which excluded the public services. The successful run included system roots and the local test certificate in a test-only file. System trust settings stayed unchanged.

Each account started with a different generated file in a new UUID-named folder. Each file opened from the mount. An in-place edit and a new file were read back byte for byte using separate provider processes. After a clean eject, each provider received another edit directly. A fresh mount returned all six new versions.

| Provider | First read (bytes) | Mounted edit (bytes) | New file (bytes) | External edit after remount (bytes) |
|---|---:|---:|---:|---:|
| Google Drive | 2,097,373 | 2,097,380 | 52 | 56 |
| Dropbox | 2,097,368 | 2,097,375 | 47 | 51 |
| OneDrive | 2,097,369 | 2,097,376 | 48 | 52 |
| Box | 2,097,364 | 2,097,371 | 43 | 47 |
| Nextcloud | 2,097,370 | 2,097,377 | 49 | 53 |
| WebDAV | 2,097,367 | 2,097,374 | 46 | 50 |

Both ejects finished with an empty queue. Each generated folder was removed and its absence from the active listing checked. Providers can retain deleted files and prior versions. The temporary Nextcloud control file remained intact. The company branding assets and Dropbox review screenshots were separate from the sync tests.

A separate Google Drive offload check confined the entire archive path to a new test folder. A 2,097,384-byte original passed upload, independent provider readback, local Trash, receipt-based restore and comparison. A fresh mount still returned the archived bytes after undo. The generated cloud folder was removed. A separate Nextcloud offload and restore passed too.

The helper rejected a TCP address and a non-private socket directory. The mounted source matched the private socket. The app and cache directories had mode 0700, the socket had mode 0600 and the helper had no listening TCP socket. The checks cover normal eject, external eject, a forced helper exit and recovery of a queued file. Repeat with `Scripts/test-cloud-drive.sh --packaged` and `Scripts/live-local.py --drive --packaged`. For a universal build on Apple silicon with Rosetta, `Scripts/test-cloud-drive.sh --packaged --intel` runs the Intel Spotlight diagnostic and the Intel mount helper. Test again on Intel hardware, another user account and the minimum macOS release.

### Build 23 on one Apple silicon Mac

On 19 December 2026 an isolated Nextcloud 33.0.12 server accepted a browser grant starting from a pasted Files address. An independent WebDAV client confirmed an edit and a 2,097,325-byte save. Verified offload, Trash recovery, remount and disconnect passed. A separate test kept Spotlight names for an offline account while updating an available account. The packaged helper recovered a queued save after forced termination.

### Streaming and cache tests

On an 8 GiB APFS test volume, Floppy streamed a generated 40 GB 4K movie over local HTTPS. In build 24, the first frame appeared in 788 ms. Across 30 seeks the median was 825 ms. FFmpeg trimmed the remote movie and AVFoundation decoded the uploaded clip. These measurements describe a controlled connection. Performance over the internet depends on the provider and network.

With a 1 GiB cache limit, the oldest file was evicted and newer files stayed available. The original files were unchanged. The hosted provider results below cover earlier builds.

### Three-hour Google Drive stress test, builds 19 and 20

On 18 December 2026, two independent mounts on one Mac shared a private folder on a live Google Drive account for **3 hours 4 minutes 37 seconds**. Each client used its own process, encrypted configuration and cache. A local tunnel cut one client's HTTPS traffic during a large upload. The other client and the Mac stayed online. The clients took turns going offline.

Each round forced an isolated instance of the installed app to quit with saves pending. The test also killed the storage helper, checked the local payloads and started the mount again. In rounds 2 and 5 the helper died during a retry, after about 16 MiB of traffic. In the other rounds it died before reconnection. Recovery times below run from restoring the connection until both queues were confirmed empty. Full readback took additional time.

| Round | Build | Large file, approximate | Outage | Queue recovery | New save late in outage |
|---|---|---|---|---|---|
| 1 | 19 | 128 MiB | 6 min 30 s | 2 min 3 s | Accepted |
| 2 | 19 | 256 MiB | 16 min | 7 min 12 s | Accepted |
| 3 | 19 | 512 MiB | 30 min | 6 min 20 s | Open timed out. Retried from source online |
| 4 | 20 | 512 MiB | 39 min | 5 min 19 s | Accepted in 2.017 s |
| 5 | 20 | 256 MiB | 23 min 20 s | 3 min 28 s | Accepted in 0.014 s |
| 6 | 20 | 128 MiB | 1 min 30 s | 1 min 37 s | Accepted in 0.012 s |

**What failed.** During round 3, the attempt to create a new file after 29 minutes offline timed out before the bytes reached the mount. Previously accepted saves remained intact. The test kept its generated source and submitted that file again after reconnection. A controlled 12-second stall in the Drive listing reproduced the delay. Build 20 lets Finder use an existing listing after a two-second wait while the refresh continues. The controlled create fell from 13.8 to 2.0 seconds. The live retest succeeded after 38 minutes 20 seconds offline. Run `python3 Scripts/test-google-drive.py` for the local regression test.

**Data checks.** In every round both clients edited the same file while one was offline, then edited another file simultaneously while both were online. All 12 pairs produced one original and one conflict copy. Both mounts read back the expected versions and the full large files. A separate Drive listing verified 43 unique payload filenames and matching SHA-256 checksums for 1,999,012,575 bytes, excluding 30 Finder metadata files. Neither client had pending writes at eject.

The test covered ordinary binary files, explicit remounts and controlled connection loss. It did not test power loss, damaged caches, two physical devices or unsaved changes in an editor. These measurements describe this connection and account.

### Build 19 and earlier development checks

These tests used two independent helper processes on one Apple silicon Mac. They accessed the same temporary folder on a live Google Drive account through separate mounts, encrypted configurations and caches. A local tunnel interrupted one client's Google HTTPS connections without turning off the Mac's network. A separate client compared the generated bytes and the checksums reported by Google.

- **Long outage and restart.** The first run disconnected one mount for 607 seconds. The app was terminated while saves were pending, and the helper was killed after ten minutes. Five queued files remained on disk, including an empty file and a conflicting edit. The original build left a stale NFS mount that required manual detachment. Restarting with the updated helper recovered the five files and preserved the competing edit in Drive.
- **A change during upload.** Earlier attempts with generated data exposed silent overwrites between the last check and the upload. A diagnostic build paused at that point for ten seconds. A second client completed its edit during the pause. Comparing revision IDs before and after upload recovered the intervening bytes. Both versions matched independent downloads.
- **Simultaneous saves.** Build 18 kept both edits but duplicated the conflict copy and its Finder metadata. Build 19 started two saves to the same file within 0.1 ms of one another. Both clients saw both 65,536-byte payloads. Google reported a single original and one conflict copy with the expected SHA-256 values. The two queues emptied in about 8 and 11 seconds.
- **Installed build 19.** The test cut one client's network during a 16,777,299-byte upload for 311 seconds. Both clients edited the same file. An isolated instance of the installed app was force-quit and relaunched while the first client had unsent data. Eject was blocked. The three pending files still matched after 305 seconds and after killing the storage helper. Starting the mount again detached the stale volume and replayed the queue. The queue emptied 37 seconds after reconnection. Both mounts returned the interrupted upload, the new file and both competing edits byte for byte. The final provider listing had 25 generated files with matching SHA-256 values and no duplicate names, plus Finder metadata.

These timings are observations from a single account. The tests do not establish a maximum sync delay, a lossless guarantee or behavior on two physical devices. They did not simulate loss of power or destruction of the cache.

The automated Google Drive fixture also checks simultaneous creates, offline edits, an intervening revision returned out of order, quota, incoming replacements with identical timestamps, and an update preserving the original file ID. Run `Scripts/test-google-drive.py` to reproduce those checks without a live account. The packaged helper check also kills a test helper with an unsent file and verifies recovery through a new mount.

### Earlier build checks

On 18 December 2026, a live Google Drive test used the installed helper, an existing connection and a private test folder. An independent connection read and wrote the generated files directly without using the Finder cache. The test interrupted only the mount's HTTPS connections. The rest of the Mac stayed online.

- Build 16 retained old bytes for an incoming 4,097-byte replacement with the same modification time. Build 17 uses the Drive checksum to distinguish revisions in the sub-millisecond part of Finder's timestamp. The stored Drive time stays unchanged. Two replacements appeared automatically in about 10 and 6 seconds, measured from the start of each remote upload.
- During a 23-second outage on build 16, a new file and an edit were saved through the mount. Both 3,145,735-byte saves matched independent downloads after the recovery refresh. A file added directly to Drive during the interruption also arrived on the Mac.
- On build 17, the connection dropped during an active 16,777,235-byte upload. After the directory refresh interval expired, cached files remained readable and a 2,097,325-byte edit saved offline. Both recovery copies matched their originals and Floppy blocked eject. After 23 seconds offline, the helper retried automatically. An independent Drive edit appeared within two seconds of reconnecting and the queue drained in 19 seconds. Independent downloads matched the original bytes and SHA-256 digests.

The final build 17 check ejected the volume, started a new mount with an empty cache and read all six files from Google. All six SHA-256 checksums matched. These timings describe one Mac and one account.

Build 16 passed same-size external edits during a single mount with local folders and a temporary HTTPS WebDAV server. Tests covered a file at the protected root, bidirectional renames and deletes, atomic replacements, sparse seeks, a denied upload, exporting an unsent copy, restoring write access and replay after an external eject. Run `Scripts/test-cloud-drive.sh`, `Scripts/live-local.py --drive` and, after building, `Scripts/test-cloud-drive.sh --packaged`.

`Scripts/test-google-drive.py` builds a disposable helper pointing the Google Drive backend at a local API fixture. It checks the change feed, quota accounting, a replacement with identical size and timestamp, a dropped connection during a folder refresh, a Finder update preserving the original file ID and a newly created document. It uses synthetic tokens and makes no live Google consent request. The following hosted-account results are from earlier testing.

On 18 December 2026 an isolated test on the free Box Developer account completed browser consent and code exchange through the hosted Worker with local Box client key access disabled. The test verified the service endpoint and absence of a Box client secret in the configuration. It forced access token expiry twice and verified both renewals against Box. The test used Floppy’s CloudDisk code and the bundled helper with a separate encrypted configuration. In a new private folder, a 2,097,325-byte upload matched on the Finder volume. A 2,097,361-byte in-place edit and a new 36-byte file matched independent downloads byte for byte. After ejecting, the test changed the original remotely and read the new 56 bytes through a fresh mount. Both ejects completed with zero pending saves. The test removed its files and folder. This test did not cover long-term inactivity, enterprise policies or signing in from the installed app’s saved account list.

On 18 December 2026 the dedicated Microsoft client passed real personal OneDrive sign-in and two-way synchronization. An isolated integration check used the same authorization, storage, mount and eject code with a temporary configuration key. It compared a 2,097,325-byte incoming file, a 2,097,361-byte edit and a new 36-byte file with independent provider reads. All bytes matched. An independent 56-byte update was visible after remounting. Both ejects finished with zero pending uploads. The generated files and private test folder were removed. This covered one personal account. Work or school accounts, background renewal after expiry and the installed app’s sign-in button still need separate checks.

On 18 December 2026 an isolated live Dropbox test used Floppy’s actual sign-in, encrypted configuration, helper and Finder volume code. The test used a temporary encryption key and one private folder. A 2,097,325-byte file uploaded independently matched on the volume. A 2,097,361-byte edit and a new 36-byte file matched independent Dropbox downloads byte for byte. An independent 56-byte edit matched after remounting. Both ejects finished with zero pending uploads and the generated folder was removed. This did not exercise long-term token renewal or launch the installed app’s sign-in button.

On 18 December 2026 one registered tester completed Google Drive consent with Floppy. A 2,097,325-byte upload through the mounted volume matched Google’s SHA-256 and MD5 checksums. A file uploaded independently in Drive matched on the mount. Updating it through the mount changed the original Drive file without changing its ID, and both hashes matched again. After ejecting, a second Drive edit changed the file to 76 bytes. Floppy remounted the saved account after relaunch and read the new contents with the expected SHA-256. Eject completed with zero pending saves. The generated folder and its macOS sidecar went to Drive Trash. These tests used a private folder containing generated files. macOS can create AppleDouble sidecar files alongside synced files. Only the two virtual-root Finder metadata paths `.DS_Store` and `._.DS_Store` are excluded from the eject guard.

After the Production switch a fresh grant mounted successfully. Finder duplicated a pre-existing 63-byte file. Both copies matched the same SHA-256 checksum on Drive. An edit through the mounted volume changed the original to 104 bytes. Its Drive ID stayed the same, the remote SHA-256 matched and the app ejected with zero pending uploads. The check covered one Google account. It did not measure refresh behavior over a week.

The scripted checks use only disposable data. **Scripts/test-cloud-drive.sh --auth-only** checks all four Drive browser handoffs with the real helper and checks the client IDs, delegated scopes and PKCE parameters for the relevant providers. Google uses a fixture ID by default. Run **Scripts/test-cloud-drive.sh --packaged --google-sign-in** with **FLOPPY_DIST** set to a configured Mac build directory to check the signed app’s Google registration, Drive scope, offline access and loopback redirect. The test stops at the local redirect before any consent or account change. The Box check uses the registered public ID, verifies the service endpoint and fails on any attempt to read a local Box client key. The checks reject a missing Box ID or invalid Microsoft registration. It verifies a failed login leaves saved accounts unchanged and cancels an active sign-in. It stops before visiting the remote sign-in pages. **Scripts/test.sh** exercises a simulated Nextcloud login and the publisher-configured Google Cloud Storage flow. Run **Scripts/test-cloud-drive.sh** on a trusted Mac. This mounts two isolated folders through the real helper and tests sparse reads, writing, the 4K clip, Spotlight, external eject, pending write replay and disconnect. **Scripts/live-local.py --drive** adds a temporary HTTPS Apache WebDAV server with generated credentials and a temporary certificate. This optional harness requires MinIO and uses a temporary Keychain entry for the server. No hosted account is needed.

The checks exercise the filesystem and Core Spotlight APIs. The local folder tests alone cannot certify browser consent, provider-specific object semantics, Finder sidebar preferences, a GUI search click, a physical reboot or any external editing suite. The 4K fixture is a short generated video. The sparse seek test uses a separate 512 MiB file. A second test pads a short 4K movie to 40 GB with a sparse QuickTime free atom. It checks metadata access, first-frame decoding, a distant read and exclusion from complete offline files. The HTTPS run checks the actual response sizes in the WebDAV server log. See [measured results](#streaming-and-cache-tests). The packaged check also tests indexing, querying and removing a unique entry with the actual Floppy bundle identity.
