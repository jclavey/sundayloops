<p align="center"><img src="branding/derived/logo-wordmark-trimmed.png" alt="SundayLoops" width="600"></p>

<p align="center"><b><a href="https://sundayloops.app">Website</a></b> · <b><a href="https://sundayloops.app/guides">Guides</a></b> · <b><a href="https://www.youtube.com/@sundayloopsapp">YouTube</a></b> · <b><a href="https://www.instagram.com/sundayloopsapp/">Instagram</a></b></p>

SundayLoops is an app for the Mac and Windows for making short motion backgrounds that loop seamlessly, for playing behind song lyrics in presentation software such as ProPresenter. You build a design from layers, choose how it moves, and export an mp4 that loops with no visible join.

> **Status: in use.** Version 2 is a rewrite of the original Mac app (Swift and Metal, retired in December 2026) on Tauri, Svelte and WebGPU, so that it runs on Windows too. It does everything the Mac app did, and its pictures match it. It isn't signed by Apple or Microsoft yet, so the first launch on each computer needs one extra step (below).

## What it does

- **Layers:** a background (solid colour, linear or radial gradient, mesh gradient, or an image with a looping pan and zoom, blur, darken, tint or duotone) with effects on top (morphing colour, from colours or your own image rippling, blurry blobs, light streaks, aurora or silk waves, light rays, soft fog, and solid colour for tinting) particles (snow, embers, dust, bokeh, starfield, and sprites drawn from your own image in its own colours or tinted, turning and spinning), lens flare or light leak, glow (one or more soft flickering lights, in a row or along a curve), shapes and lines (neon outlines of a circle, triangle, square, diamond, hexagon or cross that turn, breathe or trace; concentric rings that ripple or turn; lines as waves, contours or a grid floor with running lights; stage beams sweeping through haze; facets of stained glass, triangles or shards; halftone dots), and pictures (an image such as a logo, lettering or a border, keeping its transparency, placed or filling the frame, flipped if you like, with an optional bob, drift, pulse or rock), each with opacity, blend mode (normal, screen, add, soft light, multiply, lighten), show/hide and lock. Add, duplicate, delete and reorder them.
- **Sprite library:** Sprites and Picture layers can use built-in white silhouettes, free to use: nativity figures and animals, stars, crosses, leaves, trees, snowflakes and full-frame hills. Search them by name or season, recolour them with the layer's colours, and flip them to face the other way. Picking one copies it into your project, so the project still opens anywhere. Your own images still work as before.
- **Seamless loops:** every frame is calculated from the design and its position in the loop, so the last frame flows into the first. Automated checks confirm the join is invisible and the motion keeps the same speed across it.
- **Loop length is worked out for you.** Choose a loop length of about 10, 20 or 30 seconds, and the app finds a length that fits a whole number of turns of every moving layer, adjusting speeds by no more than 5% where it can. Set a maximum ("no longer than 20s") to keep files small, or lock the exact length yourself. Loops are 10 to 60 seconds.
- **Motion intensity:** one slider under Whole design makes the whole design calmer or livelier (0 to 2× every layer's speed, each kept within its own range, so at 0 most layers are still), and the loop length follows.
- **Export:** H.264 mp4 at up to 1920×1080 and 24 to 60 fps, using the computer's hardware encoder, at Standard, High or Maximum quality, with grain dither to stop dark gradients banding. Each export is checked afterwards for frame count, timing and the join.
- **Palette and grade:** a project palette of 3 to 5 colours that layers follow (each takes the colours that suit it: the darkest for a background, the lightest for particles and light), so changing it recolours the design. Built-in palettes, including church seasons, random harmonious palettes and palettes taken from an image; save your own under a name (a brand's colours, say) and choose the palette new projects start with. A final grade over everything: brightness, contrast, saturation, tint, vignette, which can fade towards a colour (or the palette's darkest) rather than black, and bloom, a glow round the bright parts.
- **Presets and Randomise:** start from one of 19 built-in looks (general, church seasons and modern neon designs), or save your own project or layer as a preset. Randomise shows a grid of 6 variations of your design, Subtle, Balanced or Bold, for the whole project or one layer; locked layers are left alone, and only variations that stay dark enough for lyrics and don't flash are offered.
- **Text-safe tools:** dim the centre or the lower third, where the lyrics go, and show sample lyrics over the preview, in the font your slides use (never exported), to judge readability.
- **Projects** are saved as `.sundayloop` files: one file (a zip of the project, its images and a thumbnail), so they move between Macs, Windows PCs and shared folders as they are. They save automatically and have undo and redo. Projects from before December 2026 (`.mbg` packages) open once zipped: compress the package in Finder and open the zip.
- **AI assistant control:** SundayLoops includes an MCP server, so an AI assistant can build or change a design from a prompt, or make a loop to match your existing publicity. It can read the project, list the layer types and their settings, add, change, move and remove layers, set and save palettes, the grade and text-safe dimming, start from presets, save presets, randomise, set the loop and export settings, save a copy of the project to make a variant, render stills to see what it made (with sample lyrics on them if asked), see the motion as a filmstrip with measured speeds, run the loop checks and export (or make a small preview for you to watch). You see each change in the preview, and Edit › Undo takes back one request at a time ("Undo MCP: Add Bokeh"). Changes that put a setting out of range, make the background too bright for lyrics or make it flash are refused, with the reason.

### Planned

Christmas lighting, more image tools and particle regions; an export queue and batch variants; a gallery to open on; signed installers; later, an iPad version.

## Guides

The [guides on the website](https://sundayloops.app/guides) show how to use SundayLoops: [getting started](https://sundayloops.app/guides/getting-started) (a preset, an export and the loop in ProPresenter), [the app's window](https://sundayloops.app/guides/the-app), [each layer type and its settings](https://sundayloops.app/guides/layers), palettes and the final adjustments, loop length and motion, lyrics, presets and Randomise, and export. In the app, **Help › SundayLoops Guides** opens them.

## Installing

Download the latest version from [sundayloops.app](https://sundayloops.app/#install):

- **Mac** (Apple Silicon and Intel): `SundayLoops-<version>-mac.dmg`. Open it and drag SundayLoops to Applications.
- **Windows** (64-bit): `SundayLoops-<version>-windows-setup.exe`. It installs for your user account, with no administrator needed.

**The first time you open it.** SundayLoops isn't signed by Apple or Microsoft (that costs money each year), so each computer asks once:

- **Mac:** macOS says it can't check SundayLoops for malicious software. Click **Done**, open **System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to SundayLoops, then confirm. (Or, in Terminal, before opening it: `xattr -dr com.apple.quarantine /Applications/SundayLoops.app`.) macOS may also ask again for access to folders such as Documents after an update.
- **Windows:** if SmartScreen says "Windows protected your PC", click **More info**, then **Run anyway**. If Windows says Smart App Control blocked it, the PC only allows signed apps, and SundayLoops can't be installed on it yet.

**Updates.** SundayLoops checks for a new version when it opens and offers **Restart to Update** (or use **Help › Check for Updates…**). Updates don't need the first-launch step again.

On Windows with two GPUs it uses the faster one; **Help › Graphics** changes that.

## Requirements

- **Mac:** a recent macOS with WebGPU in its web view (tested on macOS 26, on Intel and Apple Silicon). The app is universal.
- **Windows:** Windows 10 (version 1803) or later, 64-bit, with WebView2 (built into Windows 11; the installer fetches it if needed). Tested on Windows 11 with NVIDIA and Intel graphics.

## Building

The app is in `app/`. It needs Node 22 and Rust (stable), plus Xcode on the Mac. See [app/README.md](app/README.md) for the layout, the checks and building for Windows.

```sh
cd app
npm ci                      # once
npm run tauri dev           # run the app, reloading as you edit
npm run check && npm test   # type check and tests
npx tauri build --target universal-apple-darwin --bundles app   # universal Mac app
```

CI (`.github/workflows/app.yml`) runs the checks and tests on the Mac and Windows, and builds the universal Mac app and the Windows installer for pushes to `main`.

### Releasing

1. Set the version everywhere it's kept, and commit: `node app/scripts/set-version.mjs 0.1.1`.
2. Tag the commit with a message (it becomes the release notes) and push both: `git tag -a v0.1.1 -m "What's new…"`, then `git push origin main v0.1.1`.

The release workflow (`.github/workflows/release.yml`) checks the tag matches the version, builds the Mac disk image and the Windows installer, signs the update files with the updater's key (the `TAURI_SIGNING_PRIVATE_KEY` secrets), and publishes a GitHub release with the notes. The app is downloaded only from the website, so the release has no files: they're kept for 90 days as the workflow run's `release-assembled` artifact, and copied from there to the website with `latest.json`, whose links already point at the site. Installed copies check for updates on the website only, and a release is offered once it's there. The check goes through `updates.sundayloops.app`, which counts it by version and system and nothing else (see the [privacy page](https://sundayloops.app/privacy)), or straight to the website if that doesn't answer. Only a higher version is ever offered. A version with a suffix (`0.2.0-beta.1`) becomes a pre-release, with its files attached, which isn't offered as an update. Running the workflow by hand, or a pull request that changes it, builds everything without publishing.

The updater's private key is kept outside the repository (and in the repository's secrets). If it's lost, installed copies can't be updated: they'd need installing again by hand.

The original Swift app is in the git history, at the tag `swift-final`.

### AI assistant control (MCP)

The app includes a [Model Context Protocol](https://modelcontextprotocol.io) server, so any AI assistant that supports MCP can use it: the assistant runs the app with `--mcp`. **Help › Connect to Claude…** shows how to connect Claude Code or Claude Desktop. For Claude Code on the Mac, with the app in Applications:

```sh
claude mcp add --scope user sundayloops -- '/Applications/SundayLoops.app/Contents/MacOS/SundayLoops' --mcp
```

Then ask the assistant for a look, for example "make ~/Backgrounds/Advent.sundayloop: a deep blue mesh gradient with slow gold bokeh". It works on the project open in the app, opening the app if it isn't running. The two talk over a socket in the app's data folder that only your user account can use; there's no network port.

## Licence

SundayLoops is free software under the [GNU General Public License v3.0](LICENSE). The artwork in `branding/` was generated with AI tools and is included under the same licence.

The loops you make with SundayLoops are yours, free of any conditions, including any of the built-in sprites you use in them. The GPL covers the app's code, not what you make with it.

The built-in sprite library's images (`app/public/sprite-library/`) are free to use: in loops, videos, slides, print or anything else, changed or not, with no credit needed. Formally they're dedicated to the public domain under CC0 1.0; see [its licence note](app/public/sprite-library/LICENCE.md).

SundayLoops isn't affiliated with Renewed Vision or ProPresenter.
