# Updating Floppy

The first builds that can update themselves are **Mac 1.5.0 RC3** and **Windows 1.1.0 RC5**. Install one of those releases or a later build once from [GitHub Releases](https://github.com/samsaturn007-git/Floppy/releases). On Mac, drag Floppy into a writable Applications folder before launching it. On Windows, run Setup to install the app for your user.

## On your computer

Floppy checks GitHub shortly after launch and every six hours while running. The update button stays in the sidebar until you install the new build. Allow notifications to see a desktop alert, or use **Settings → Diagnostics → Check for Updates**. The Mac app menu and Windows tray menu also offer a manual check. You can turn automatic checks off in Diagnostics.

Choose **Later** to keep working. To install, finish scans and transfers, wait for pending saves, and close open files on mounted drives. Select **Update available** and approve the restart. Floppy verifies the update and closes through its normal quit process.

- **Mac** stages and checks the universal app on the same volume, exchanges it with the running copy and puts the previous bundle in Trash. If your Applications folder is read-only, use a writable folder or install the DMG manually.
- **Windows** starts the verified installer, waits for the existing process to finish and restarts the per-user app. Updating from the portable copy leaves its folder intact and installs or updates the per-user copy. Keep using the Start menu shortcut after upgrading. Read the [Windows rollback instructions](../Windows/README.md#updating-or-removing-the-installed-app).

The update checks contact GitHub for public release metadata. Files, scan results, account settings and OAuth credentials stay out of these requests. The app downloads the installer or app ZIP only after confirmation. Google Drive sign-in is independent of updating Floppy.

## Publishing a new build

A GitHub **Release** with the correct platform tag, package and signed manifest triggers the notification. Pushing a source commit, creating a tag by itself, or leaving a release in draft does not notify users. Public release candidates are eligible. Do not overwrite an existing release to deliver an update.

1. Increase the version and build number. On Mac set `CFBundleShortVersionString`, `CFBundleVersion` and `FloppyReleaseTag` in [Info.plist](../Scripts/Info.plist). On Windows set `version` and `windowsVersion` in [package.json](../Windows/package.json), update the lockfile and match the Explorer package version. Keep Mac build numbers increasing across releases, and increase Windows file versions. Example tags are `v1.5.0-mac-rc.4` and `v1.1.0-windows-rc.6`.
2. Build from the intended source with the publisher key outside Git. [sign-update.mjs](../Scripts/sign-update.mjs) reads `FLOPPY_UPDATE_KEY` or `~/Library/Application Support/Floppy Developer/UpdateSigning.pem`. It checks the private key against the public key in the package. Retain an independent secure backup of the private key. Replacing just the public key in a new build prevents earlier installations from accepting it.
3. Run the platform tests, push the release commit to `main`, and publish from the same clean checkout. Keep private notes and logs outside the source tree. The release script uploads only the named files, checks every GitHub digest and publishes a prerelease. The stable release remains unchanged.

### Mac

With the Google desktop registration configured, run these commands from the repository root. The example uses the existing ad hoc test build. Developer ID signing and notarization are separate from update signing.

```sh
export FLOPPY_DIST="$PWD/dist/Mac-candidate" FLOPPY_UNIVERSAL=1 FLOPPY_HARDENED=1
Scripts/build.sh release
Scripts/m9-audit.py --configured
Scripts/package.sh
Scripts/verify-artifacts.sh
Scripts/package-dmg.sh
(
  cd "$FLOPPY_DIST"
  cp Floppy.app/Contents/Resources/{Floppy-Desktop.zip,Floppy.mcpb} .
  v=$(plutil -extract CFBundleShortVersionString raw Floppy.app/Contents/Info.plist)
  shasum -a 256 "Floppy-$v.dmg" Floppy-Mac.zip Floppy-Recovery.html Floppy-Recovery.zip \
    Floppy-Desktop.zip Floppy.mcpb Floppy-Source.zip Floppy-Update.json > "Floppy-$v.sha256"
)
Scripts/publish-build.sh mac "$FLOPPY_DIST" "$FLOPPY_DIST/notes.md"
```

### Windows

Use a Mac with the [Windows build tools](../Windows/BUILD.md) installed.

```sh
(cd Windows && npm run check && npm run build && npm run verify)
Scripts/publish-build.sh windows dist/Windows dist/Windows/notes.md
```

### Verification

Both apps compare releases by platform and numeric version. They verify the Ed25519 signature on the exact manifest payload and check its tag, build, filename, byte count and SHA-256. Mac also validates the app identity, metadata and code signature before exchanging files. Windows Setup opens a handle to the initiating Floppy process before waiting for it to exit.

Run the Mac verification fixture against a package directory that contains the app, ZIP and signed manifest. This exercises a disposable installation and rollback.

```sh
swiftc -swift-version 5 -parse-as-library Sources/Floppy/UpdateFeed.swift Scripts/UpdateChecks.swift -o .build/update-checks
.build/update-checks "$FLOPPY_DIST"
(cd Windows && node --test tests/updates.test.js)
```
