<p align="center"><img src="branding/derived/logo-wordmark-trimmed.png" alt="SundayLoops" width="600"></p>

SundayLoops is an app for the Mac and Windows for making short motion backgrounds that loop seamlessly, for playing behind song lyrics in presentation software such as ProPresenter. You build a design from layers, choose how it moves, and export an mp4 that loops with no visible join.

> **Status: in use, not yet signed.** Version 2 is a rewrite of the original Mac app (Swift and Metal, retired in December 2026) on Tauri, Svelte and WebGPU, so that it runs on Windows too. It does everything the Mac app did, and its pictures match it. Signed downloads and installers are still to come.

## What it does

- **Layers:** a background (solid colour, linear or radial gradient, mesh gradient, or an image with a looping pan and zoom, blur, darken, tint or duotone) with effects on top (morphing colour, from colours or your own image rippling, blurry blobs, light streaks, aurora or silk waves, light rays, soft fog, and solid colour for tinting) particles (snow, embers, dust, bokeh, starfield, and sprites drawn from your own image in its own colours or tinted, turning and spinning), lens flare or light leak, and pictures (an image such as a logo, lettering or a border, keeping its transparency, placed or filling the frame, with an optional bob, drift, pulse or rock), each with opacity, blend mode (normal, screen, add, soft light, multiply), show/hide and lock. Add, duplicate, delete and reorder them.
- **Seamless loops:** every frame is calculated from the design and its position in the loop, so the last frame flows into the first. Automated checks confirm the join is invisible and the motion keeps the same speed across it.
- **Loop length is worked out for you.** Choose Shorter (about 10s), Balanced (about 20s) or Longer (about 30s), and the app finds a length that fits a whole number of turns of every moving layer, adjusting speeds by no more than 5% where it can. Set a maximum ("no longer than 20s") to keep files small, or lock the exact length yourself.
- **Motion intensity:** one slider on the Project tab makes the whole design calmer or livelier (0 to 2× every layer's speed, each kept within its own range, so at 0 most layers are still), and the loop length follows.
- **Export:** H.264 mp4 at up to 1920×1080 and 24 to 60 fps, using the computer's hardware encoder, at Standard, High or Maximum quality, with grain dither to stop dark gradients banding. Each export is checked afterwards for frame count, timing and the join.
- **Palette and grade:** a project palette of 3 to 5 colours that layers follow (each takes the colours that suit it: the darkest for a background, the lightest for particles and light), so changing it recolours the design. Built-in palettes, including church seasons, random harmonious palettes and palettes taken from an image; save your own under a name (a brand's colours, say) and choose the palette new projects start with. A final grade over everything: brightness, contrast, saturation, tint and vignette, which can fade towards a colour (or the palette's darkest) rather than black.
- **Presets and Randomise:** start from one of 15 built-in looks (general and church seasons), or save your own project or layer as a preset. Randomise shows a grid of 6 variations of your design, Subtle, Balanced or Bold, for the whole project or one layer; locked layers are left alone, and only variations that stay dark enough for lyrics and don't flash are offered.
- **Text-safe tools:** dim the centre or the lower third, where the lyrics go, and show sample lyrics over the preview, in the font your slides use (never exported), to judge readability.
- **Projects** are saved as `.sundayloop` files: one file (a zip of the project, its images and a thumbnail), so they move between Macs, Windows PCs and shared folders as they are. They save automatically and have undo and redo. Projects from before December 2026 (`.mbg` packages) open once zipped: compress the package in Finder and open the zip.
- **AI assistant control:** describe a look to Claude (Claude Code or Claude Desktop) and it builds it in the app. It can read the project, list the layer types and their settings, add, change, move and remove layers, set and save palettes, the grade and text-safe dimming, start from presets, save presets, randomise, set the loop and export settings, save a copy of the project to make a variant, render stills to see what it made (with sample lyrics on them if asked), see the motion as a filmstrip with measured speeds, run the loop checks and export (or make a small preview for you to watch). You see each change in the preview, and Edit › Undo takes back one request at a time ("Undo Claude: Add Bokeh"). Changes that put a setting out of range, make the background too bright for lyrics or make it flash are refused, with the reason.

### Planned

Christmas lighting, more image tools and particle regions; an export queue and batch variants; a gallery to open on; signed installers with updates; later, an iPad version.

## Guide

<p align="center"><img src="docs/images/layer-build-up.gif" alt="Building a design in SundayLoops: adding layers one at a time and adjusting their settings" width="800"></p>

A design is built up from layers: a background, then effects, light and particles on top. The [layer guide](docs/layers.md) describes each layer type and what its settings change.

## Requirements

- **Mac:** a recent macOS with WebGPU in its web view (tested on macOS 26, on Intel and Apple Silicon). The app is universal.
- **Windows:** Windows 10 (version 1803) or later with WebView2, 64-bit (tested on Windows 11 with NVIDIA and Intel graphics). On computers with two GPUs it uses the faster one.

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

Releases are on the [releases page](https://github.com/jclavey/sundayloops/releases). Until the app is signed, macOS blocks it the first time you open it (approve it in **System Settings → Privacy & Security**), and Windows SmartScreen warns before installing.

The original Swift app is in the git history, at the tag `swift-final`.

### AI assistant control (MCP)

The app is also a [Model Context Protocol](https://modelcontextprotocol.io) server: **Help › Connect to Claude…** shows how to connect it to Claude Code or Claude Desktop. For Claude Code on the Mac, with the app in Applications:

```sh
claude mcp add --scope user sundayloops -- '/Applications/SundayLoops.app/Contents/MacOS/SundayLoops' --mcp
```

Then ask Claude for a look, for example "make ~/Backgrounds/Advent.sundayloop: a deep blue mesh gradient with slow gold bokeh". It works on the project open in the app, opening the app if it isn't running. The two talk over a socket in the app's data folder that only your user account can use; there's no network port.

## Licence

SundayLoops is free software under the [GNU General Public License v3.0](LICENSE). The artwork in `branding/` was generated with AI tools and is included under the same licence.

SundayLoops isn't affiliated with Renewed Vision or ProPresenter.
