# Floppy for Windows x64 · 1.1.0-rc.5

Use Floppy-Setup-x64.exe for a per-user installation or extract the entire
Floppy-Windows-x64.zip and open Floppy.exe in its folder. Keep the other
files beside it. The desktop app requires neither Node nor Go. This is a
release candidate. This build is unsigned and has not been qualified
on physical Windows PCs or live cloud accounts. Try generated files and
keep independent backups. Billing and online activation are disabled in this build.

## Keyboard and Narrator guide

Press **Ctrl+Shift+K** or choose **Explore Floppy** to browse tools by heading.
Type a task such as “duplicates”, “battery”, “theme” or “PDF”. Narrator can
read the result count and first match. Enter opens that result. Escape
closes the guide. **Ctrl+Shift+I** announces the current page, scan progress,
saved scan dates and available space.

**Ctrl+,** opens Settings in the current window. Use the arrow keys to switch
sections. Choose **Done** or press **Ctrl+[** to return. Appearance follows
Windows by default, with **Retro Beige** in light mode and **Emerald** on black
in dark mode. Choose Edit light theme or Edit dark theme to set either palette
independently. Use the arrows and Space to choose Emerald, Ocean, Jade, Iris,
Pastel, Rosewater, Classic or Retro Beige. On the disk chart, arrow keys select
a category and Enter opens it. Settings → Storage controls graph depth, bars
and the Space Map view.

Press **Ctrl+Shift+Space** while Floppy runs to open the Action Ring on the
display with the pointer. Tab switches between Quick Actions and Desktop
Utilities. Use the arrows and Enter or keys 1–8. Escape or the shortcut
dismisses it. You can also drop local files on the ring. Use Settings →
Desktop to change or disable the shortcut. Earlier shortcut choices are
preserved.

Select the system tray icon for **Shortcuts**, **Activity** and **This PC**.
Use the arrow keys on a tab. Activity lists pending work, requests and up to
six recent actions. In All Activity, filter completed records by 7 days,
30 days or all time. Unfinished work stays visible. This PC shows available
sensor readings and a minute of CPU, GPU and RAM trends while open.
Pause holds the current readings. GPU figures use available 3D engine
counters. Some PCs do not report these or battery health. Customize the
opening tab, gauges, update interval, tooltip and shortcuts under Settings →
System tray. Right-click the icon for the native menu and Quit.

**Free space history** is available in tray Activity or Settings → Storage.
Switch between minute, hourly and daily views. Daily bars span the low and
high with a dot for the last reading. Focus the graph and use the arrow keys
or the reading buttons. Read summary repeats the change and selected value.
Gaps indicate missing readings. Turning recording off clears this local
history. Saved scans and activity receipts have separate controls.

## First steps

- Choose **Quick Scan** to review local files in Desktop, Documents, Downloads,
  Pictures, Videos and Music. Excluded and known cloud folders are skipped.
  Use **Scan profile** to pick a subset or Ctrl+O to choose one folder.
  **Scan This PC** covers accessible folders in your user profile, including
  custom folders. It skips app data, hidden dot folders and common dependencies.
  Progress estimates weight top-level entries and can pause on a large folder.
  Pause, resume or press Escape to cancel. When leaving a scan, choose
  Continue in Background or Abort and Leave. Check **Suggested next steps**
  in Free Up Space before deciding what to do.
- Under **Settings → Files**, choose a launch scope and whether to compare
  matching local files. Completed scans reopen by default. Each scope has a
  separate snapshot, including duplicate groups. Floppy also keeps the last
  disk measurement and app inventory. These snapshots store paths, dates,
  sizes and results under your local Floppy profile. They exclude file contents,
  OCR text, clipboard data and previews. A saved result may be out of date.
  Choose **Refresh scans** to measure again. Clear saved scans or turn off
  reopening to remove the snapshots. Existing activity receipts, change
  history and the optional search library are separate.
- In **Settings → Appearance**, choose System, Light Mode or Dark Mode.
  Floppy follows Windows motion and contrast settings. Settings → Desktop
  also has a Reduce motion control.
- Open **Starter** for clipboard, capture, focus and playback controls, **Studio**
  for documents and media, or **PC care** for system status and storage review.
  Search with Ctrl+F, open commands with Ctrl+Shift+P or connect a folder or vault with Ctrl+K.
- In Files, open Library and review to index selected documents and images.
  English OCR runs locally. Source labels are hints from download metadata.
  By default the text lasts for the scan. To search across scans, enable
  Save encrypted search text and source labels on this PC before indexing.
  Use Search saved text to find matches or clear the library. The library
  holds up to 5,000 files and 48 MiB of encoded text records. Changed or
  unavailable files cannot be searched. Local paths and scan history remain
  on disk. Forgetting a scan also revokes overlapping file grants.
- At narrow widths use Menu to choose a workspace or disk. A locked keeper
  can follow a renamed file on the same disk after a matching rescan.
  If the original disk is missing, reconnect it before reviewing duplicates.
- Select up to 20 files for Quick Actions. Use All actions for a
  searchable list and pin the commands you use most. Some commands
  require compatible file types or a single source folder. Starter has
  an action wheel for use without a selection. Settings offers a global
  shortcut, a single-file command in Explorer's classic menu and Send to
  shortcuts. On Windows 11 the classic menu may be under Show more options.
  Open All actions to search commands and customize the wheel by file type.
  Try Explain file to check the owner, disk allocation and rebuild cost.
  Use the shelf for drag-out, relinking and verified copies to favorites.
  Switch between list and grid and save collections for a scanned folder.
  Use Ctrl+C and Ctrl+V for up to 20 local files. Review the destination
  before copying. Ctrl+Shift+N creates a folder after a name check. Escape
  clears a selection. A folder sent to Quick Actions is scanned only if
  you choose Open in Files. The global shortcut can also open Commands,
  Starter or the foreground Explorer selection. The last option asks Explorer
  for up to 20 items only when pressed. An empty selection opens Starter.
- Start with Review Copy. In Activity, restore the verified copy to another
  folder and compare it before considering any removal. Put Back depends on
  a matching Recycle Bin entry. Windows can empty the bin independently.
- In Free Up Space choose the disk you want to help. Set a goal and review
  the proposed files. A copy keeps the original. A move to the Recycle Bin
  still uses disk space. Estimates exclude unknown allocations and links.
  Floppy never empties the bin to meet a goal. Optional low-space alerts
  wait for sustained pressure. For duplicates, lock a keeper and review
  exceptions before choosing individual files to recycle. When a planned
  move is blocked, save and close the file in the app Windows identifies.
  Use Try again to recheck the plan or Skip to leave that file in place.

If a locked duplicate has moved, scan its new folder. A unique match on
the original volume must have the same file identity and digest. For a lost
disk, use Make keeper on a matching copy. Review both paths. An unsuccessful
verification leaves the previous lock intact.

On a signed Windows 11 installation with the matching signed extension,
Settings can register or remove the Quick Actions package for this user.
This local unsigned candidate includes the classic menu, Send to and
Explorer selection controls. It omits the signed extension.

## Cloud Drive and recovery

RC5 includes the Google desktop registration. Open **Cloud Drive → Add Account**
and select **Google Drive**. Confirm the
account name and review full Drive access in your browser. You can reopen
the browser or cancel during sign-in. After connecting, use **Accounts**
to manage providers, **Local storage** for cache and offline copies,
**Explorer & search** for drive letters and search, and **Workspaces**
for media and project tools. Check pending saves before ejecting.

In Review plan, compare eligible destinations by preference, matching prior
receipts, recent verification, estimated time and room after reservations.
The time estimate uses a recent completed upload on that account. Conditions
may have changed. A previous receipt does not prove the cloud file is still
there. Recheck reads the saved revision and compares its digest. A new
upload always receives a separate destination.

Activity shows batch details after a restart. Only unstarted items can
enter a fresh copy review. Resume queued jobs separately. Inspect both
locations for interrupted moves. A finished upload never authorizes Floppy
to replay a move. Dismissing the batch preserves individual receipts.

Install WinFsp separately from https://winfsp.dev/rel/ to mount a drive.
Applications on the PC can access mounted files and deletions can sync.
Set a fixed drive letter for WinFsp shortcuts. Identify a personal account in
Cloud Drive before using the planner. Work and unassigned accounts stay
out of automatic placement. A local or synced folder cannot prove that
a provider stored the bytes. Keep an independent copy before travelling.

To change the letter, close open files and finish all queues. Floppy pauses
a clean drive, mounts a writable trial and checks every account folder.
A successful switch keeps an active drive mounted. An unmounted drive
returns to that state. After a failed check Floppy tries to restore the
previous letter. If a trial has pending writes, finish them before ejecting.
Use
History to review a rollback. Old shortcuts retain their original targets.
Do not follow them if that letter has been reused. After mounting, use
Activity to verify the bytes and create a separate shortcut alongside an
unchanged Floppy shortcut. Reopen on drive checks the mounted bytes against
the receipt and reveals the file in Explorer. This can fill the local cache.

Browse an account and choose Save names for search to keep
the immediate folder listing on this PC. Search saved names works offline.
It stores folder paths and names with an account reference and timestamp.
Snapshots expire after seven days. Forget them earlier from the search
panel. Check the live folder to take action. Revocation may be invisible
until the next request. A failed folder listing clears that account's index.

Close open files and wait for saves. Direct transfers, browsing, account
changes and placement can pause a clean mount and reconnect afterwards.
This affects every mounted account. Direct operations on separate accounts
can run together during a shared pause. Recovery checks up to four accounts
at a time and respects account grants, pause states and server deadlines.
Check drive status afterwards. If an
upload loses its confirmation, Floppy tries to verify the existing remote
object before asking you to intervene. Keep the original. Upload verification
downloads the bytes again. Resume unfinished work from Activity. Supported
providers use encrypted checkpoints. If a transfer cannot be reconciled,
check the exact remote path and keep the original. Do not clear the cache.
A complete cached edit can be copied out from Cloud Drive, even offline.
Use Recovery only on a connected account to suspend automatic upload
retries, new uploads, mounting and provider cleanup. Queued jobs stay intact.
Direct downloads and offline restoration remain available. Enabling writes
again can resume queued uploads. To save a fully verified stage to another
folder, use Save a copy in Activity. This leaves the original job queued.
The tray reports transfer progress and lets you stop an active transfer.

### pCloud and Drime

Use Add Account in Cloud Drive. For pCloud, authorize access in the browser.
Floppy uses the account's US or EU region. For Drime, enter a registered
public desktop client ID to sign in through the browser or enter a personal
API token. Leave the workspace ID blank for personal storage. Enter a
numeric workspace ID to connect a work area. Use Sign in again to renew the
same identity. A different region, user or workspace requires a separate
connection. Never enter an account password in the token field.

Both providers support browsing, name search, quota checks, verified copies,
offline snapshots, WinFsp and Cloud Files. For an older Direct Cloud account,
finish outstanding jobs first and use Enable drive support to verify the
existing connection. Floppy keeps the account and receipts. Check ownership
before marking an account Personal. Drime workspace connections and detected
pCloud business accounts stay out of personal placement.

Nonempty uploads to Floppy Archive use protected recovery records. A pCloud
upload interrupted before the complete body was sent can restart at byte
zero. After an uncertain finish Floppy checks the exact name before deciding
whether it is safe to continue. Drime resumes confirmed multipart checkpoints
and obtains fresh upload links. A lost publication response triggers a check
of the existing object. Keep the original if a check fails. Use Cloud space
to review file size and open the provider site for sharing or trash changes.
Check the account in your browser before acting. Test with disposable data
until the providers have been qualified on live accounts.

In Direct Cloud, Keep Offline downloads a complete version and reads it
again to verify the bytes. Paused pins reserve space until you finish or
forget the transfer. A read-only snapshot is independent of later changes.
Restore it from Activity without signing in. Removing a remote snapshot
requires the same account and a new readback of the original. If a check
fails, keep the snapshot. Forgetting a transfer leaves staged bytes on disk.

### Cloud Files on a test PC

On a disposable Windows PC with a fixed NTFS disk, open Cloud Drive and
choose Cloud Files on each eligible account you want to connect. Finish
transfers and pending saves first. The first connection pauses the entire
WinFsp drive. Links using its drive letter need that drive again. Each
account has its own folder, preview policy, saved versions and reconnect
state. The same file name can appear independently in different accounts.
Browse and use Add placeholder on
supported documents, images or media with a stable remote revision.
From verified uploads can bring a previously uploaded file into this
folder after another complete remote readback and revision check.
Floppy creates a separate folder under %LOCALAPPDATA%\Floppy. Link this
folder scans nested folders in batches and checks again after 15 minutes.
An individual Add placeholder uses the file name. A linked folder retains
its relative path. Changed cloud revisions receive separate names. Empty,
ambiguous and unsupported items stay out of the root. Review skipped items.
Unlink stops checks and leaves the existing copies. Keep Floppy running
for on-demand reads. Background
search and preview reads are limited by default. Other software can still
cause downloads. Windows badges and driver behavior need field validation.

Keep on this device downloads the content and independently reads the
remote version to compare its SHA-256 digest with the local bytes.
Allow for twice the file size in network traffic and a 1 GiB write reserve.
Use Verify pin after an interrupted check. Confirm Available offline and
test the file before disconnecting. Unpin separately before Free up space.
Manage clean cache optionally releases older, complete, unpinned copies
above the cache limit after a revision check. It leaves partial downloads
and edits in place. A separate 16 MiB memory cache reuses recently read
ranges for up to 15 seconds under the same account, grant and revision.
Local status shows 75 files per page. Leave Floppy running for pending
checks after a restart. Free Up Space shows up to 100 complete, clean,
unpinned downloads with measured allocation on the selected disk. Review
them per account. A changed file or revision blocks release.

With native folders active, use Move to Cloud Files on a connected personal
account. Floppy reads each uploaded file back twice and verifies the native
placeholder and shortcut before sending the original to the Recycle Bin.
Verify and reveal in Activity checks the cloud copy and the mapping again.
A copy can still go to another eligible account without moving the original.

Save version writes an edited placeholder to a separate Floppy Archive
location on the same account. Automatic saves require explicit opt-in
and include existing changes. Each save stages the file, verifies the cloud
copy and checks the local bytes before reconnecting the placeholder to
the new version. A failed check keeps both copies. Review Activity and use
Retry version or Keep both. Deletions, unrelated files and replacements
created by some editors stay local. Export every
edited copy and verify it before switching back, changing an account,
uninstalling or downgrading. Disconnect this folder leaves its registration
and contents in place. Other connected native folders continue working.
Finish each queued version or retain the stage separately first. When the
last folder disconnects, Floppy attempts to restore WinFsp if it was mounted
before the switch. Reconnect the same account to use this folder again.
Avoid moving or replacing the root. Disconnect every native folder before
downgrading to a build that only understands one account.

Closing the window can leave Floppy in the tray. Quit from the tray or
Settings. Windows protects the cloud configuration key for your user.
Accounts, session files, unencrypted metadata, cached files and offline
copies stay in %LOCALAPPDATA%\Floppy. Keep this folder intact, especially
when transfers are pending. Store vault recovery kits separately and keep
each encrypted share key. A lost key may make a file unrecoverable.

Run floppy-recover.exe VAULT KIT --verify with absolute paths. Replace
--verify with a restore folder to recover files. The offline reader is in
resources\app\app\assets. Agent access starts disabled. Supply a current
grant to floppy-agent.exe for local proposals or use --preview --json for a
read-only list. Review changes in the desktop app.

## Windows differences

Studio saves separate copies. Review every resized or masked image at
full size. Text and face suggestions can miss private information. Separate
subject samples multiple edge colors and softens the cutout boundary.
Guided cutout uses Keep and Remove points. Click the image or enter pixel
coordinates. Clear points before changing geometry. Choose PNG to keep a
transparent background. Remove color samples the top-left pixel. Only Mask covers
private details. Arrows, outlines and highlights are annotations. Use pixel
coordinates or drag on the image. HEIC input and output depend on installed
Windows codecs. Check the reopened preview and actual size before saving.
HEIC and JPEG flatten transparency to white.

Protect a PDF or unlock a separate copy with the current password. Store
passwords independently. Compact PDF rasterizes pages to fit a KB limit.
Editing can flatten fields or invalidate digital signatures. A drawing is a
visual mark. Check OCR and print at actual size. Split PDF creates one
output per page or per range such as 1-3,4,5-7. Page PNG exports a
separate image for each selected page in order. These exports allow up to
200 pages in total. Check Activity for completed outputs after a stop.
Office imports preserve selected headings, spreadsheet rows and slide
boundaries. Complex formatting, images, formulas and charts can be lost.
For trusted files, Preserve Office layout opens a temporary copy in
%ProgramFiles%\LibreOffice\program\soffice.com with a fresh profile.
Links, macros, fields, formulas, embedded objects and unsupported image
types can prevent conversion. If unavailable, leave this option off to
use built-in conversion. Review the PDF before sharing it.
HTML import and editable DOCX export are text based. Review GST, service,
estimate and receipt drafts before use. Add up to 12 items with whole
quantities, prices and per-item tax. Check the currency, tax split and
rounding before sharing. Save editable draft writes an unencrypted
.floppyinvoice file including any QR text. Keep sensitive details out
of the QR field. Reopen drafts from Studio and save a separate PDF.
Local PDF conversion, invoice
fields and watermarks include Noto Sans fonts for Latin, Cyrillic, Greek,
Devanagari, Bengali, Gujarati, Tamil, Telugu, Thai, Kannada, Malayalam,
Gurmukhi, Odia, Sinhala, Khmer and Lao. Check complex script
placement, field length and line wrapping. Unsupported glyphs stop export.
Recognition is English and form text has a more limited character set.
WebM clipping is built in. For other video, audio and similarity tools,
install a trusted FFmpeg and FFprobe pair under %ProgramFiles%\FFmpeg\bin.
MP3, Ogg Opus, MKV and H.264, HEVC or AV1 exports require matching encoders.
Inspect exports for timing, tracks, captions and color changes.

PC care has a compact Status widget. It samples visible readings every
ten seconds. Escape closes it. Unavailable sensors show as unavailable.
Under Applications, Review and Data and startup show matched helper
processes, startup entries and dedicated caches. Shared installation paths
can include unrelated apps. Startup impact shows slow-start events when
available. Median and peak times describe reported delays only. Confirm
with Task Manager. Expand project folders for the largest components and
use Maintenance settings for Windows repair and update options. In Package
inventory, narrow by manager or search package and environment names.
Directories can outlive an installation. Confirm changes with the manager.
Verify system files and Scan component store request elevation for a
Windows diagnostic check. Neither action applies repairs.

PC care checks known cache locations. Scheduling only produces a preview.
Use Installed apps for repairs and removal, then recheck the registration.
A folder archive cannot restore services or registrations. Startup changes
move only eligible user-owned shortcuts. Restore them before uninstalling.
Browser privacy checks read database size and date. Docker usage is read-only.
The history audit checks a chosen text file for patterns and can miss secrets.
Only reviewed counts can be exported. Project evidence checks tracked
dependency locks and potential build activity. No dependencies are removed.
The optional WinGet update check may refresh catalog data over the network.
It leaves installation and source agreements to you.

Starter's optional text history is separate from Windows Clipboard History.
It expires in 15 minutes and clears on lock or sleep. Sensitive text filters
can miss secrets. Leave it off when working with confidential material.
Use Earlier or Later to reorder queued items. Copy next places one item
on the Windows clipboard. Forget removes it from the queue and history.
The optional Floppy Tabs companion can compare exact web addresses in the
current window after title access is granted. Revoke access in the panel.
Review any edits before closing a tab in the browser.
Open Windows privacy and clipboard settings separately to manage OS data.
Windows Security handles malware scans.

For mail, use the mail app or enter your provider's trusted IMAP hostname
and app password for a session of up to 15 minutes. Use only a disposable
test mailbox. Review headers in batches of 200, up to 1,000 per review.
Filter by sender, subject, age, size, read status or star. Hidden selections
are cleared when filters change. Review up to 20 messages at a time. If
the server changes message order while paging, refresh before continuing.
Refresh latest headers returns to the newest
page and clears the selection. Unsubscribe destinations stay inactive until reviewed. Opening a link can
identify you or change subscriptions. Simple email links open a draft.
Check the recipient separately. A confirmed move changes
the server mailbox on all devices. Restore during the same session while
the messages remain available. A disconnect or lock ends the session and
clears its restore list. Inspect both folders in your mail app if a move
is interrupted. Remote mailbox size never counts toward free disk space.

In Settings, Preview offers and seats is a local simulation. Optional Local
trial counts use receipts only from the moment you start. Reopen on drive
on the move receipt counts a verified read. Restore cloud copy or Put Back
counts once per move. Week four requires earlier and later file activity.
Export writes totals only to a selected folder. Stop and clear leaves the
receipts and any exported reports in place. Nothing is sent to Floppy.

## Updating or removing the installed app

Floppy checks GitHub on launch and every six hours while running. Choose
**Update available** or **Settings → Diagnostics → Check for Updates**.
You can turn off automatic checks there. Windows notifications can also
open the update prompt. Choosing **Later** leaves the current app untouched.

Finish transfers, export pending edits and eject mounted drives. Choose
**Update and restart** to download the installer and verify its size,
SHA-256 digest and Floppy release signature. Setup waits for the app to exit
and restarts the per-user installation. Updating from a portable folder
installs the per-user app and leaves the original portable copy intact.

Setup keeps the old program folder at %LOCALAPPDATA%\Programs\Floppy.previous.
Older backups get a timestamp suffix. Check them before removing old copies. Do not share a data folder between
simultaneously running builds. Retain a backup before trying a downgrade.

- Floppy-Setup-x64.exe --rollback restores the saved program folder and
  keeps the replaced build as Floppy.newer.
- Floppy-Setup-x64.exe --uninstall parks the program files in Floppy.removed
  and removes recognized Floppy shortcuts, menu and startup registrations.
  Keep the separate data directory, vaults and recovery kits.
- For a portable copy, disable its integrations and revoke grants in Settings
  and Agents before quitting and moving the extracted program folder.
