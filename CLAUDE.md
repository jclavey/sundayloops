# SundayLoops

Mac app for building seamlessly looping motion backgrounds (mp4) to play behind song lyrics in ProPresenter.

**`PLAN.md` is the source of truth.** It has the agreed scope, technology, loop rules, build order and risks. Read it before starting work. Work milestone by milestone, and update it when a decision changes.

## Stack

Swift, SwiftUI, Metal and AVFoundation, built with Swift Package Manager. Universal app (arm64 + x86_64), macOS 15 or later, no third-party dependencies.

### Commands

- `swift build` builds everything; shaders compile at build time (a build-tool plugin runs `xcrun metal`), so shader errors fail the build.
- `swift test` runs all tests (about 30s). They need the GPU and the hardware encoder.
- `scripts/build-app.sh` builds the universal app into `build/SundayLoops.app` and `dist/SundayLoops-<version>.zip`, ad-hoc signed. Don't use `swift build --arch arm64 --arch x86_64`: that build system can't run the shader plugin. Build each arch with `--triple` and `lipo` instead, as the script does.
- `swift run SundayLoops` runs the app without bundling it.
- `swift scripts/make-icon.swift` re-traces the icon from `branding/app-icon-mark.png` into `branding/derived/`.
- `looptool` (`swift build -c release --product looptool`, then `.build/release/looptool`): `plan` (loop solver result), `check` (loop and continuity per layer), `still`, `export … --psnr` (export, then check frames, timing, the join and per-frame quality), `verify`, `save` (read any version, write `.json` or `.mbg`), `banding`, `bench`, `gpu`. Example projects are in `Examples/`; they open in the app too.

## This machine

- Intel MacBook Pro running macOS 26.7 (the last macOS for Intel) with an AMD Radeon Pro 5300M and an Intel UHD 630.
- Xcode 26.5 is installed and active, with the Metal toolchain. All of these were checked on 2 December 2026:
  - `swift test` runs with Swift Testing. Use it for new tests.
  - `xcrun metal` and `xcrun metallib` compile shaders. Compile them at build time so errors show during the build.
  - `swift build --arch arm64 --arch x86_64` produces universal builds, but not for this package (see Commands).
  - `actool` (app icon / asset catalog) and `xctrace` (Instruments) work.
- ffmpeg is installed for inspecting output, but the app must not depend on it.
- **All testing happens here for now.** The Apple Silicon Mac Studio can't be reached easily, and arm64 code can't run here. Keep the arm64 build compiling, and say clearly when something is untested on Apple Silicon.

## Rules that are easy to break

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`. Loop length and cycle counts come from `project.loopPlan()` (the loop solver); cyclic motion uses the plan's whole cycles, never the layer's raw speed.
- **Changing the project format means a new version number and an upgrade** in `ProjectFile`, with a test that the old version loads.
- **Use integer hashing for randomness, never `sin()`-based hashes.** These can differ between GPUs, so the same project could look different on the two Macs.
- **Select the discrete AMD GPU.** The Intel GPU is about 7× slower.
- **Every layer type needs passing loop and continuity tests** before it counts as done.
- **Don't modify the source images in `branding/`.** Derive new files from them instead.
- **Export is H.264 via Apple's hardware encoder.** Use the bitrates in `PLAN.md`; don't encode without a bitrate limit. Keep the encoder primer and the static grain dither (see PLAN.md, Export): both fixed measured problems.
- **Final checks are by eye in ProPresenter.** Say what you verified yourself and what needs the user to look.
