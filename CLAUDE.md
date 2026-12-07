# SundayLoops

Mac app for building seamlessly looping motion backgrounds (mp4) to play behind song lyrics in presentation software such as ProPresenter. Designs are built from layers (a background, then effects, particles and images) and exported as H.264.

See `README.md` for what the app does and how to build it. If a `CLAUDE.local.md` exists, it has the maintainer's own notes and takes precedence.

## Stack

Swift, SwiftUI, Metal and AVFoundation, built with Swift Package Manager. Universal app (arm64 + x86_64), macOS 15 or later, no third-party dependencies. Building and testing need full Xcode (with the Metal toolchain), not just the Command Line Tools.

```
Sources/
  LoopCore/     project model, loop solver, layer stack, file format, undo (no UI or GPU code)
  LoopRender/   Metal renderer, shaders, loop checks
  LoopExport/   hardware H.264 encoder, post-export checks
  LoopAssistant/ the AI assistant's tools and a hand-written MCP server (JSON-RPC over stdio)
  SundayLoops/  SwiftUI app
  looptool/     command-line render, loop check and export, for testing
  sundayloops-mcp/ MCP server executable, bundled beside the app's executable
Tests/          Swift Testing suites for each library
Examples/       example projects (JSON); they open in the app too
```

### Commands

- `swift build` builds everything; shaders compile at build time (a build-tool plugin runs `xcrun metal`), so shader errors fail the build.
- `swift test` runs all tests (about 30s). They need a Metal GPU and Apple's hardware H.264 encoder. Use Swift Testing for new tests.
- `scripts/build-app.sh` builds the universal app into `build/SundayLoops.app` and `dist/SundayLoops-<version>.zip`, ad-hoc signed. Don't use `swift build --arch arm64 --arch x86_64`: that build system can't run the shader plugin. Build each arch with `--triple` and `lipo` instead, as the script does.
- `swift run SundayLoops` runs the app without bundling it.
- `swift scripts/make-icon.swift` re-traces the icon from `branding/app-icon-mark.png` into `branding/derived/`.
- `sundayloops-mcp` (`swift build -c release --product sundayloops-mcp`): the MCP server. It reads one JSON-RPC message per line on stdin and writes replies to stdout; nothing else may go to stdout. Tools are in `LoopAssistant/AssistantTools.swift` and describe the layer types from their declarations, so new types and settings need no changes there. Every change is checked with `Limits` and `ComfortCheck` and refused with the reasons; locked layers are left alone. Each tool call goes to the running app over a Unix socket in Application Support if the app is listening (`AssistantRouter`; the app side is `AppModel+Assistant.swift`), otherwise it works on files. In the app, tools run off the main thread and touch the model only to read it and to commit, as one named undo step. `SUNDAYLOOPS_SOCKET` overrides the socket path for both.
- `looptool` (`swift build -c release --product looptool`, then `.build/release/looptool`): `plan` (loop solver result), `check` (loop and continuity per layer), `motion` (measured speed and change per layer), `still`, `limits` (setting limits, brightness and flashing), `export … --psnr` (export, then check frames, timing, the join and per-frame quality), `verify`, `save` (read any version, write `.json` or `.sundayloop`), `convert` (old `.mbg` packages to `.sundayloop`), `presets` (still, limits and comfort for each built-in preset), `randomise` (checked variations as stills and projects), `banding`, `bench`, `gpu`.

## How looping works

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`; frame `N` is never encoded.
- **Loop styles:** continuous (a whole number of cycles per loop), there-and-back (whole round trips) wander (noise sampled around a circle in two extra dimensions, so it fits any length) and lifetimes (particles that live a whole number of lifetimes per loop, so they fit any length).
- **Loop length** comes from `project.loopPlan()`, the loop solver in `LoopCore/LoopSolver.swift`. Cyclic motion uses the plan's whole cycles, never the layer's raw speed. The project's motion intensity scales every speed setting (within its range): read speeds as they render, through `Project.renderContent` (or `LayerContent.scaledMotion`), not from `layer.content`.

## Adding a layer type

Each layer type is self-contained; adding one doesn't touch any other type or shared code.

1. **Declare it** in `Sources/LoopCore/LayerTypes/<Name>.swift` as `extension LayerType { public static let <name> = LayerType(...) }`: id (stored in project files: never change it), name, summary (what it looks like, for the AI assistant), role (background, overlay or either), category (the Add Layer menu section: colour, light, particles or images), settings (`ParamSpec`: id, label, kind, default, group, optional `visibleWhen`), motion (`MotionSpec`), shader name, default opacity and blend mode. Add it to `LayerTypes.all` in `LayerType.swift`.
2. **Write its kernel** in `Sources/LoopRender/Shaders/layer-<id>.metal`, including `Layer.h`. Its `[[buffer(1)]]` struct has a member per setting, **named after the setting**: `float`/`int`/`uint` for numbers, `uint` for choices (index in the declared list) and toggles, `float4 <id>[n]` plus `uint <id>Count` for colours (Oklab). Continuous motion gets `float loopCycles` (whole cycles per loop, signed); wander gets `float wanderRadius`; lifetimes motion gets its speed setting as an ordinary member. The renderer fills the struct by name from Metal's reflection data, so there's no Swift copy to keep in step.
3. **Test it:** `layerTypesMatchTheirShaders` checks every setting reaches the shader and every member is filled. Add loop and continuity tests across loop styles, durations, seeds and frame rates (see `LoopRenderTests`).

**Particles:** a particle type builds on the particle core in `Shaders/Particles.h` (stateless particles on depth planes, found through a grid; flow, lifetimes, drift, sway, twinkle) and the shared settings in `LoopCore/Particles.swift`. Its kernel fills a `ParticleField` and supplies the particle's shape. See `layer-snow.metal` (flow) and `layer-embers.metal` (lifetimes). Particles take the layer's colours; to give them their own (as sprites do from an image), overload `particle_shade` for the shape, as `layer-sprites.metal` does. In shaders, do whole-number arithmetic (life counts, wrap counts) with integers: fast maths can make `7.0 / 7.0` come out just under 1.

**Images:** any type can have image settings (`ParamKind.image`). The value is a file name in the project's `assets/` folder (`ImageAssets` imports and scales them down). An image isn't a struct member: the kernel takes it as a `texture2d<float, access::sample>` argument **named after the setting**, at index 2 or above. The renderer loads, caches and mipmaps it and binds it by name (`ImageTextures`); a missing image gets a dark grey placeholder. The renderer's `assetFolder` must be set to the project's assets.

**Positions** are the same in every type: settings `x` (0 to 1 across from the left) and `y` (0 to 1 up from the bottom), with ranges past 0 to 1 where a point can sit off the frame. In the kernel, `setting_pos(m.x, m.y, u.size)` (in `Common.h`) turns them into `frame_pos` coordinates. Sizes and distances stay in frame heights.

Colours settings can follow the project palette (stored as `"palette"`): give each one a `palette:` pick (`PalettePick`: darkest, lightest, all, dark and light, accent) for the colours that suit it. The renderer fills them in before packing, so kernels never see the difference.

Randomise (`LoopCore/Randomiser.swift`) also works from the declaration: numbers move within their range (a `%.0f` format marks a count, kept whole), the motion speed scales rather than shifts (so 0 stays still), and bold may change choices. `SafeRandomiser` (LoopRender) keeps only variations that pass `Limits` and `ComfortCheck`. Built-in presets are in `LoopCore/Presets.swift`, made from layer types and palettes; each must pass the limits, comfort and loop checks (`PresetRenderTests`, or `looptool presets`).

The settings panel is generated from the declaration. Settings are stored by name, and missing ones take their defaults, so adding a setting to an existing type doesn't need a format upgrade. Renaming or removing one does.

## Rules that are easy to break

- **Use integer hashing for randomness, never `sin()`-based hashes.** These can differ between GPUs, so the same project could look different on two Macs. The CPU and GPU hashes must match (a test checks this).
- **Select the discrete GPU** on Macs that have two; integrated GPUs are much slower.
- **Every layer type needs passing loop and continuity tests** before it counts as done.
- **Changing the project format means a new version number and an upgrade** in `ProjectFile`, with a test that the old version loads.
- **Export is H.264 via Apple's hardware encoder,** always with a bitrate limit (see `ExportSettings.swift`). Keep the encoder primer (the loop's last second is encoded before frame 0 and dropped) and the static 3-pixel grain dither: both fix measured problems, a quality pulse at the loop point and banding in dark gradients.
- **Don't modify the source images in `branding/`.** Derive new files from them instead.
- **Final checks are by eye** in the presentation software. Say what you verified yourself and what needs a person to look.
