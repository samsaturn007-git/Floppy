# Finder preview and encrypted sharing

These features are experimental. Use synthetic data, keep the original and avoid shared Macs. Floppy provides no storage or paid service. For a fully local test choose **File** and a local disk outside sync folders. A storage provider may charge for storage, requests or network traffic. Upload verification downloads the package again.

## Send a file

1. Open **Sharing → Encrypted Sharing → Send**. Choose one ordinary file up to 4 GiB. Vault contents need a separate export. Never share a recovery kit.
2. Choose **File** to create a randomly named `.floppyshare` package. Choose **Direct cloud → WebDAV** only if you already have a trusted writable folder with direct PUT and GET support at no cost. Enter the final folder address, for example `https://storage.example/dav/shared/`. Use your own scoped app password if the server requires Basic authentication. Check the address carefully before confirming. See [cloud setup](Cloud.md) for S3 and Google Cloud Storage.
3. For pause and restart, choose [New resumable](Cloud.md#pause-and-resume-an-upload) before sending. Keep both local files and save the key separately. Wait for verification. Floppy checks that a GET returns the same ciphertext after upload. A failed or cancelled upload may leave an object on the server. Inspect the folder in the provider’s own app. Floppy does not automatically delete remote files.
4. Give the recipient the package or grant them read access and give them the file URL. The URL alone grants no new permissions. **Reveal Share Key** displays a random 44-character key. Deliver it over a separate trusted channel before closing. Never send server credentials. Clipboard history, screen capture and synced devices may retain copies.
5. Keep the original until the recipient verifies the result. There is no key reset, expiry, sender identity check or recall. Deleting the remote file cannot remove downloads, caches or provider backups.

## Receive a file

Use **Sharing → Encrypted Sharing → Receive**. Select a package or enter the direct HTTPS file URL with your own credentials. Enter the separate key and pick an ordinary destination. Existing names are preserved. For interrupted cloud transfers, [resume the download](Cloud.md#pause-and-resume-a-download) in the same private destination folder. Use a local volume that supports macOS quarantine. Open files only from trusted senders. A matching key does not establish who sent a file.

For files up to 128 MiB, download the package using the provider's app. Open a trusted local copy of [Floppy-Recovery.html](../Companion/Floppy-Recovery.html) and choose **Received an encrypted file?**. Select the package and enter the share key. Use the 0.5.0 or newer reader for shares larger than 32 MiB. The browser saves readable content to its download location. The reader makes no server requests. Never enter a key or kit on an untrusted web page.

## Mount one vault version

Unlock the vault and choose **Finder…** alongside an active file. Confirm to open a read-only volume using the Mac's built-in WebDAV client. Floppy authenticates each requested block before returning data. Finder, Quick Look and other apps may request or cache the entire readable file. The app cannot enforce disk use or erase caches. A local user or process able to see the temporary URL or mount can access that version.

Use **Stop** in the window, lock the vault or quit Floppy. The preview also stops after 15 minutes. Close files first. After an abnormal exit, eject any stale preview volume in Finder. A successful preview checks only the blocks read. Run **Verify All** separately.

## Independent review handoff

- [ResumableDownload.swift](../Sources/Core/ResumableDownload.swift) uses a local prefix hash and conditional range requests. Review directory mutation, concurrent opens, untrusted checkpoint files, quarantine and interrupted publication. Ordinary partials contain readable content. The local checkpoint is not an independent source of authenticity.

- [ResumableUpload.swift](../Sources/Core/ResumableUpload.swift) stores a separately encrypted checkpoint alongside a normal package. Review checkpoint replacement, session URL handling, interrupted acknowledgements, server preconditions and verification after ambiguous commits. The [provider guide](Cloud.md#pause-and-resume-an-upload) describes retention and cleanup.

- [FileShare.swift](../Sources/Core/FileShare.swift) writes v2 for content above 32 MiB. The clear header is ASCII `Floppy.Share.v2` plus LF, then eight bytes of big-endian plaintext length. The fresh 256-bit per-file key protects a 256-byte zero-padded UTF-8 basename and consecutive 1 MiB chunks, with a shorter last chunk as needed. Each AES-GCM combined record has a fresh 12-byte nonce and 16-byte tag. Additional authenticated data is the version line including LF followed by the decimal plaintext length, ASCII colon and decimal index. Index −1 identifies the name, and content starts at index 0. The reader checks total length and authentication before publishing a restored file. Review memory, metadata and partial-file handling separately.
- [EncryptedShare.swift](../Sources/Core/EncryptedShare.swift) uses a new 256-bit key per package. The public header is ASCII `Floppy.Share.v1` followed by LF. It authenticates the AES-GCM combined record as additional data. The encrypted payload contains one UTF-8 basename, a zero byte and the original bytes. The key is standard Base64. File size and timing remain visible. The app does not persist keys in Activity or guarantee memory erasure.
- [CloudStore.swift](../Sources/Core/CloudStore.swift) uses ephemeral URL sessions with redirects refused, credential and cookie storage disabled, conditional creation and bounded responses. Review credential handling, provider behavior under network loss and real TLS, including proxies. Tests cover in-process fixtures, anonymous public reads and isolated HTTPS servers. Review [folder parsing](../Sources/Core/CloudList.swift) and [S3 signing](../Sources/Core/S3Signature.swift) independently.
- [FinderStream.swift](../Sources/Core/FinderStream.swift) binds to IPv4 loopback, uses a random per-session path and exposes only the selected filename. Review local URL visibility, system caching, privacy during lock and unmount, file identity and resource limits. The bridge implements the subset used by this Mac's WebDAV client.
- Compare the native and Web Crypto readers. Repeat restore and rejection checks on a fresh profile. Review the original vault format, migration, automation, app archive and agent grants separately. Record reviewer, source archive digest, hardware, OS, date, findings and retest evidence. Do not send credentials, kits or user data with findings.

## Second Mac drill

Transfer the source ZIP and compare its SHA-256 with the trusted build manifest. Unpack it on a different Apple silicon Mac with compatible Command Line Tools and run `bash Scripts/second-mac.sh` from that source directory. The script builds in a temporary directory, verifies the ad hoc bundle, restores a prebuilt synthetic vault and compares exact bytes, then tests a temporary read-only mount and the other local checks. It installs nothing. The sample kit in Samples/RestoreDrill is public and works only with the included demonstration vault. Never reuse it for private data.

Record whether this was a different physical computer, OS and tool versions, the archive digest and each result. Also test the UI, offline HTML reader, session lock, sleep, unmount and restart manually. A second local run on the build Mac does not meet this gate.

The bundle is ad hoc signed for local testing. Keep Gatekeeper enabled. Apple restricts [Developer ID certificates](https://developer.apple.com/help/glossary/developer-id-certificate/) to qualifying program members. No [notarization submission](https://developer.apple.com/help/account/certificates/create-developer-id-certificates) is part of this build.
