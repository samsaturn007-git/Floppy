# Mac M3 · Make room and Cloud space

**Implementation and local exit demonstration complete on 30 December 2026.** This Apple silicon development build was tested on an M4 Mac with 16 GB of memory. The [M2 field gates](Mac-M2-Field.md) remain open for hosted accounts and dedicated hardware. The results here cover a local development build, two real loopback servers and provider simulations.

## Try the planner

1. Open **Overview → Make room** or use **Free Up Space**. Choose a disk, enter a target in decimal GB and choose **Plan**. If necessary, use **Change folder** to select a folder on that disk. The default target is 10% of capacity, bounded by 15–50 GB and the size of the disk.
2. Review the clean downloads first. **Remove downloads** releases local cache. Reopening can require a network connection. Offline snapshots, unsent edits and conflicts remain protected.
3. Expand a project folder. Select an individual export, inspect its path or use Quick Look. **Keep here** clears a selection. **Never suggest** persists the exclusion. Show excluded files to see why other items were skipped.
4. In **Account policy**, classify each account as personal, work or blocked. Unknown accounts are excluded from automatic suggestions. A work account requires an explicit grant for the scanned folder. Choose a preferred drive or set a lower per-file ceiling if needed.
5. Check the available quota after queued jobs, reserve, upload and full readback traffic. Enter a connection rate in Mbps to estimate time. Choosing another external disk offers a verified copy while keeping the original.
6. **Copy & Verify** is the default. **Move & Keep Shortcut** shows each changed path and the Trash consequences. With **Test reopen first** selected, the Finder check defaults to **Keep Both**. A move requires an additional explicit choice. Floppy never empties Trash to reach a target.
7. Use **Activity** to show the cloud file, keep a verified offline snapshot, restore a copy or put back a tracked original. Put Back preserves the online copy. An occupied path requires a separate decision, and only an unchanged Floppy shortcut may be removed.

## Journey A results

The [binding example](ProductResearch.md#storage-expansion-specification) uses decimal GB. The window and the arithmetic checks use controlled capacity inputs. The 18 GB export and 5 GB cache values are simulated. The demonstration did not move the owner’s files or alter their free-space target.

| Step | Result |
| --- | --- |
| 256 GB disk with 9 GB available and a 30 GB target | 21 GB needed. No other volume or provider quota is added. |
| Select 5 GB of clean downloads | 14 GB estimated after removal. 16 GB still needed. |
| Review the 18 GB export | Travel has only 12 GB. Studio has 100 GB but lacks permission for this folder. Personal has 50 GB with 4 GB queued. Its remaining 46 GB covers 18 GB plus 1.8 GB reserve. |
| Copy or move | Either path requires about 36 GB of traffic. Copy leaves a 16 GB shortfall. Move puts up to 18 GB in Trash. After release the maximum estimate is 32 GB. |
| Change quota during review | A drop from 50 to 49 GB still fits but invalidates approval. No worker or Trash operation starts. A 23 GB reading fails the reservation check. |
| Edit the source during verification | The new local contents remain in place. No Trash record is created. Dropping the export restores the 14 GB forecast. A separate test covered edits during the optional Finder check. |

The runner also used real files for sparse allocation, APFS clone accounting, open handles, physical deduplication, active projects, pins, keepers and recent use. It verified policy persistence, folder-scoped work access, stale quota, per-file limits, ranking and volume isolation. The planner remeasures free space. Private allocation estimates cannot predict when APFS snapshots or Trash will release blocks.

## Cloud space

**Cloud space** is a separate account-level review. **Check files** reads names and sizes. Same-size files are candidates only. Comparing a pair requires consent to read both full files and checks versions on both sides of the read. A keeper must be distinct and still have its reviewed version after eject. A conditional provider request protects the selected revision. Independent online changes to the keeper remain possible after the last check because the two objects have no common transaction.

**Local downloads** separates unpinned cache, verified offline snapshots and partial downloads. The live cache owner verifies the reviewed metadata and refuses an active or dirty entry. Snapshot removal checks the saved digest and rejects open or edited copies. Older snapshots without a stored digest require an online comparison first. Offline planning deducts existing snapshots and pending downloads and leaves a 1 GiB local reserve.

Online removal warns that changes propagate to other devices and collaborators and may return no quota. It checks the account and version, protects Floppy archives, pins, conflicting edits and partial downloads, and requires a stopped writer. A durable receipt starts as unconfirmed. Lost replies require a fresh review. Floppy does not automatically retry removal. Use the provider’s controls for iCloud and third-party sync roots.

| Adapter | Review and limit | Evidence |
| --- | --- | --- |
| Google Drive | Trash only with owned, unshared, trashable metadata and a suitable ETag | Synthetic API through the pinned backend |
| OneDrive | Conditional recycle request for a regular item in the connected drive. Remote and explicitly shared items are excluded. | Synthetic API through the pinned backend |
| Dropbox | Unshared file ID and exact parent revision | Synthetic API through the pinned backend |
| Box | Owner, parent and revision required. Treat removal as irreversible because retention varies. | Synthetic API through the pinned backend |
| Nextcloud | Owner, delete permission, file ID and strong version required. Permanent-loss warning and separate confirmation. | Local Nextcloud 33.0.12 over TLS |
| WebDAV | Ownership unknown. Requires a strong ETag and a failed nonmatching HEAD precondition. Permanent-loss warning and separate confirmation. | Local Apache over TLS |

The desktop uses conservative file limits of 100 GB and 250 MB for Box. A provider can impose a lower limit. A recent quota report cannot guarantee write permission or an independent read. The transfer must actually complete its write, full readback and Finder check before it can retire an original. Prior verified receipts influence ranking only. The planner does not reuse an older receipt as permission to retire a file.

## Verification record

- The [room checks](../Scripts/RoomChecks.swift) passed with 202 window layouts and 170 panel checks across light and dark appearances. The first Overview change introduced 33 points of extra scrolling. The final controls sit inside the existing storage banner. The unchanged short-window check passed. Settled bitmap draw measured 30.74 ms median and 94.37 ms p95, excluding layout and animations.
- The final app suite passed 55 checks. Image, video and audio similarity fixtures also passed. The placement stress suite passed 700 forced process exits, source mutation during readback, cancellation, Keep Both, stale-worker rejection and Put Back after relaunch.
- Real mounted tests covered pending-write refusal, clean eviction, direct readback, reopening, budget, partial resume, edited and open snapshot refusal, older snapshot verification, restore collisions and cancellation. A temporary APFS image exercised out-of-space recovery.
- The six-adapter protocol suite ran 100 times and under the Go race detector. After adding the generic DAV precondition probe, the removal suite alone ran 100 more times under the race detector. The four synthetic hosted endpoints each verified an interrupted upload and a single conditional change after rejecting a stale approval. Their local login tests also covered token renewal, revocation and identity mismatch.
- Apache initially returned a weak ETag for a newly written fixture. The client blocked removal. A direct probe confirmed that the tag became strong after the write settled. The test now assigns two distinct older modification times. The stale approval preserved the replacement, and reviewing the new version removed only the generated file. Nextcloud also tested mounted-writer refusal, full pair comparison and changed source rejection.
- The M3 debug and release helpers matched byte for byte with SHA-256 `c249bf1d7bc421b539d9a9627aa85850464bd1ed7bd5954e9f5917945e4c6257`. The release passed strict recursive signature verification, all five manifest checks and the Spotlight diagnostic. The bundle is ad hoc signed. Google sign-in is disabled in this package because no desktop OAuth client was configured. No app was installed or distributed.

## Reproduce

Run in a private test profile. The account simulators use local endpoints and generated tokens. The real local server requirements and the low-priority process procedure are in the [field record](Mac-M2-Field.md#repeating-the-checks).

```sh
export FLOPPY_DIST="$PWD/dist/Mac-Development"
(cd "$FLOPPY_DIST" && shasum -a 256 -c SHA256SUMS)
codesign --verify --deep --strict "$FLOPPY_DIST/Floppy.app"
Scripts/test.sh --app
Scripts/test-layout.sh --all
Scripts/test-placement.sh --stress
Scripts/test-similarity.sh
Scripts/volume-test.sh --cloud
Scripts/test-cloud-drive.sh --packaged --conflicts
python3 Scripts/test-upload-bridge.py
python3 Scripts/test-oauth-rotation.py
python3 Scripts/test-google-drive.py
GO111MODULE=off go test -race -count=100 -run TestRemovalApproval ./Scripts/Archive
python3 Scripts/live-local.py --drive --packaged
python3 Scripts/live-local.py --drive --packaged --repair
```
