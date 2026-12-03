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
  SundayLoops/  SwiftUI app
  looptool/     command-line render, loop check and export, for testing
Tests/          Swift Testing suites for each library
Examples/       example projects (JSON); they open in the app too
```

### Commands

- `swift build` builds everything; shaders compile at build time (a build-tool plugin runs `xcrun metal`), so shader errors fail the build.
- `swift test` runs all tests (about 30s). They need a Metal GPU and Apple's hardware H.264 encoder. Use Swift Testing for new tests.
- `scripts/build-app.sh` builds the universal app into `build/SundayLoops.app` and `dist/SundayLoops-<version>.zip`, ad-hoc signed. Don't use `swift build --arch arm64 --arch x86_64`: that build system can't run the shader plugin. Build each arch with `--triple` and `lipo` instead, as the script does.
- `swift run SundayLoops` runs the app without bundling it.
- `swift scripts/make-icon.swift` re-traces the icon from `branding/app-icon-mark.png` into `branding/derived/`.
- `looptool` (`swift build -c release --product looptool`, then `.build/release/looptool`): `plan` (loop solver result), `check` (loop and continuity per layer), `still`, `export … --psnr` (export, then check frames, timing, the join and per-frame quality), `verify`, `save` (read any version, write `.json` or `.mbg`), `banding`, `bench`, `gpu`.

## How looping works

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`; frame `N` is never encoded.
- **Loop styles:** continuous (a whole number of cycles per loop), there-and-back (whole round trips) and wander (noise sampled around a circle in two extra dimensions, so it fits any length).
- **Loop length** comes from `project.loopPlan()`, the loop solver in `LoopCore/LoopSolver.swift`. Cyclic motion uses the plan's whole cycles, never the layer's raw speed.

## Rules that are easy to break

- **Use integer hashing for randomness, never `sin()`-based hashes.** These can differ between GPUs, so the same project could look different on two Macs. The CPU and GPU hashes must match (a test checks this).
- **Select the discrete GPU** on Macs that have two; integrated GPUs are much slower.
- **Every layer type needs passing loop and continuity tests** before it counts as done.
- **Changing the project format means a new version number and an upgrade** in `ProjectFile`, with a test that the old version loads.
- **Export is H.264 via Apple's hardware encoder,** always with a bitrate limit (see `ExportSettings.swift`). Keep the encoder primer (the loop's last second is encoded before frame 0 and dropped) and the static 3-pixel grain dither: both fix measured problems, a quality pulse at the loop point and banding in dark gradients.
- **Don't modify the source images in `branding/`.** Derive new files from them instead.
- **Final checks are by eye** in the presentation software. Say what you verified yourself and what needs a person to look.
