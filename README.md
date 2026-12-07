<p align="center"><img src="branding/derived/logo-wordmark-trimmed.png" alt="SundayLoops" width="600"></p>

SundayLoops is a Mac app for making short motion backgrounds that loop seamlessly, for playing behind song lyrics in presentation software such as ProPresenter. You build a design from layers, choose how it moves, and export an mp4 that loops with no visible join.

> **Status: early development.** The core works: layered designs, seamless loops, project files and hardware H.264 export. All the planned layer types, palettes, presets and Randomise are in; custom image overlays and the export queue are still to come. It has only been tested on an Intel Mac so far.

## What it does

- **Layers:** a background (solid colour, linear or radial gradient, mesh gradient, or an image with a looping pan and zoom, blur, darken, tint or duotone) with effects on top (morphing colour, from colours or your own image rippling, blurry blobs, light streaks, aurora or silk waves, light rays, soft fog, and solid colour for tinting) particles (snow, embers, dust, bokeh, starfield, and sprites drawn from your own image in its own colours or tinted, turning and spinning), lens flare or light leak, and pictures (an image such as a logo, lettering or a border, keeping its transparency, placed or filling the frame, with an optional bob, drift, pulse or rock), each with opacity, blend mode (normal, screen, add, soft light, multiply), show/hide and lock. Add, duplicate, delete and reorder them.
- **Seamless loops:** every frame is calculated from the design and its position in the loop, so the last frame flows into the first. Automated checks confirm the join is invisible and the motion keeps the same speed across it.
- **Loop length is worked out for you.** Choose Shorter (about 10s), Balanced (about 20s) or Longer (about 30s), and the app finds a length that fits a whole number of turns of every moving layer, adjusting speeds by no more than 5% where it can. Set a maximum ("no longer than 20s") to keep files small, or lock the exact length yourself.
- **Motion intensity:** one slider on the Project tab makes the whole design calmer or livelier (0 to 2× every layer's speed, each kept within its own range, so at 0 most layers are still), and the loop length follows.
- **Export:** H.264 mp4 at up to 1920×1080 and 24 to 60 fps, using Apple's hardware encoder, with grain dither to stop dark gradients banding. Each export is checked afterwards for frame count, timing and the join.
- **Palette and grade:** a project palette of 3 to 5 colours that layers follow (each takes the colours that suit it: the darkest for a background, the lightest for particles and light), so changing it recolours the design. Built-in palettes, including church seasons, random harmonious palettes and palettes taken from an image; save your own under a name (a brand's colours, say) and choose the palette new projects start with. A final grade over everything: brightness, contrast, saturation, tint and vignette, which can fade towards a colour (or the palette's darkest) rather than black.
- **Presets and Randomise:** start from one of 15 built-in looks (general and church seasons), or save your own project or layer as a preset. Randomise shows a grid of 6 variations of your design, Subtle, Balanced or Bold, for the whole project or one layer; locked layers are left alone, and only variations that stay dark enough for lyrics and don't flash are offered.
- **Text-safe tools:** dim the centre or the lower third, where the lyrics go, and show sample lyrics over the preview, in the font your slides use (never exported), to judge readability.
- **Projects** are saved as `.sundayloop` files: one file (a zip of the project, its images and a thumbnail), so they move between Macs, Windows and shared folders as they are. They save automatically and have undo and redo. Projects from before December 2026 (`.mbg` packages) convert with `looptool convert`.
- **AI assistant control (early):** describe a look to Claude Code and it builds the layers, through an MCP server inside the app. It can read the project, list the layer types and their settings, add, change, move and remove layers, set and save palettes, the grade and text-safe dimming, start from presets, save presets, randomise, set the loop and export settings, save a copy of the project to make a variant, render stills to see what it made (with sample lyrics on them if asked), see the motion as a filmstrip with measured speeds, run the loop checks and export (or make a small preview for you to watch). Changes that put a setting out of range, make the background too bright for lyrics or make it flash are refused, with the reason. With the app open, changes show live in the preview and each one can be undone; with it closed, it edits project files.

### Planned

Custom image overlays, a motion intensity control, an export queue and batch variants, and a gallery to open on.

## Guide

<p align="center"><img src="docs/images/layer-build-up.gif" alt="Building a design in SundayLoops: adding layers one at a time and adjusting their settings" width="800"></p>

A design is built up from layers: a background, then effects, light and particles on top. The [layer guide](docs/layers.md) describes each layer type and what its settings change.

## Requirements

- macOS 15 or later, on Apple Silicon or Intel. The app is universal, but so far it has only been tested on an Intel Mac.
- To build it: Xcode with Swift 6.1 or later and the Metal toolchain (tested with Xcode 26.5). The Command Line Tools alone aren't enough.

## Building

```sh
swift build                 # build everything (shaders compile at build time)
swift run SundayLoops       # run the app without bundling it (add --new to skip the start screen)
swift test                  # run the tests (needs a Metal GPU and the hardware H.264 encoder)
scripts/build-app.sh        # universal, ad-hoc signed app in build/ and a zip in dist/
```

The version is `AppInfo.version` in `Sources/LoopCore/AppInfo.swift`; the build number is the commit count.

### Releasing

1. Set `AppInfo.version` (for example `0.2.0`) and commit.
2. Tag the commit and push it: `git tag -a v0.2.0 -m "SundayLoops 0.2.0"`, then `git push origin main v0.2.0`.
3. Run `scripts/build-app.sh` from the tagged commit, then attach the zip to a GitHub release: `gh release create v0.2.0 dist/SundayLoops-0.2.0.zip --title "SundayLoops 0.2.0"`.

Built apps can be downloaded from the [releases page](https://github.com/jclavey/sundayloops/releases).

The app is ad-hoc signed, not notarised. The first time you open it, macOS will block it: approve it in **System Settings → Privacy & Security**.

### looptool

A command-line tool for rendering, checking and exporting projects without the app:

```sh
swift build -c release --product looptool
.build/release/looptool plan Examples/milestone2-stack.json        # loop length and cycles
.build/release/looptool check Examples/milestone2-stack.json       # loop and continuity checks
.build/release/looptool still Examples/milestone2-stack.json still.png
.build/release/looptool export Examples/milestone2-stack.json out.mp4 --psnr
```

Run it with no arguments for the full list of commands.

### AI assistant control (MCP)

`sundayloops-mcp`, inside the app, is a [Model Context Protocol](https://modelcontextprotocol.io) server. Register it with Claude Code once:

```sh
claude mcp add sundayloops -- /Applications/SundayLoops.app/Contents/MacOS/sundayloops-mcp
```

Then ask Claude Code for a look, for example "make ~/Backgrounds/Advent.sundayloop: a deep blue mesh gradient with slow gold bokeh". If the app is running, it works on the project open in the app: you see each change in the preview, and Edit › Undo takes back one request at a time ("Undo Claude: Add Bokeh"). If the app isn't running, it edits project files directly. The two talk over a socket in `~/Library/Application Support/SundayLoops/` that only your user account can use; there's no network port. Without installing the app, `swift build -c release --product sundayloops-mcp` builds it in `.build/release/`.

## Licence

SundayLoops is free software under the [GNU General Public License v3.0](LICENSE). The artwork in `branding/` was generated with AI tools and is included under the same licence.

SundayLoops isn't affiliated with Renewed Vision or ProPresenter.
