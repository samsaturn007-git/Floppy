# Orbit Relay

A six-sector Mac puzzle game for trying Floppy’s on-demand cloud reads. Glide until a wall stops you. Collect three stars and fly through the purple gate. Use the arrow keys or WASD, **R** to restart a sector and **Esc** to quit.

![Orbit Relay displaying the second sector while running from Google Drive](Gameplay.png)

## Play

Build on a Mac with the Swift toolchain and macOS 26.2 SDK or later. From the repository root, run `Samples/OrbitRelay/build.sh`. The build creates an ad hoc signed universal app and six sky textures in `dist/Orbit Relay`.

Copy the **entire Orbit Relay folder** into your cloud drive once. Keep **Levels** beside **Orbit Relay.app**. Wait for uploads to finish. In Floppy open **Cloud Drive → Workspaces → Cloud Game**, select that remote folder and its app, then choose **Stream & Play → Open With Folder**. After playing, quit the game and choose **End Stream**.

## Replay test

After building Floppy and Orbit Relay, run the following command from the repository root.

```sh
Scripts/live-local.py --drive --stream --game --packaged
```

This uses a disposable local HTTPS WebDAV server with Apache, OpenSSL and MinIO. The test opens a game window and sends arrow keys only to that window. It checks the mounted app path, the move counts (5 and 8), the six collected stars and the server’s file requests. It saves the second sector to `.build/OrbitRelay.png`. The replay stops before the third sector so the log can catch unwanted downloads.

Run `Scripts/cloud-helper.sh --test-game` to test simultaneous reads, cache eviction, short responses and retries independently of the graphical app.
