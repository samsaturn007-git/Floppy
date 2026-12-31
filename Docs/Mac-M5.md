# Mac M5 · Find, Quick Actions and reviewed automation

[Mac delivery plan](PRD-Mac.md#delivery-milestones) · [Shared acceptance criteria](ProductResearch.md#shared-acceptance-criteria) · [Implementation history](Mac-Implementation.md)

The Apple silicon development build is in `dist/Mac-M5-Development`. It is ad hoc signed and has the same application identity and normal profile paths as the earlier builds. The tests use temporary state. The earlier builds and installed application remain separate.

## Local result · 31 December 2026

**The M5 exit demonstration passed** on this Apple silicon Mac with macOS 27.3.1 (26C91) and Swift 6.4.4. Builds and test processes ran with background scheduling and nice 19. The development package uses debug binaries, ad hoc signing and no Google desktop client. No installation or live account connection was performed.

- Vision found **Northwind December** in the pixels of `Screenshot 01.png`. The English and Hinglish PDF queries agreed on 2–8 March for a Los Angeles calendar crossing daylight saving time. Extending the end date to 10 March included the WhatsApp PDF. Changing the source removed it from the same result set. Forgetting the folder during recognition kept the results empty.
- A two-file shelf move left both originals in place during preview. After execution, a separate process opened the journal and undid both moves. The shelf followed both changes. Edited outputs, a replaced folder, a late collision and an attempt to repeat undo were refused. Cancelling a batch after the first copy preserved its receipt.
- The Services test checked both Objective-C selectors and passed two file URLs to Quick Actions through a private pasteboard. It verified order, the open-review guard and the organization preview. macOS logged two `sandbox_extension_consume` warnings during this isolated test. The handler received the intended URLs. The ordinary File menu requires no global input access.
- All eight M5 workflow groups passed. The packaged CLI previewed organization, copy and Trash. It withheld names and content by default, refused a limit of 21 and rejected expired or revoked grants. An approved copy matched the original byte for byte. Replaying approval failed. Declining Trash left the source intact.
- The two accessibility exercises used offscreen child windows. One selected a shelf item, cancelled a duplicate review, then approved it and verified the copy. The other exercised Return, the disabled keeper, review, back, move, restore and reset.
- All 55 app regression checks and the image, video and audio similarity suites passed. The packaged app indexed, queried and removed synthetic Spotlight entries. Apple Intelligence reported `modelNotReady`. Document-text fallback and local Vision recognition passed.
- The first layout run caught an oversized menu. After reducing the row height, 208 window layouts and 182 panel checks passed. Settled bitmap drawing took 72.4 ms at the median and 270.4 ms at the 95th percentile under background scheduling. These figures measure fixture drawing only. The package passed strict recursive signature verification and all five checksum checks.

The build folder includes `QA` with results and verification records and `Previews` with light and dark fixture captures. The suite components below ran individually against the same application sources. [Workflow tests](../Scripts/M5Checks.swift) and [accessibility exercises](../Scripts/SampleAccess.swift) describe the fixtures.

**Remaining field checks** include installed Finder Services visibility, a physical Option drag and global shortcut, launching Terminal, sending to a nearby AirDrop recipient, live provider behavior and dedicated-machine qualification. The earlier [M2 field gates](Mac-M2-Field.md) and [M4 qualification](Mac-M4.md) remain independent. This package has no distribution signing or notarization.

## Try it without an account

1. Choose **File → Quick Actions** (⇧⌘P), the bird menu, or **Files → Tools**. Select **Find → Try sample** for an in-memory exercise. Search for **Northwind**, narrow the results by source, add a sample file to the shelf, review the move and undo it. Reset clears the exercise. **Quick Actions → Try sample** still opens the separate cleanup practice.
2. Choose **File → Find Files by Text or Source** (⇧⌘F) and choose a local folder. Files appear newest first. Enable **Local text & OCR** to search inside supported files. Search for words visible in a screenshot. Try **PDFs from WhatsApp last week** or **pichle hafte ke WhatsApp PDFs**. Click the date range to correct either end. Source, kind, date and size work on the current results. Choose **Literal** for a filename containing filter words. **Forget** revokes this search and clears the results.
3. Select results, choose **Actions** and **Add to shelf**. Check the items on **Shelf**, then **Actions → Move to**. Choose a folder or a connected local favorite. Check every numbered path before approving. Quit and reopen Floppy. In **Activity** expand each **Organize** receipt and choose **Undo Move**. A collision on return gets a number. An edit, replaced folder or missing output blocks undo.
4. In Finder select files and use **Services → Quick Actions in Floppy**. **Organize with Floppy** remains a direct route for files in one folder. Availability in Finder depends on the installed app and the user’s Services settings. The File menu and the searchable action list work without input monitoring. Change the in-app shortcut in **Settings → Desktop**. **Find from other apps** registers one optional shortcut. It is off initially.
5. To use the gesture, enable **Hold Option during a file drag** in Desktop settings. Dragging a file while holding Option presents a nonactivating panel on the current screen. Drop on a named action to review, or use the center, Escape or outside the panel to cancel. The top-edge copy tray has its own switch.

## Scope and limits

**Search (F1).** [FileSearch](../Sources/Floppy/FileSearch.swift) uses the first recorded HTTP or HTTPS download host. A redirect can name an intermediary. Missing or unusable metadata stays Unknown. The app makes no inference about the sender. Recent files, kinds and sources are virtual views of the same items. Modification dates use local calendar days, including daylight saving transitions. Size bounds are strict decimal MB, for example `>2 <50`. The English and Hinglish grammar covers specific common phrases, with editable filters and a literal fallback.

Local names and source metadata come first. The optional text pass processes up to 200 supported candidates, newest first, each at most 32 MiB. Text, Markdown and CSV use the first 64 KiB. PDFKit reads the first page and Vision handles scans and supported images, with a 48-megapixel image limit and up to 16,384 characters. Recognition can miss text. Unsupported, over-limit and unreadable candidates are counted. Links, managed storage, known placeholders and excluded paths stay outside content indexing. No folder grant, query, thumbnail or OCR index is saved by this search. Closing the tools or forgetting the folder invalidates any in-flight result. Explicitly saved shelf references and operation receipts have independent lifetimes.

**Cloud names** uses the existing opt-in Spotlight manifest. The search reads cached paths and sizes for authorized accounts, shows the index age when known and leaves remote dates unknown. Opening an item is separate and warns about a possible download. No provider account is required for local features.

**Quick Actions (U1).** [ActionCatalog](../Sources/Floppy/ActionCatalog.swift) defines six defaults for each input context. **Edit wheel** pins commands in order, up to eight. **Reset** restores the defaults. Recent commands store action names only. The searchable list includes commands outside the wheel. A mixed file batch offers shared operations. A folder offers scan, comparison, organization, verified backup and pinning. An installed app routes to its removal review. The separate cloud-space comparison still checks account identity, quota, policy and the reserve before upload.

**File operations (U5).** The [shelf](../Sources/Floppy/Shelf.swift) stores local references, stamps and parent identities. A successful Floppy move updates the reference with the receipt. Relink explicitly after an outside change. Minus forgets a reference. **Float shelf** keeps the stack above other windows. Dragging out hands a file URL to the receiving application. Terminal receives a folder URL through Launch Services. Filenames never become commands. AirDrop requires a compatible nearby recipient. Recipients can keep copies. Encrypted sharing uses the existing separate key and file workflow. Revoking server access cannot recall copies.

[FileActionPlan](../Sources/Core/FileActions.swift) freezes 1–20 ordered files per local job. Move and numbered rename use the same-volume move journal. Across volumes use a verified copy. Copy and duplicate preserve the original, stage beside the intended destination and check both the staged and published content. ZIP takes up to 1 GB of distinct leaf names and saves file data only. Allow twice the input bytes plus 4 MB for ZIP staging. Each ZIP subprocess has a three-minute limit. A collision detected before review gets a numbered path. A later collision stops publication. Completed items have separate Activity entries after a partial batch. Undoing a generated output rechecks the recorded version and digest before sending that output to Trash. **Verify** records a local checksum and checks an existing receipt when available. A checksum alone cannot establish authorship.

**Automation (A1).** Watch Downloads in **Automations** for new arrivals after two stable observations. Review rules and suggested names before moving files. Existing opt-in automatic rules have separate settings. Create a manual client or a desktop plugin for one folder under **Agents**. Filenames and detailed metadata are separate choices. New grants expire after 15 minutes, one day or seven days. Existing grants without expiry retain their previous lifetime until revoked. Desktop sessions and individual proposals each last at most 15 minutes. The client can request up to 20 pending changes. Revocation invalidates pending requests. Approval is single-use and Cancel is the default. No CLI or agent command approves a change, empties Trash or performs permanent cleanup.

The packaged `floppy-agent` uses the manual client’s private `FLOPPY_GRANT` environment variable. Keep the token out of command arguments and shared logs. For example, run these with that environment already set.

```sh
./floppy-agent preview organize --limit 5
./floppy-agent preview copy --json
./floppy-agent preview trash --limit 2 --json --request
```

Preview scans the authorized folder, considers up to 500 of the largest files and shows eligible changes. Copy requires an approved destination. Only `--request` queues new in-app proposals. Each invocation rescans, so check the current paths in Agents. The CLI follows the grant’s metadata choices and returns opaque IDs by default. The agent and app share [approval and keeper checks](../Sources/Core/Agent.swift).

## Reproduce on a development Mac

Use a fresh output folder. Run each step from the repository root. The accessibility exercises use the public accessibility tree of the fixture child and require an already trusted test host. Ordinary menu and Services use has no such requirement.

```sh
export FLOPPY_DIST="$PWD/.build/m5-repeat" FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2
export FLOPPY_GOOGLE_DESKTOP_CLIENT=''
taskpolicy -b nice -n 19 Scripts/build.sh debug
taskpolicy -b nice -n 19 Scripts/test.sh --app
taskpolicy -b nice -n 19 Scripts/test-layout.sh --m5-suite
taskpolicy -b nice -n 19 "$FLOPPY_DIST/Floppy.app/Contents/MacOS/Floppy" --check-cloud-search
taskpolicy -b nice -n 19 Scripts/test-similarity.sh
```

For a host without Accessibility permission, use `--m5` to run the workflow checks, then run `Scripts/test-layout.sh` without flags to render the fixtures. Set `FLOPPY_LAYOUT_OUTPUT` to an empty directory to save the images. The suite uses synthetic files and a separate SQLite journal. It never asks for a real agent token.
