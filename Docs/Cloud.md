# Direct cloud transfers in Floppy 0.7.1

Open **Connect Drive → Direct Cloud** or **Shared → Encrypted Sharing → Direct cloud**. Each panel handles one file up to 4 GiB. Folder listing is optional. Floppy does not run background cloud sync or keep cloud credentials for later.

**Cost control.** The release checks used anonymous reads from public datasets and disposable servers on the build Mac for all writes. No account, storage plan, billable request credentials or external uploads were needed. For personal use, choose a server only if its request, storage and bandwidth costs are acceptable. Floppy cannot check a provider's billing plan. An upload also performs a full verification download.

## Try a public read without an account

1. Choose **Receive** and **S3 compatible**. Leave the credentials empty. Enter `https://noaa-ghcn-pds.s3.amazonaws.com/ghcnd-countries.txt` in the URL field.
2. Turn on **Download as stored, without decryption**. Click **Download**, choose a local folder outside any vault and confirm the URL. The result is a plain text file. The app verifies the local write against the bytes received. It cannot authenticate the original author.
3. For a second sample, switch to **Google Cloud Storage** and use `https://storage.googleapis.com/cloud-samples-data/ai-platform/flowers/flowers.csv`. This is a public CSV of sample image names. Neither sample is a Floppy package.

For a folder, enter the folder URL with a trailing slash, choose **List Folder**, confirm and select a file. Each page shows up to 100 immediate files. For [S3](https://docs.aws.amazon.com/AmazonS3/latest/API/API_ListObjectsV2.html) and [Google Cloud Storage](https://docs.cloud.google.com/storage/docs/xml-api/get-bucket-list), **Next Page** requests more results and **First Page** starts over. A page containing only subfolders may show no files. WebDAV shows only the first 100 files. Floppy rejects responses larger than 2 MiB per page. Enter the final file URL directly when listing is unavailable, incomplete or disallowed. URLs must use HTTPS and exclude credentials, queries, fragments and redirects. Use encoded paths such as `Demo%20folder/`.

## Provider setup

| Provider | Address format | Optional authentication for private reads, required for private writes |
|---|---|---|
| S3 compatible | `https://bucket.s3.us-east-1.amazonaws.com/folder/` or `https://server.example/bucket/folder/` | Enter the bucket region and scoped access key pair. Include a session token for temporary credentials. Floppy generates [Signature Version 4](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv-authentication-methods.html) headers and uses [conditional creation](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html). Use path-style addresses for custom servers. |
| Google Cloud Storage | `https://storage.googleapis.com/bucket/folder/` | Select **Sign in with Google** or enter your own short-lived access token for private objects. [Listing](https://docs.cloud.google.com/storage/docs/xml-api/get-bucket-list) and [conditional upload](https://docs.cloud.google.com/storage/docs/request-preconditions) use the XML API. This connects to buckets. Google Drive requires a separate integration. |
| WebDAV | `https://server.example/dav/folder/` | Enter a username and scoped app password if needed. Use a trusted server supporting [PROPFIND](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.1), GET and conditional PUT. |

Use the provider's own access controls. Restrict credentials to the minimum necessary folder and actions. Check the exact destination in the confirmation. Never paste secrets into a URL, support ticket or chat. Floppy uses ephemeral URL sessions without shared credential, cookie or response storage. Keys may exist in process memory, on your clipboard or in system caches. Changing the provider clears its credentials. Google access is restricted to the Google Cloud Storage hostname.

## Sign in to Google Cloud Storage

1. Use a trusted **Desktop app** client JSON from your own Google Cloud project's OAuth client settings. Keep the file private and outside this source tree. Floppy has no shared OAuth client. The [Google desktop app instructions](https://developers.google.com/identity/protocols/oauth2/native-app) cover creating the client and configuring consent. A test app may require adding your account as a test user. Public reads and the local test suite require no registration. Do not create billable storage for these tests.
2. In **Direct Cloud**, choose **Receive** or **Send**, then **Google Cloud Storage**. Enter a bucket URL. Select **Sign in with Google…**, choose the JSON locally and verify the client ID. The Mac opens the system browser. Review Google's consent screen and return to Floppy within three minutes.
3. Receive requests the [read-only storage scope](https://docs.cloud.google.com/storage/docs/oauth-scopes). Send needs read/write for upload and verification. These scopes can apply to multiple accessible buckets. Restrict account permissions separately. Changing direction resets sign-in.
4. **Forget Access** clears the token in the panel. It does not sign the browser out or revoke an existing Google grant. Remove the grant through your Google account if required. Floppy clears the panel credentials when starting a transfer and keeps the active request credentials in memory. It does not persist or renew tokens. If a token expires during a transfer, check for an unverified remote object and sign in again.

The [OAuth implementation](../Sources/Core/GoogleOAuth.swift) fixes Google's authorization and token URLs in code. It uses per-request state, S256 PKCE and a temporary IPv4 loopback callback on a random port. The callback accepts only a matching state and host. A provider cancellation, local Cancel or timeout closes the listener. The automated test drives a local HTTP callback and substitutes the token service. It does not sign in to a Google account.

## Large files

Floppy creates a temporary encrypted package before upload and compares the remote GET against its SHA-256 and length. **Single upload** sends a single conditional PUT. Choose it when a server lacks resumable upload support. Server limits may be lower than Floppy's 4 GiB content limit. Encrypted packages are slightly larger than the original. The progress display covers encryption, network transfer, decryption and verification. A failed upload can leave a remote object.

Allow space on the Mac for one encrypted package during upload. For a remote restore, allow space in the destination for both the encrypted download and the readable file. Choose a private local folder outside sync services. Temporary files are removed on normal completion and handled failures. A crash or forced quit can leave a hidden `.floppy-*.part` file containing readable data. Avoid quitting until work finishes or cancellation completes.

## Pause and resume a download

1. Choose **Direct Cloud → Receive → Resumable** and select the provider. Enter the exact file URL or choose a file in a listing. For ordinary files, enable **Download as stored, without decryption**. For encrypted packages, leave it off and enter the original share key.
2. Select **Start or Resume…** and a trusted private local folder outside sync and vault storage. Keep the destination and its generated `.floppydownload` subfolder together. Allow room for the full download plus the readable file if decrypting. Keep unverified partial data private. An ordinary file's partial contents are readable.
3. Click **Pause** to keep progress. To continue after closing the window or restarting the app, repeat the same settings and credentials, and select the **same destination folder**, one level above the progress subfolder. Use fresh credentials if required. Floppy checks the stored prefix before requesting the missing bytes. After a sudden quit it may repeat up to 16 MiB.
4. On success, Floppy publishes the verified file without replacing existing names and removes its progress files. An incorrect key leaves the downloaded package available for another attempt. To abandon a download, stop it and remove only the corresponding `.floppydownload` folder in Finder. **Show Last Download Folder in Finder** can locate it after an interruption.
5. If the remote version or the saved data changed, start in a new folder. If the server cannot resume, choose **Single download** to start again. A single download does not clear an abandoned checkpoint.

**Optional retries.** Enable **Retry dropped downloads up to 3 times** before starting a resumable download. The app waits 2, 4 and 8 seconds between attempts. Only a dropped connection, timeout, loss of connectivity or short response during the data request can trigger a retry. A failed initial HEAD still requires a manual retry. Pause cancels the wait. Permission failures, invalid certificates, server version changes and rejected ranges need review. If the retries run out, use the same folder to resume later. The setting starts off because each request may use additional bandwidth or incur charges.

The [download implementation](../Sources/Core/ResumableDownload.swift) uses HEAD, a known length, a strong ETag and conditional GET. A restart from a positive offset requires [HTTP 206](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.3.7), an exact Content-Range, matching length and ETag, and unencoded bytes. See [S3 object reads](https://docs.aws.amazon.com/AmazonS3/latest/API/API_GetObject.html) and [Google object reads](https://docs.cloud.google.com/storage/docs/xml-api/get-object-download). The resumable data request excludes connections macOS flags as expensive or constrained.

The progress folder contains a partial copy and a local JSON record with a destination identifier derived from the URL and settings, server ETag, lengths, file identity and SHA-256 of the saved bytes. It contains no account credentials or share key. Use only checkpoints that Floppy created in a folder you control. A local hash cannot protect a plain file against someone who can replace both its bytes and its record. Floppy checks the full local write for ordinary files and authenticates encrypted packages during decryption. Keep independent trusted checksums for critical downloads.

## Pause and resume an upload

1. Choose **Direct Cloud → Send → New resumable**. Select the file, provider, exact destination folder URL and S3 region if applicable. Keep a private record of those settings. Select **Prepare Files…** and a private local folder outside cloud sync and vault storage. Preparation encrypts the original on this Mac.
2. Keep both matching files together under their generated names. The `.floppyshare` file is the encrypted package. The `.floppyresume` file holds private upload state. **Never send the resume file to anyone.** Reveal and save the share key separately. Floppy cannot recover it. Confirm you saved it, supply the required credentials and select **Start Upload…**.
3. Choose **Pause** to stop. To continue after closing Floppy, choose **Direct Cloud → Send → Resume**, select the `.floppyresume` file and enter the original key, provider, exact URL including any trailing slash, region and fresh credentials. Select **Resume & Verify…**. An interrupted part may be resent. Leave room in temporary storage for a 16 MiB encrypted part.
4. Wait for **Encrypted copy verified** before sharing the object. Floppy rechecks the local package before resuming and downloads the published object to compare its length and SHA-256. If the final reply was lost, Floppy checks for the object first. Opening a completed checkpoint repeats verification only.
5. The local pair stays in place. Remove it in Finder once you have verified the result and no longer need it. Keep the original and an independent backup. Pausing or deleting local files leaves server data intact. Review abandoned uploads in the provider's own tools. If a session expires or partial data is missing, check for an existing object before preparing a new upload.

| Provider | How progress is recovered | Requirements and limits |
|---|---|---|
| S3 compatible | [Multipart upload](https://docs.aws.amazon.com/AmazonS3/latest/userguide/mpuoverview.html) with numbered 16 MiB parts and a saved ETag per confirmed part. The last part can be shorter. | Requires support for [conditional completion](https://docs.aws.amazon.com/AmazonS3/latest/API/API_CompleteMultipartUpload.html) and GET. Incomplete parts can incur storage charges. Check lifecycle cleanup before use. |
| Google Cloud Storage | Starts a [conditional XML API upload](https://docs.cloud.google.com/storage/docs/xml-api/post-object-resumable) and [queries the session](https://docs.cloud.google.com/storage/docs/performing-resumable-uploads) for accepted bytes on restart. | Accepts only HTTPS session URLs on the same Google storage host and object path. A session URL grants upload access. Keep it private. Tested with simulated responses. |
| WebDAV | Uploads to a temporary `.floppyshare.part` object and verifies its full prefix on restart. Publishes with MOVE and overwrite disabled. | Requires [partial PUT](https://www.rfc-editor.org/rfc/rfc9110.html#section-14.5), strong ETags, HEAD, GET, conditional writes and MOVE. Support varies. An unsupported server can leave a partial file. |

[Checkpoint implementation](../Sources/Core/ResumableUpload.swift) uses an HKDF-SHA256 key derived from the share key and encrypts each record with AES-GCM, binding it to the filename. It records the endpoint, session, progress, package size and checksum. It stores neither the share key nor account credentials. A session can still be sensitive. Avoid shared folders and keep one working copy of the pair. Uploads require manual resumption. The app does not schedule cloud transfers.

## Send and recover an encrypted copy

Choose **Send**, select a file and enter an existing folder URL. **Upload & Verify** creates a random object name. A successful response requires the downloaded ciphertext to match the entire encrypted package. Keep the original, save the share key separately and provide the recipient with independent read access. Follow the [sharing guide](Preview.md) for key delivery and recovery.

To decrypt a remote package, use **Receive**, enter the file URL or select it from a listing, leave **Download as stored** off and enter the share key. Floppy authenticates the package before saving a readable copy and requests macOS quarantine on downloaded files. Existing files are preserved. The direct transfer panel does not save a history entry, issue public links, expire access, revoke existing copies or delete remote data. A failed upload might leave an encrypted object behind. Review the folder before retrying.

## Reproduce the checks

Run these from the source root on a compatible Mac. The commands are separate so a normal build or test does not initiate public cloud requests.

```sh
swift build -c release
"$(swift build -c release --show-bin-path)/Checks" --public-cloud
Scripts/live-local.py
# Optional process interruption test with a 2 GiB + 55 byte source per server.
# Allow 16 GiB free. Both servers run on this Mac.
Scripts/live-local.py --multi-gib
Scripts/test.sh --web --finder
# Optional local 4 GiB round trip. Allow at least 12 GiB free.
"$(swift build -c release --show-bin-path)/Checks" --max-share
```

### Check the release scripts offline

Run `Scripts/test-release-wrapper.py` to exercise the [wrapper](../Scripts/release-internet.sh) with an ad hoc signed test executable. One test rewrites a disposable copy of the script while the executable runs. Bash now parses the entire run before launching the download, so an edit cannot replace the remaining checks. The harness also tests failed and incomplete diagnostics, invalid restart offsets and digests, debug output, a mismatched build number and an archive modified during execution.

After packaging, run `Scripts/verify-artifacts.sh` with the same `FLOPPY_DIST`. It checks the manifests, all three archives, the packaged source and the recovery utility against the local sample. Both checks work without a cloud connection.

### Verify the packaged Mac app over the internet

Run the following command only after [building and packaging](../README.md#build-and-verify) the release in this checkout. If using a versioned output directory, set `FLOPPY_DIST` to its absolute path. For example, use `export FLOPPY_DIST="$PWD/dist/0.7.1"` for this version.

```sh
Scripts/release-internet.sh
```

This explicit test needs at least 5 GiB free and approximately 3.9 GB of internet data plus overhead. Confirm the connection has no charges. macOS network flags do not establish billing. The script checks archive and file hashes, extracts the Mac ZIP, verifies the code signature and compares the executable before and after the run. The diagnostic runs the extracted executable with `--public-multi-gib` before the graphical interface starts. It uses no account or scheduled jobs. Normal launches do not run it.

The [diagnostic](../Sources/ReleaseRead/InternetChecks.swift) starts a second copy of that executable in worker mode. The worker exits after the first 32 MiB. The parent reopens the saved state, checks the prefix, requires a matching partial response and verifies the final size, quarantine and cleanup. It compares both the previously observed MD5 and SHA-256. If the public object changes, investigate before updating expected values. The test removes the downloaded object from its temporary folder on normal return. A forced exit of the parent may leave temporary data behind.

Require a zero exit status and the final line `PASS release application unchanged after public read`. The wrapper checks the version and build number before launch. After the diagnostic succeeds it checks the release banner, interruption, restart offset and expected SHA-256, then rechecks both signatures and the original hashes of the Mac ZIP and executable.

### Local HTTPS fixtures

The optional local script uses Python 3, OpenSSL, the system Apache and htpasswd tools, and an existing MinIO executable. It starts disposable HTTPS servers on IPv4 loopback, generates a test account and a one-day test CA, and removes the temporary directory and stops the processes on exit. Only debug checks can set a test CA, restricted to 127.0.0.1. The script does not install certificates or modify system service configurations.

### Observed on 18 December 2026

| Endpoint | Evidence | Boundary |
|---|---|---|
| Amazon S3 | Listed and downloaded NOAA's public country codes. 3,659 bytes, SHA-256 `dfc325c0f89cc6f95e03ed5d4155a78b644ad28b044017c76fcb709df104df7f` | Anonymous read only |
| Google Cloud Storage | Listed and downloaded Google's public flower dataset CSV. 321,868 bytes, SHA-256 `10a4fae611e84759b422a1bba494ea84b6f67512474cea01a9e4cbeb64143459` | Anonymous read only. Authenticated requests and resumable transfers simulated offline |
| Public Google Cloud internet restart | The public [Sentinel-2 index](https://storage.googleapis.com/gcp-public-data-sentinel-2/index.csv.gz) is a large compressed CSV. The worker exited after 32 MiB. The parent process used HTTP 206 to complete 3,896,346,349 bytes. The full file matched the previously recorded MD5 from Google's response metadata. SHA-256 `d3985ea5e9077ed524c131d6884953fd06efff2da7ba5b0012a2eba41486d313`. | Anonymous HTTPS over the internet. Single Mac, generated process interruption. The test removed its temporary data. |
| Public folder pagination | Listed two pages of 100 distinct names each for NOAA annual files on S3 and Google’s sample daisy folder. | Anonymous listing only |
| Local MinIO and Apache WebDAV | Each stored an encrypted file of 65 MiB plus 55 bytes, returned matching ciphertext, listed the file, rejected a duplicate with HTTP 412 and downloaded both the raw package and the verified original | Authenticated local HTTPS only |
| Local MinIO multipart and Apache WebDAV partial PUT | Each worker exited after confirming 32 MiB. The replacement process confirmed 48 MiB next and completed 2,147,541,383 bytes of ciphertext. Both download workers then exited at 21 MiB. Each restored the 16 MiB checkpoint, discarded the unfinished tail and used HTTP 206 to complete the package. Decrypted SHA-256 matched the original in both cases. | Generated sparse input of 2 GiB plus 55 bytes. Full encrypted bytes transferred over local TLS. |
| Google upload simulation | Accepted 8 MiB of the first part, dropped the reply, returned a 308 status range, then lost the final reply. Recovery resumed from 8 MiB and used only GET after completion. Wrong key, different destination and altered local files stopped before any request. | In-process URL protocol with synthetic credentials |
| Google OAuth in the test harness | A local HTTP callback, state mismatch, S256 PKCE proof, both scopes, simulated token exchange, denial and cancellation passed | No Google account or actual consent screen used |
| Local Mac | A sparse 4 GiB source was encrypted, verified, decrypted and compared by length and SHA-256. The isolated release check measured about 18 MiB maximum resident memory after draining temporary buffers per block. | Local storage only. This measures the check process, excluding the GUI and network stack. |
| Offline reader | Web Crypto restored a v2 package of 33 MiB plus four bytes and rejected a wrong key and a modified final block. | Node harness. Browser UI and a device matrix remain open. |
| Temporary HTTPS test server | Rejected an untrusted certificate, handled a premature disconnect and cancelled a stalled read with no output files. Paused a second download at 1 MiB, refused a concurrent writer and resumed with HTTP 206. Recovered a lost connection and stopped after three retries on repeated disconnects. Cancel, 403, 412, untrusted TLS and local replacement stopped further attempts. | Synthetic failure cases |

[Selected test output](TransferTests.txt) includes byte counts, digests, timings and the peak memory of the parent test process through each restore. Parent memory measurements exclude worker processes and servers. The graphical interface was closed in the test process. Local upload timings cover restart through readback and exclude the separate download. The optional public internet test measures start through local readback, including the forced process exit. Timing on one connection does not predict performance elsewhere.

The [packaged release test](../Scripts/release-internet.sh) ran the extracted Floppy 0.7.1 application binary in diagnostic mode. The internet transfer took 439.69 seconds through local readback and recorded 0 additional retries. Peak resident memory for the parent process was 48.9 MiB. Separate final MD5 and SHA-256 comparisons passed. The MD5 value checks agreement with previously observed server metadata. SHA-256 checks agreement with the prior verified sample. Neither establishes who created the dataset.

The local TLS write tests used the debug harness so only the test process could trust the temporary loopback certificate. The release app contains no test certificate override. The [test log](TransferTests.txt) includes SHA-256 values for the exact Mac ZIP and executable. Updating the source archive with these results left both unchanged. The previous wrapper could reread an edited script and stop after the download. An offline test reproduced that failure. The fixed wrapper completed the full internet test, verified the signatures and hashes again and exited with status 0.

Hashes identify the observed public samples. Providers may update them. The public checks additionally inspect the filenames and expected text markers. No hosted private storage writes were tested. Multi-gigabyte internet uploads, separate-machine LAN tests, background sync, live account consent and the [other release gates](Status.md) remain open.
