# Mac M6 · Media and documents

[Mac plan](PRD-Mac.md#delivery-milestones) · [Shared acceptance criteria](ProductResearch.md#quick-actions-and-offline-utilities) · [M5 selection and shelf](Mac-M5.md)

The Apple silicon development package lives in `dist/Mac-M6-Development`. It uses debug binaries and an ad hoc signature. It keeps the existing app identity and profile paths. It does not install over another app.

## Open a local tool

1. Open **File → Quick Actions** with ⇧⌘P. Choose a local file or an ordered group of up to 20 files. The Finder Service, shelf and search results lead to the same review. **Clear** opens the launcher for **QR & invoice**.
2. Choose **Media tools**, **Redact** or **PDF tools**. Use the **Tool** menu to change recipes. Check input order with the arrow buttons. Pick the output folder. The first source folder is the default. No file is moved or uploaded.
3. Choose **Preview**. Inspect the actual encoded copies, sizes and paths. Select a row to view each result. Use **Back** to change settings. Check the review box and choose **Save copies**. A late name collision stops the batch. Earlier completed outputs remain in **Activity**.
4. Choose **Show in Finder** to find the outputs. **Activity → Undo to Trash** checks the recorded version and digest first. It leaves edited files in place. Generated outputs carry no reclaimed-space credit.

### U2 · Images and privacy

- **Edit images** accepts individual or batched JPEG, PNG, HEIC/HEIF, WebP, TIFF and GIF inputs. Use one dimension of zero for proportional sizing, both zero for source sizing, or two positive dimensions for an exact center crop. Aspect presets work with at least one zero edge. Rotation follows EXIF orientation. Caption, watermark and shadow are rendered into the pixels.
- **Remove**, **White** and **Blue** use local Vision subject isolation when available. **Key white** and **Key to blue** work on near-white backgrounds and can remove white detail in the subject. Review the result. Select PNG or WebP to keep transparency. Use **Collage** for a two-column grid in selection order.
- Set a decimal KB limit. Lossy fitting tests quality from 30% up to the selected maximum. A PNG must fit at its encoded size. The worker rejects an oversize result. Input metadata is discarded. Color becomes sRGB and only the first frame is used. WebP output requires local `cwebp`.
- **Read text & QR** shows recognized content on device. Copying puts it on the system clipboard. A decoded URL never opens automatically.
- **Redact → Scan locally** suggests whole lines, faces and codes. Detection can miss content or be unavailable. Draw additional rectangles, click to remove, or add a centered mask and adjust its position with the keyboard. **Preview** shows a newly rasterized PNG. It retains only PNG framing, sRGB intent and pixel data. There is no reversible annotation, thumbnail or EXIF block. Review the second OCR pass and inspect the pixels at full size. A failed second scan is reported. Only an approved, saved copy can reach **Share redacted copy**. A recipient can retain it.

### U3 · Documents

**Create PDF** combines inputs in order. Enter page numbers across the combined input, for example `3, 1` to put the third page first and omit the second. Use **Split PDF** for per-page files, **Page images** for PNGs, and **Extract text** or **Editable RTF** for text. Text extraction uses embedded text where possible. OCR can recognize scanned pages or place a selectable layer behind the scan.

Choose rotation, numbering, compression, watermark, A4 or two-up. **Fill & sign** can fill a named writable PDF text widget and add free text, today’s date, a check and a hand-drawn mark on the chosen output page. Position is measured from the left and top. Inspect the page after each adjustment. The drawing has no cryptographic signing function.

Rebuilding rasterizes the pages, flattens visible form and annotation content and invalidates signatures. Links, tags, original searchable text, attachments and interactive behavior can be lost. **Unlock PDF** creates an unencrypted rebuilt copy after verifying full owner access. Set a new 8–32 byte password to protect a new PDF. Keep the original and the password.

Local UTF-8 text, CSV, Markdown and saved HTML import as text. Macro-free DOCX body text, XLSX cell values and PPTX slide text use bounded XML extraction. No scripts, web loads, external relationships or Office macros run. Editable export is text-only RTF. Use installed Office software for full-fidelity Office layouts or legacy binary files.

### U4 · Video and audio

Install `ffmpeg` and `ffprobe` locally in `/opt/homebrew/bin` or `/usr/local/bin`. They are detected at runtime and are not bundled. The worker checks the local encoder list and probes tracks before encoding. It only permits local file inputs and selected containers.

- Choose MP4 or MOV for H.264 video, or **Audio** for M4A/AAC, WAV, AIFF or FLAC. Supported MP3 files can also be inputs. **Remux** copies compatible tracks without trimming or speed changes.
- Enter start and end seconds, a split interval, or choose **Join in this order**. Speed runs from 0.5× through 2×. Joined videos fit a 16∶9 frame. Use center crop, mute, audio extraction, a still frame at the chosen time, a silent GIF up to 30 seconds or a local proxy up to 960 pixels wide.
- The size budget reserves bytes for audio and the container. Review the estimate and actual byte count. Very small budgets and lossless targets may fail. Clips are limited to four hours and 8K input dimensions. Re-encoded video uses 30 fps. Only the first video and audio tracks are used. Extra tracks, subtitles, HDR and metadata can be lost.

### U6 · Form, print and payment examples

The editable defaults are **Form portrait** at 200 × 230 px under 50 KB, **Signature** at 140 × 60 px under 20 KB and **Passport photo** at 35 × 45 mm, 300 dpi. **Print sheet** places eight sideways photos on 4 × 6 inches. **ID on A4** uses two images in order. Deskew needs visible document corners. Paper enhancement can reduce shadows. Open the PDF in Preview and print at **100%**. Check physical dimensions with your printer.

With no selection, choose **QR & invoice**. Use link, text, WPA Wi-Fi or UPI. A saved Wi-Fi code discloses the password to anyone who can read it. **GST invoice** accepts up to 12 editable rows such as `Paper | 2 | 100 | 18`. Check the tax split, seller, buyer, amount and optional UPI recipient before saving. The invoice exports to a fixed PDF. The worker decodes the generated code locally, including the rendered invoice page. Floppy neither initiates payments nor retains a credential history. The templates need regional review before publication.

## Local worker and limits

[StudioPlan](../Sources/Core/Studio.swift) checks source stamps, folder identities, exclusions and local availability. Download an online-only file separately before selecting it. Inputs are capped at 64 MiB each for images and documents, 1 GB for media, and 1 GB total. Images are limited to 48 MP, with a working edge of at most 8,192 pixels. Jobs can produce up to 96 outputs. Documents have a 96-page limit.

The [worker](../Sources/Studio/main.swift) runs at background priority under a per-job macOS sandbox with networking denied. It operates on numbered snapshots in a private staging directory next to the destination. The reservation is input bytes plus 32 MB for generators, 512 MB for images and documents, or 1.024 GB for media. Allow extra space for system caches. The supervisor monitors scratch usage and stops conversion after ten minutes. Stop interrupts preparation or the worker. A publication already in progress can finish its receipt.

Settings and passwords reach the worker through standard input. Activity stores file paths, sizes, stamps, operation and digest. It does not store recognized text, masks, passwords, payment data or the signature drawing. Staging is removed when the review is discarded normally. A forced process kill or power loss can leave a hidden `.floppy-studio-` directory with private files. Review such directories only after quitting Floppy.

## Local result · 31 December 2026

The [M6 workflow checks](../Scripts/M6Checks.swift) ran on this Apple silicon Mac with macOS 27.3.1 and Swift 6.4.4. Builds and checks used nice 19. The rendering retry used the utility scheduling class after the background run captured a sidebar mid-animation. The separate package passed strict recursive signature verification and all six checksum checks. Google desktop credentials were disabled. The tests used no hosted accounts, live payments, real personal files or printer.

- **Privacy and sizing**. The rotated fixture reopened upright at 600 × 1,000 within 500,000 bytes. Both form limits and the 413 × 531 passport example passed. The tilted paper fixture was deskewed and enhanced. The test verified the mask’s black opaque pixels, an unmasked pixel, no source artist, GPS or EXIF block and no original number in the second OCR result. It refused saving without approval.
- **Documents**. The checks reopened two reordered page images, checked colors and page counts, filled and flattened a text widget, checked signature marks and verified two-up and actual paper sizes. They also tested incorrect credentials, successful unlock, selectable OCR, editable text and local DOCX, PPTX and XLSX text. A macro-bearing archive was refused.
- **Media**. A trimmed 1.25× square video fit 500,000 bytes. The worker checked track start and end times, duration and a seeked decode. At 1.30 and 1.70 seconds across a reordered join at double speed, the decoded images and 660 Hz and 330 Hz tones matched the intended clips. Remux, split, mute, frame, proxy, GIF and four audio export formats passed.
- **Native reopen**. The [application check](../Scripts/M6Open.swift) observed the exported invoice in Preview and the generated MP4 in QuickTime Player through their own accessibility windows. Both apps were set to nice 19. The background-only attempt timed out. Brief activation exposed the document windows.
- **Isolation and recovery**. The [runner](../Scripts/test-m6.sh) verified a denied socket connection with the conversion sandbox policy. The host network stayed connected. A temporary 48 MiB disk image returned ENOSPC. The export preflight refused that destination without leaving a partial output. The runner detached the image. A stopped worker left the originals intact. Cancellation after the first publication left one receipt after reopening the journal. A changed input, replaced folder, altered stage and late collision were refused.
- **Quick Actions**. The [offscreen accessibility exercise](../Scripts/M6Access.swift) opened PDF tools, verified the disabled Save control, returned to editing, previewed again, approved, then found the one-page PDF and its Activity receipt. The source stamp stayed unchanged. Both preceding M5 accessibility exercises and all eight M5 workflow groups passed.
- **Layout**. The components of `Scripts/test-layout.sh --m6-suite` ran separately against the same compiled fixture. All 208 window layouts and 192 panel checks passed. The package’s `Previews` folder contains 14 light and dark screenshots of the tools and launcher.
- **Regressions**. The final packaged run passed all 55 application checks, the three media similarity groups and the Spotlight index, query and cleanup check. The local text and Vision paths worked while Apple Intelligence reported `modelNotReady`.
- **Regression notes**. One run rejected an agent proposal as expired, edited or conflicting. The same check passed on rerun without changes to the approval logic. The first layout compilation overlapped a Core rebuild. The layout runner now snapshots its linker inputs. See `QA` in the package folder for logs.

This is local development evidence. Vision subject isolation and detector accuracy vary by device and input. Physical printer calibration, regional template review, other hardware, distribution signing, notarization and earlier live-provider and dedicated-machine gates remain open.

## Reproduce the checks

Use a fresh build directory. The tests use synthetic input, a separate SQLite journal and an isolated disk image. The optional native-open check needs a logged-in desktop with an already trusted Accessibility host and no running Preview or QuickTime instance. It can briefly activate the fixture windows and restore focus. It sends no keyboard or mouse events.

```sh
export FLOPPY_DIST="$PWD/.build/m6-repeat" FLOPPY_BUILD_JOBS=2 GOMAXPROCS=2
export FLOPPY_GOOGLE_DESKTOP_CLIENT=''
taskpolicy -b nice -n 19 Scripts/build.sh debug
taskpolicy -b nice -n 19 Scripts/test-m6.sh
FLOPPY_M6_OPEN=1 taskpolicy -b nice -n 19 Scripts/test-m6.sh
taskpolicy -b nice -n 19 Scripts/test-layout.sh --m6-suite
taskpolicy -b nice -n 19 Scripts/test.sh --app
taskpolicy -b nice -n 19 Scripts/test-similarity.sh
```

Use either M6 command. The second also opens the PDF and MP4. For hosts without Accessibility permission, use the first M6 command, `Scripts/test-layout.sh --m5` and `Scripts/test-layout.sh` separately.
