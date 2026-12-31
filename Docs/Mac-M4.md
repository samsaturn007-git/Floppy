# Mac M4 · Finder integration

**Development build only.** The Apple silicon package is in `dist/Mac-M4-Development`. It uses an ad hoc signature. The `QA` directory contains test results, and `Previews` contains light and dark screenshots. This is the local implementation and test record for [M4](PRD-Mac.md#delivery-milestones) and [D3](ProductResearch.md#d3--keep-cloud-storage-usable). [M2 field qualification](Mac-M2-Field.md) and the physical and hosted release gates remain open. Tests used isolated profiles and generated files on an Apple M4 with 16 GB, macOS 27.3.1, at nice 18. Builds and batch checks also used Darwin background policy. Time-sensitive server and desktop runs used nice 18 alone to avoid timer coalescing. The installed application, its live mount, and its provider profiles were left alone.

## Use the development build

1. Open **Cloud Drive**. **Finder support and limits** describes each account. The account menu has **Rename Account Label**. Changing the label keeps the original Finder folder, saved links, provider identity and cache keys. Duplicate connections to the same recognized folder or provider subject are refused.
2. Open a folder. Floppy displays requests in progress, the oldest cached listing age during a transport interruption and a separate warning for lost access. **Stop Folder Reads** cancels outstanding folder requests across this mount. **Refresh Drive** invalidates existing listings for the next access. Spotlight filename indexing is optional. Revoked names are removed from the manifest and index by account. A temporary network failure retains the prior names.
3. **Local cache** separates replaceable downloads from pending edits. **Keep Offline** makes an independently verified snapshot. Incomplete downloads keep their own checkpoint and budget. A changed version requires a fresh download. Unsent copies can be exported without network access. A conflict record points to both files. Dismissing it keeps both copies.
4. Close open files before switching between cached reads and streaming. Review the affected accounts. All folders on the volume disconnect together. A pending save, active placement, conflicting lock, partial download, active game stream or changed account list blocks switching. After a successful switch the same control offers the previous mode. A deliberately ejected volume stays ejected.
5. For a server that ignores a partial request, choose **Keep Offline** and select the file if a complete download is acceptable. Floppy checks space first. The protected reserve is 1 GiB. If space runs low, save a separate copy to another disk or release clean downloads. A Finder error can be generic. Do not delete the private cache to troubleshoot it.

## Architecture decision

The current route uses one owner-only Unix socket, one volume and one writeback owner. Cached reads are the default. Streaming retains a bounded set of clean read windows in memory, with pending edits still on disk. The mount excludes executable content. Switching these two modes exercises the migration machinery on the existing volume. Native-domain migration remains unqualified.

| Capability | Private volume | Replicated File Provider prototype |
| --- | --- | --- |
| Browse | Mounted names and attributes, stable account and folder identity when exposed, shared requests, bounded NFS continuation snapshots | Synthetic domain, placeholder metadata, enumeration and sync anchors exercised in process |
| Open | 1 MiB range ceiling, offset, total length, encoding and revision checks, full-response refusal | 100 aligned partial reads returned 1,212,439 matching bytes in aggregate. A stale version, a second domain’s anchor and invalid ranges were refused |
| Edits | Verified writeback, pending export, conflict siblings, normal eject and rollback | Read-only. Create, modify and delete refuse writes |
| OS integration | Real mounts with app status and opt-in Core Spotlight | Ad hoc signed test extension. No OS registration, Finder badge, system eviction, coordinated writer or native recovery result |

The [Apple replicated provider model](https://developer.apple.com/documentation/fileprovider/replicated-file-provider-extension) gives the OS a role in managing local copies. The [partial content interface](https://developer.apple.com/documentation/fileprovider/nsfileproviderpartialcontentfetching) does not establish the read pattern of every coordinated open. A real domain must demonstrate its storage, write and recovery behavior before becoming a writable owner. No developer signing identity was available. The probe stays outside the application. A second [probe](../Scripts/FinderProbe/URLResource.swift) exercised an [FSKit generic URL resource](https://developer.apple.com/documentation/fskit/fsgenericurlresource) because the private volume remains necessary for streaming. Ordinary keyed archiving failed on this Mac with Cocoa error 4866. The test used an anonymous XPC connection instead. The receiving fixture matched one pre-existing opaque account ID and rejected six changed inputs, including an alternate account, user information and a file URL. That allowlist belongs to the fixture. FSKit passes the resource to the implementation. Neither a URL nor this test supplies a volume, cache policy or writeback owner. No FSKit driver is shipped.

The [route manager](../Sources/Floppy/CloudFinder.swift) accepts build 35 account records without a label or route receipt. It locks the mount and each account, checks the reviewed mapping, mounts the candidate read-only and verifies recorded symlink identity, exact target and target size. It unmounts normally before atomically recording the folder mapping and previous mode. A failed check leaves the previous receipt in place. This is a compatibility test using generated legacy records and tracked links. An upgrade of a real user profile remains a separate field test.

The helper fetches a directory on demand. A provider can return multiple pages. Floppy shares that work, commits a complete list and serves continuation pages to NFS. It does not publish an intermediate provider page as a complete directory. The upstream listing can still fetch all pages of the requested folder before the first result. Optional Google folder preloading has a separate request budget. A denial invalidates old page verifiers and removes cached directory names while preserving local virtual saves. These tests measure mounted enumeration and activity publication. The Finder and Quick Look observations below use small local fixtures. Large-folder pixel presentation and system-managed Quick Look cache behavior remain unmeasured.

## Local evidence

The [common release tests](ProductResearch.md#common-release-tests) use independent gates. A test on one adapter gives no certification to another.

| Gate | Observation |
| --- | --- |
| R1 local | 20 full scans of 100,000 entries. First useful batch p95 151 ms. Complete enumeration p95 133.255 s at low priority. Denied, excluded and symbolic link paths skipped |
| R1 simulated remote | 10,000 siblings over 10 pages. Final pass at nice 18 had first enumeration 186 ms, warm p95 2.63 ms over 20 repetitions, cold progress 67 ms and cancellation 124 ms. An earlier run with Darwin background policy had warm p95 113 ms, progress 101 ms and cancellation 105 ms. A separate 100-reader test shared one request. Zero file content requests during metadata-only traversal |
| R3 placement simulator | 100 independent exits in each of seven placement states, 700 total. Immediate and delayed writeback reloads ran 100 times under the race detector. The archive protocol suite ran 100 times plus a race pass on simulated adapters |
| R4 recovery | 20 isolated runs. After the local destination returned, automatic remount p95 6.723 s and verified drain p95 9.455 s, maximum drain 14.503 s. The runner killed the helper, failed a retry, exported the pending file offline and verified its bytes after reconnecting |
| R4 low space | A disposable 160 MiB APFS cache refused a mounted overwrite and preserved the existing file. Filling an export destination left the pending original intact, published no partial output and allowed a verified 24 MiB retry |
| R5 subset | Each recovery run exercised 20 simulated connectivity changes and wake notifications on the same mount owner. Intentional app and external eject survived simulated wake. No physical sleep, reboot, power cut, 72-hour soak or beta sessions are counted |

### R2 · Generated H.264 over HTTPS

The 20 GB fixture builds a real 8.006 Mbps H.264 timeline from independent one-second groups of pictures. Each trial decodes the first frame and 100 seeded random exact seeks using AVFoundation. These are application-level decoded frames. The file was never materialized on the test server. The table records server payload and current disk allocations separately. The 16 MiB streaming window pool and system page cache are additional memory costs.

| Mode | First frame | Initial payload | Initial disk | Seek p95 | Slowest seek | Total server payload | Disk after 100 seeks |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Cached | 0.911 s | 3,735,552 B | 2,228,224 B | 0.430 s | 6.097 s | 119,603,200 B | 69,861,376 B |
| Streaming | 0.999 s | 3,145,728 B | 0 B | 0.523 s | 1.078 s | 160,432,128 B | 0 B |

The shared link modeled 100 Mbps with 40 ms request latency. Both modes met the initial payload, first-frame and p95 thresholds. The cached run had a long individual stall. Each mode rejected the unsupported resource after a single HTTP 200 response. The test verified the fallback signal, zero automatic pins and refusal of an insufficient 1 GiB offline budget. The cached total includes an additional 262,144 bytes sent after the last decode measurement.

### R3 · Packaged helper process interruptions

**2,400 distinct process interruptions** were reconciled across 23 generated profiles. Each destination completed 100 rounds of eight states. The retained journals identify the packaged helper by SHA-256 `3370d8c4dc492012bcb403619a52edee690a328127fb58a744f4520954b90c7e`. These results are separate from the 700 simulated placement exits. No physical power cycles are included.

| Isolated destination | Verified | Required review | p95 across 800 | Maximum | Pending Finder save p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Local folder | 600 | 200 | 2.855 s | 6.724 s | 3.431 s |
| Apache WebDAV | 700 | 100 | 4.199 s | 7.507 s | 5.219 s |
| Nextcloud 33.0.12 | 700 | 100 | 4.716 s | 64.829 s | 11.278 s |

Of the 400 review outcomes, 300 concerned possible source retirement and 100 were uncertain local-folder uploads. Each retained case checked the source, journal and absence of a new Trash operation. The independent destination checks found 700 expected files on the local folder and 800 on each server. The local missing-copy cases deliberately produced no destination file. Five Nextcloud recovery observations exceeded 30 seconds. The measurements run from recovery through verification or review, before final eject. The R4 availability timer is measured separately.

Six other profiles stopped before completing the checks. The [excluded attempts](#interrupted-profiles-and-rechecks) are part of the reliability assessment. See `QA/interruptions.txt` in the package for the per-state medians and p95 values.

### Desktop and editor checks

The [Finder check](../Scripts/FinderWindow.swift) opened a generated folder on a read-only mount. The window appeared at 881 ms. All four expected labels had nonzero layout bounds at 990 ms. This records accessibility layout, the closest observed signal to visible presentation. It is a single run. The first attempt to present the folder without activating Finder did not expose a window. After an earlier run required a separate ordinary unmount, the fixture began checking that the mount was gone before deleting its files. The final check opened, measured, closed and ejected successfully.

On two runs with a 3,590,716-byte generated movie, Quick Look produced a 512 × 288 thumbnail in 1.314 and 1.454 s. FFmpeg opened, sought to 12 seconds and decoded one frame in 77 and 153 ms. Copying, flushing and verifying the restored bytes against the original took 16 and 15 ms. These are sequential local measurements, with potential warm caches. The fixture never resets the user's Quick Look cache.

A 40,007,712,155-byte 4K movie ran over a second HTTPS fixture with an 80 Mbps shared budget and 20 ms latency. Playback decoded 361 frames in 15.28 seconds. Thirty playback positions took 892 ms p95. Thirty 4K frame requests across 7,368 seconds took 357 ms for the first frame and 30 ms p95. FFmpeg sought, trimmed and saved to the mounted output. AVFoundation verified the uploaded cut, then the volume ejected immediately. All 447 HTTPS requests were bounded to 1 MiB and requested 468,713,472 bytes in total. The farthest offset was 39,997,407,232. The built-in clip editor also saved a one-second cut.

QuickTime Player opened a separate generated 16-second movie on a read-only local test mount. The [player check](../Scripts/FinderPlayer.swift) adjusted the timeline forward and backward, then read the elapsed-time display. QuickTime reported 3, 12, 6, 14 and 1 seconds, matching all five requests. The timeline was available only with the movie window active. This is an application interoperability check. The larger paced tests above cover network performance.

The app rendered 208 layouts and 170 panel checks, including light and dark Cloud Drive windows at 760 × 540. The offscreen sample completed keyboard Return, disabled keeper, review, Back, move, restore and reset after the desktop became available. The larger app flow exposed a local Vision execution error. The download reviewer now retries a failed accurate OCR request with the on-device fast recognition mode. Generated image and scanned-PDF receipt suggestions passed after that change. The complete CLI and app regression run then passed with 54 reported checks. The system language model was unavailable, so the title check used document text.

### Provider scope

- **Google Drive** used the real backend with a local API and synthetic token. The fixture checked same-size and same-time replacements, change feed, page counts, offline reads, edits during delayed refresh, concurrent creates, both conflict versions, quota recovery, and revocation with selective Spotlight removal.
- **OneDrive, Dropbox and Box** used simulated protocol endpoints for resumable transfers, interrupted sessions, byte verification and conditional removal checks. The local OAuth harness completed 12 synthetic exchanges across these three clients and Google, including renewal, revocation and rejection of a different subject. Hosted behavior, tenant policies and live recovery rates remain unqualified. Google sign-in is disabled in this package because a registered desktop client was unavailable.
- **Nextcloud 33.0.12** ran on a fresh local TLS server. It covered browser consent, grant renewal after a failed chunk, restart from the acknowledged 10 MiB, readback by an independent DAV client, verified offload, undo, remount, replacement and disconnect. A separate runner completed the eight interruption states and the additional partial-upload and competing-create cases.
- **WebDAV** used a local Apache server over TLS. The fixture covered eight interruption states, competing creation, 429 and 503 backoff, credential repair, offline export, a live shortcut across both modes and rollback, removal preconditions, verified snapshots and Put Back. Generic DAV can still lack an atomic conditional write between provider review and upload.
- **Local or sync folder** demonstrates local staging only. Provider upload and retention need independent verification. The M4 build adds no new provider adapter.

The M2 field record identifies an earlier helper. None of those rounds count toward the M4 totals. New release qualification still needs physical interruptions, all enabled hosted providers with disposable accounts, real network changes, sleep, physical upgrade and rollback, an approved signed domain comparison, and at least 10,000 consenting beta sessions. This run has zero beta sessions and no crash-free percentage.

## What the tests caught

- macOS coalesced the background server’s 5 ms sleeps to roughly 150 ms. The original cached run missed the timing target at 6.55 s to first frame and 3.26 s p95. The fixture now schedules one complete bounded window at a time. It charges 40 ms of request latency and serializes payload time across the shared 100 Mbps budget before sending a window. It charges abandoned requests too. The traffic counts are HTTP payload written to the client and exclude transport headers.
- Streaming previously fetched the same megabyte repeatedly through independent page-ins. It used 1,408,237,568 bytes and took 8.23 s p95 in a paced run. The helper now shares 16 clean 1 MiB windows across handles, using the mount, account path, revision, offset, size and invalidation generation. Failed windows are discarded. A failed partial response suppresses repeated retries for that path until refresh. A separate explicit full download can still proceed.
- A same-size Nextcloud edit first went to a conflict sibling. The provider rounded the modification time and a second timestamp update after verification rotated the ETag. The helper now retains the verified DAV upload metadata. It disregards time drift only when both a strong validator and a checksum are available. Changing either invalidates the old fingerprint. The real local server subsequently passed duplicate verification, replacement, refusal of stale removal approval and preservation of the keeper.
- Cancelling a directory request on sibling creation could also clear a cached listing’s age. Stale state now lasts until new evidence arrives. The race suite covers this ordering, denial after a delayed list and preservation of pending files.
- Refusing a low-space first write still allowed the initial empty file to reach the server. Space admission now precedes creation and writable open. The APFS test checks the low-space cause, exact original bytes, absence of a new object and absence of a conflict sibling. The NFS adapter can map the error to permission denied or I/O error. Floppy shows an independent local-space warning.

### Interrupted profiles and rechecks

The totals count only complete profiles with matching journals, unique observation IDs, the packaged helper and a final independent storage audit. Failed profiles were discarded without counting any of their earlier rounds. These are observed limitations under load. The completed batches alone cannot establish a failure rate.

| Excluded run | Earlier complete rounds excluded | Where it stopped |
| --- | --- | --- |
| Nextcloud | 13 | Finder could not reopen the verified copy after a lost upload reply |
| Nextcloud | 2 | Same Finder timeout during recovery from the verified state |
| Nextcloud | 23 | The runner exceeded 90 seconds preparing the verified-state interruption |
| Nextcloud | 4 | Finder reopen timed out after the verified-state interruption |
| Apache WebDAV | 6 | A file stamp could not be confirmed before the intended retirement interruption |
| Apache WebDAV | 5 | The same guard stopped recovery after the upload interruption |

All three Nextcloud reopen failures left the original in place. The independent server checks matched the expected bytes and file counts. The Finder route could not be confirmed within its 15-second check. Several other operations encountered delays of more than a minute. The timing coincided with heavy activity on this Mac. The underlying cause remains unconfirmed.

In the two Apache cases the sampled bytes matched but a final identity and time check failed. The guard compares both source and destination and also rejects an unavailable stat. The diagnostic does not distinguish these cases. Retirement was blocked. The second case had also reached the independent storage check, which matched. The check was not weakened.

A new regression check interrupted the upload response, reopened the journal twice and verified that a missing Finder route retained both copies with a review action. Recovery made one write in total. A second test deliberately ejected the isolated volume after provider verification on Apache. The local source remained in place, the job stayed unverified and reconnecting allowed readback and Finder verification. The server log contained exactly one successful PUT for the archived file. These checks establish what happens on retry. The original failure is excluded from the successful batches.

## Reproduction

From the repository root, use `Scripts/test-finder.sh --build` for the isolated local subset or `Scripts/test-finder.sh` for an existing M4 package. The script sets nice 18, uses the test profile and runs checks serially. It includes the offscreen Quick Look check with `Scripts/test-finder-player.sh --preview`. It needs the Mac build tools, Go, Python, ffmpeg and loopback HTTPS fixtures used by the [Mac test procedures](Mac.md#build-and-verify). The individual commands were exercised during development. This wrapper excludes physical transitions, interactive Finder and QuickTime checks, a live domain and hosted sign-ins.

The following additional checks use the same package. Start the shell at low priority. The scan baseline creates 100,000 temporary files. The Nextcloud command requires a fresh server tree, a compatible PHP and PHP-FPM, nginx, Playwright and a test browser. Its account and generated data live on a temporary loopback server. Run the accessibility sample in an unlocked graphical session. The separate Finder and QuickTime checks briefly activate a generated folder or movie. They require an unlocked English desktop and preexisting Accessibility permission. The Finder check refuses existing Finder windows and the QuickTime check refuses a running QuickTime instance. Neither requests permissions.

```sh
export FLOPPY_DIST="$PWD/dist/Mac-M4-Development"
export FLOPPY_M2_FIXTURE=1 FLOPPY_REUSE_CHECKS=1 GOMAXPROCS=2
Scripts/test-m2-field.sh build
python3 Scripts/live-local.py --field --folder --rounds 1
python3 Scripts/live-local.py --field --rounds 1
python3 Scripts/live-nextcloud.py /path/to/fresh/nextcloud --rounds 1
python3 Scripts/live-nextcloud.py /path/to/fresh/nextcloud --extra-field
Scripts/test-placement.sh --stress
GO111MODULE=off go test -count=100 ./Scripts/Archive
GO111MODULE=off go test -race ./Scripts/Archive
swift build -j 2 -c release --target Core
bin=$(swift build -c release --show-bin-path)
xcrun swiftc -O -parse-as-library -I "$bin" "$bin/Core.o" Scripts/ScanBaseline.swift -o .build/ScanBaseline
.build/ScanBaseline --large
Scripts/test-layout.sh --sample-accessibility
Scripts/test-finder-player.sh --finder
Scripts/test-finder-player.sh
Scripts/test.sh --app
```

### Checking the interruption evidence

Each round exercises a pending Finder save, queued job, upload, lost final reply, independent readback, verified state, retirement and completion. To repeat a matrix, use the commands above with `--rounds` totaling 100 per destination and put each invocation in a separate log. Keep `--extra-field` separate because it creates additional profiles. The local folder fixture uses the test-only alias and a generated folder. It cannot certify a hosted Dropbox account.

To avoid repeating setup for each small Nextcloud profile, add `--round-logs PATH` with a new directory. The runner closes a profile after up to five rounds and checks prior server objects again. `FLOPPY_WAIT_FOR_IDLE=1` optionally defers the start of a new interruption when reported CPU usage is at least 55% of logical capacity. It never pauses an armed interruption or its recovery clock. Later Nextcloud batches used this option. The folder runner repeated a 20-round profile when two scripts used the same log name. Only one complete journal for that batch was retained.

The package contains the relevant lines from the generated journals, process exits, recovery results and final independent comparisons. Profile and event IDs belong only to synthetic fixtures. From the repository root these checks also compare the helper digest across profiles with the actual app binary.

```sh
export FLOPPY_DIST="$PWD/dist/Mac-M4-Development"
(cd "$FLOPPY_DIST" && codesign --verify --deep --strict Floppy.app && shasum -a 256 -c SHA256SUMS && shasum -a 256 -c QA/SHA256SUMS)
for target in local loopback loopbackNextcloud; do
  nice -n 18 python3 Scripts/audit-m2-rounds.py "$target" "$FLOPPY_DIST/QA/$target/"*.log --helper "$FLOPPY_DIST/Floppy.app/Contents/MacOS/rclone" || break
done
```
