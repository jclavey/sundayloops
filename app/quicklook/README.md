# Quick Look thumbnails (Mac)

An app extension that shows a `.sundayloop` file as its design in Finder, the Open and Save panels and Spotlight. It draws the `thumbnail.png` the app saves in every project file (640 × 360 since 0.1.2; files saved earlier have a 320 × 180 one, which looks soft at large icon sizes until they're saved again). At 64 points and up (icon and gallery views) the app's icon is drawn in the bottom-right corner, so a project isn't mistaken for the video exported from it; it's `src-tauri/icons/128x128@2x.png`, copied into the extension by the build. A file without a thumbnail gets the ordinary document icon.

- `ThumbnailProvider.swift`: the extension (`QLThumbnailProvider`).
- `ProjectZip.swift`: reads the thumbnail from the zip without a zip library (stored or deflated, at the top or in one folder, as `read_thumbnail` in `src-tauri/src/files.rs` does).
- `Info.plist`, `Thumbnails.entitlements`: the extension's bundle (`uk.clavey.sundayloops.thumbnails`, App Sandbox).
- `test-zip/`: a command-line check of the zip reader.

It's Swift because app extensions are Objective-C classes loaded by macOS. It's built with `swiftc` directly (no Xcode project) by `scripts/build-quicklook.sh`:

```sh
scripts/build-quicklook.sh                 # quicklook/build/SundayLoopsThumbnails.appex, universal, ad hoc
scripts/build-quicklook.sh --zip FILE...   # the zip reader on project files
scripts/build-quicklook.sh --try "" FILE... # a copy of the release build with it inside, registered; thumbnails with qlmanage
scripts/build-quicklook.sh --untry         # unregister and delete that copy
```

With the trial copy registered, Finder and the Open panel use it straight away (`qlmanage -r cache` clears old thumbnails). Note that `qlmanage -t` without `-x` never gets an answer from an extension; the script uses `-x`.

## Not in the app yet

The extension isn't in the release bundle while the app is ad hoc signed: an extension inside an app that isn't signed with a Developer ID and notarised may not be loaded on other Macs. To ship it, with signing in place:

1. In the release workflow, before `tauri build`: `SIGN_IDENTITY="Developer ID Application: …" scripts/build-quicklook.sh`. That signs it with the hardened runtime and a timestamp.
2. In `tauri.conf.json`, `bundle.macOS.files`: `"PlugIns/SundayLoopsThumbnails.appex": "../quicklook/build/SundayLoopsThumbnails.appex"`. Tauri then signs the app around it, and notarisation covers both.
3. Check on a clean Mac (and the Apple Silicon one) that `pluginkit -m -i uk.clavey.sundayloops.thumbnails` lists it after the app is first opened, and that Finder shows designs.
