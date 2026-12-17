# Vault recovery and format v1

## Recover a copy

1. Gather the complete vault folder and its matching recovery kit. Preserve separate backups of each. Anyone holding both can read the archive. Keep the kit off the archive drive. The creation dialog checks a separate folder and a six-character challenge. It cannot verify that the kit is on separate physical media.
2. Use only one writer at a time. Wait for the entire folder to finish syncing before changing Macs. Use **Connect Drive → Open an existing vault**. Select the directory containing Floppy.v1, then unlock with the kit. Choose **Export All** or export individual versions to a dedicated empty destination.
3. Check **Recently Deleted** for versions marked for deletion. Restore to return one to the active list or export a readable copy directly. The app shows the 30-day date and holds deleted files until explicit purge. Purge cannot remove provider history, snapshots, backups or other exports.
4. To recover independently, build the package or use the locally built recovery executable. Replace the quoted arguments with actual paths.

```sh
dist/floppy-recover "/path/to/Vault" "/path/to/Recovery.floppykit" --verify
dist/floppy-recover "/path/to/Vault" "/path/to/Recovery.floppykit" "/path/to/Recovered"
```

The command verifies every active version before beginning output. A bad kit or damaged block stops recovery. Obtain an intact copy before retrying. The utility cannot reset lost keys. Re-run against the same output directory to recheck completed files and continue. Existing edited versions stay intact. A numbered copy is created where necessary.

Batch recovery leaves a plaintext checksums report and a hidden checkpoint containing relative output names. Keep these in a location with the same privacy as the exported files. A single-item GUI export creates just the file. Confirm any restored file opens in its intended app before relying on it. Contents, relative names and modification dates are supported. Resource forks, ACLs, tags, hard-link relationships, extended attributes, packages, sparse layout and empty directories are outside the vault format.

## Implementation reference

The authoritative reader and writer are in [Vault.swift](../Sources/Core/Vault.swift). The standalone executable shares that library. There has been no independent implementation review.

- The JSON kit has a vault UUID and a random 32-byte secret encoded as Base64. Floppy.v1 contains the random 32-byte master key sealed under that secret. Authenticated context is `key:<vault UUID>`.
- Each seal uses CryptoKit AES.GCM combined representation with a generated 12-byte nonce, ciphertext and 16-byte tag. Context strings are UTF-8. UUIDs use Swift's uppercase hyphenated representation and integers use decimal text.
- The highest numbered `catalog-N.gcm` is the current master-key encrypted JSON catalog. Context is `index:<vault UUID>:<N>`. It contains a generation and ordered items. Each entry contains id, relative path, size, modification date, SHA-256 hex hash, creation time, a random 32-byte version key and optional deleted date. Data uses Base64 and dates use JSONEncoder's default reference-date representation.
- Objects are named by entry UUID. Plaintext is divided into 1,048,576-byte blocks with a shorter final block. Concatenated authenticated seals use the version key and `file:<vault UUID>:<entry UUID>:<byte offset>:<total bytes>`. Empty files have a zero-byte payload and authenticated digest in the catalog.
- The reader checks lengths, authentication, trailing data and whole-file digest. Catalog publication uses an advisory file lock, reload of the latest generation, exclusive rename and readback. The previous generation is normally retained. Do not edit manifests manually.
- A disconnected sync service cannot provide a distributed lock. A new client cannot independently detect rollback to a complete older catalog. Object sizes, counts, timestamps, the location name and change patterns are visible. Do not use the vault as your sole copy.

## Local browser reader in 0.7.1

Choose **Shared → Show Offline Browser Reader** or open [Floppy-Recovery.html](../Companion/Floppy-Recovery.html) locally on a trusted device. Use the trusted build's checksum manifest to check the reader. Never enter a recovery kit into a remotely hosted copy.

Select the entire vault folder and the matching kit. Choose **Unlock locally**. Search by name, browse active or deleted entries, preview supported formats and save individual readable copies. The reader authenticates selected content using Web Crypto. It requires browser support for folder selection and Web Crypto. The per-file limit is 128 MiB. Use the native utility for larger files, full verification or a resumable export.

Choose **Lock** after use. An inactivity timer also locks the reader after five minutes. Save downloads to a private location. Locking cannot erase downloads, browser history, browser extensions' data or OS caches. The reader supplies no upload, guest link, account, pairing or remote revocation.

In the Mac app, supported audio and video previews use authenticated block reads. Image, first-page PDF and short text previews are for supported files only. Never treat a successful preview as proof that the entire file can be recovered. Use the verification command on a complete independent copy of the vault.

For a single .floppyshare package use [encrypted sharing](Preview.md). Its separate share key cannot unlock a vault.
