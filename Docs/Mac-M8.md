# Mac M8 · Desktop utilities and privacy

[Mac plan](PRD-Mac.md#delivery-milestones) · [Shared criteria U7, C3 and C5](ProductResearch.md#shared-acceptance-criteria) · [Development history](Mac-Implementation.md)

Open **File → Desktop Utilities**, the **Utilities** menu in the Floppy menu bar, or **Desktop tools** in Quick Actions. You can search for a tool by name or pin the command to another wheel. The launcher keeps Try Sample in the list. No account is required for the desktop tools.

The Apple silicon development package in `dist/Mac-M8-Development` is ad hoc signed. Opening it normally uses the same app identity, local state and permissions as the existing build. Avoid running two copies against one profile. Use an isolated profile for live permission testing. The automated checks use their own data.

## Clipboard

History starts off on every launch. Choose **Excluded apps** to exclude an app by bundle ID before enabling history. Exclusions stay on the Mac. Changing the list discards all entries. **Enable history** starts with the next copy. If prompted, use a harmless example and review Floppy's [pasteboard access](https://developer.apple.com/documentation/AppKit/NSPasteboard/accessBehavior-86972) in Privacy & Security. Background collection requires Always Allow. Per-paste access and denial stop it.

- Floppy checks changes about every 0.4 seconds. It keeps up to 50 single text items, including web links and hex colors, each up to 16 KiB. Search locally by text, kind or star. Choose a lifetime of 1, 5, 15 or 60 minutes. Stars and queued copies expire with their source.
- **Queue** adds to the end. **Copy Next** stages only the first item, on this Mac, and advances after a successful write. Press ⌘V in the destination yourself. **Copy** leaves the queue intact. You can use Copy Next from the menu bar without reopening the sheet. There is no simulated paste or background keyboard listener.
- **Pause history** stops collection and keeps unexpired entries available. Resume skips changes made while paused. Closing the sheet leaves an enabled session running. **Turn off & clear**, quit, screen lock, sleep, session loss and detected secure input clear the list and queue. The system clipboard is separate. Clearing history never replaces its current contents.
- Floppy skips unknown formats, remote, concealed and transient markers, known password managers, recognized credential patterns, excluded frontmost apps and excluded source tags. App switches reset the capture baseline. A fast copy can be missed. macOS does not reliably identify every background writer, and ordinary text can contain secrets. Pause before copying sensitive material. Other clipboard managers may keep their own copies. History, stars, searches and queue contents stay out of Floppy's journal, logs, sync and diagnostics.

## Desktop and capture

Choose **Focus**, then drag a rectangle around your work. The rest of the displays dim. You can keep working through the overlay. A temporary Escape shortcut exists only during focus. If registration fails, the overlay closes. **Clean screen** darkens displays and absorbs ordinary typing in Floppy for one minute. It leaves system shortcuts, power controls and the secure desktop available. Changing apps ends cleaning. Use the visible **Exit** control on a display or press Escape. Selection times out after 30 seconds. Focus lasts for the selected 5, 15, 30 or 60 minutes.

**Stay awake** uses an expiring idle system sleep assertion while on external power. The display can sleep. Battery operation, unknown power, Low Power Mode, serious thermal pressure or a session interruption ends the assertion. The menu bar and panel both have a stop action. The utility never wakes the computer or overrides lid sleep.

**Mission Control** shows windows. **Lock screen** clears private tools and uses the standard Control-Command-Q shortcut when event posting is already permitted. Otherwise press ⌃⌘Q yourself. Check that the Mac locked. Floppy does not request Accessibility to lock. Theme changes affect Floppy only. **Emoji & Symbols** opens the Mac character viewer.

Use **Music** with Apple's Music app already running. Previous, play/pause and next send individual Automation commands. **Track** requests the current name and artist. **Toggle mute** changes the Mac output. No captions, audio or artwork are extracted. Review or revoke application-specific Automation grants in System Settings.

**Capture** asks for screen access only on request. Select an area, window or display, or click a point to get an sRGB color. The [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager) preview remains in memory until you discard it or leave the panel. **Save PNG** requires a new local name outside excluded, managed and vault locations. Recheck the preview, especially for overlapping windows, multiple displays or protected content.

## Integrations

### Mail

Select 1–50 messages in Apple Mail and leave Mail open. Confirm **Messages** for count and total reported size or **Attachments** for a separate approximate count and size. Mail can contact its service. Floppy requests no sender, subject, body, attachment bytes or identifiers. An unavailable selection or denied Automation permission leaves the result unknown. Floppy has no move, delete or send command here. Drafts, unsent work and backups remain under their owners' control. [System Tools](Mac-M7.md) retains the separate local storage inventory.

### Browser tabs

**Export companion** saves a new ZIP from the signed bundle. Unzip it. In a test profile of Chrome, open Extensions, enable Developer mode if permitted by your administrator and select **Load unpacked**. Choose the extracted directory containing `manifest.json`. Nothing installs automatically.

Open **Floppy Tabs** for the current window. Pin, unpin, mute, unmute or switch by number. **Show titles** requests optional tabs permission, which also makes URLs accessible. **Revoke title access** restores numbered rows. The site data, history and password buttons open separate browser-owned controls. Remove the extension through Extensions.

**Check for possible edits** uses [activeTab](https://developer.chrome.com/docs/extensions/develop/concepts/activeTab) and scripting on the invoked page. It tests for editing controls, embedded content and media without reading form values. Protected pages and denied reads stay unknown. Unsaved state in custom applications can be invisible. Save first and close in Chrome so the site and browser can show their own warnings. The extension has no close or discard command, persistent background process, host list, sync storage, native bridge or network endpoint.

### Local security review

Choose one ordinary local file up to 32 MiB. Check the exact file and engine paths before confirming. The optional partner adapter requires a trusted Homebrew installation of [ClamAV](https://docs.clamav.net/manual/Usage/Scanning.html) and maintained official definitions in that installation's database directory. The app never installs an engine, downloads definitions, changes system protections or starts a service. The engine owner maintains updates. Missing or outdated definitions require attention.

Floppy rechecks file identity, links, exclusions and engine identity. It passes a read-only file descriptor as standard input. A separate process runs with networking and child processes denied, a private temporary folder, a scan size limit and a 45-second outer timeout. Floppy ignores engine text and maps exit status to an alert, no reported alert or unknown. An alert can indicate a limit. Keep suspicious files closed. Independent review of efficacy, updates, quarantine and restoration is required before any malware-protection claim. There is no automatic quarantine, removal or safety verdict.

## Repeat the local checks

Run `Scripts/test-m8.sh` for focused checks with generated data, unordered AppKit panels, a named pasteboard, compiled AppleScripts and a sandbox probe. A Homebrew ClamAV installation enables an additional harmless local signature test. To exercise real definitions without changing the installed database, set `FLOPPY_M8_DEFINITIONS` to a separate freshly verified directory containing official daily and main databases. This override exists only in the test executable.

`Scripts/test-m8.sh --suite` builds into a fresh directory, compares the bundled extension with source, exercises the packaged regressions and accessibility workflows, renders both appearances and runs the M5–M6 search and media fixtures, Spotlight, signatures and checksums. It requires a trusted Accessibility test host. The media suite attaches a temporary 48 MiB image. Earlier regression fixtures use Trash and Put Back only for generated files. Set `FLOPPY_M8_BROWSER=1` with `playwright-core` and Chrome for Testing available for a fresh headless profile. Set `FLOPPY_TEST_CHROME` to the executable if necessary. The runner uses nice 19, background scheduling, utility QoS and up to two jobs per Swift build.

## Local results · 31 December 2026

The Apple silicon development build ran on macOS 27.3.1 at low priority. The package includes fixture previews in `Previews` and evidence in `QA`. No installed app, live browser profile, personal clipboard, Mail account or system permission was changed.

| Evidence | Result |
| --- | --- |
| `m8.log` | 13 passing groups, including 24 exit paths across six hidden AppKit panels, a private named pasteboard, FIFO staging, expiry, exclusion and session interruption. The AC test acquired a one-second idle sleep assertion and immediately released it. Battery, heat, secure input, lock and permission-denial cases used fixtures. |
| `m8.log` and `definitions.log` | Homebrew ClamAV 1.5.5 returned unknown with the empty installed database. An isolated updater fetched daily 28227, main 63 and bytecode 339. FreshClam printed X509 store warnings, then passed its database tests. Independent `sigtool --info` verification passed for all three. A generated document ran through the sandbox with those official definitions. A separate test-only rule matched a harmless text marker. The sandbox probe refused an unrelated read, outside write, network request and fork. The package includes no definitions or test rules. |
| `tabs.log` | The packaged ZIP matched source. A fresh Chrome for Testing profile loaded the extension and exercised tab controls, restricted access and generated editing surfaces. Mocks covered optional permission denial and revocation. |
| `packaged.log` and `media.log` | 62 packaged and model checks plus 36 media and similarity checks passed. The local language model was unavailable. The existing OCR test passed using document text. |
| `layout.log` and `panels.log` | 208 windows, 216 panels, eight search and file-tool groups and five accessibility workflows passed. The Services fixture emitted two sandbox extension warnings and passed its private pasteboard assertions. A final focused render repeated 14 light and dark panels and the Utilities accessibility workflow after adjusting the menu and Music controls. |
| `archives.log` and `Verification.log` | The app, source and recovery ZIPs passed offline checks. The recovery fixture restored its sample byte for byte. The development app passed strict signature checks, the seven-file checksum manifest and its isolated Spotlight diagnostic. Google desktop credentials were omitted. |

## Field checks still required

- In an isolated macOS profile, exercise initial permission prompts, per-paste and denied access, revocation while collecting, secure input in a password field and Lock Screen with marked and unmarked synthetic text. Confirm no stale item after unlock, fast user switching or restart.
- Exercise real selection and Escape on mixed-scale displays, focus while switching apps and Spaces, cleaning with hardware shortcuts, protected windows, wake, lid sleep, unplugging power and Low Power Mode. Confirm the OS releases the idle assertion and no overlay survives a session change.
- With test accounts only, check Apple Mail offline attachments, drafts, unsent mail, Automation denial and Music playback. Review the browser permission prompts, managed profiles and edited forms. The partner needs independent security and efficacy review. [Provider qualification](Mac-M2-Field.md) and M9 distribution work remain separate.
