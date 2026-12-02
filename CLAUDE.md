# SundayLoops

Mac app for building seamlessly looping motion backgrounds (mp4) to play behind song lyrics in ProPresenter.

**`PLAN.md` is the source of truth.** It has the agreed scope, technology, loop rules, build order and risks. Read it before starting work. Work milestone by milestone, and update it when a decision changes.

## Stack

Swift, SwiftUI, Metal and AVFoundation, built with Swift Package Manager. Universal app (arm64 + x86_64), macOS 15 or later, no third-party dependencies.

Build and test commands: none yet. Add them here once milestone 1 sets them up.

## This machine

- Intel MacBook Pro running macOS 26.7 (the last macOS for Intel) with an AMD Radeon Pro 5300M and an Intel UHD 630.
- Xcode 26.5 is installed and active, with the Metal toolchain. All of these were checked on 2 December 2026:
  - `swift test` runs with Swift Testing. Use it for new tests.
  - `xcrun metal` and `xcrun metallib` compile shaders. Compile them at build time so errors show during the build.
  - `swift build --arch arm64 --arch x86_64` produces universal builds.
  - `actool` (app icon / asset catalog) and `xctrace` (Instruments) work.
- ffmpeg is installed for inspecting output, but the app must not depend on it.
- **All testing happens here for now.** The Apple Silicon Mac Studio can't be reached easily, and arm64 code can't run here. Keep the arm64 build compiling, and say clearly when something is untested on Apple Silicon.

## Rules that are easy to break

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`.
- **Use integer hashing for randomness, never `sin()`-based hashes.** These can differ between GPUs, so the same project could look different on the two Macs.
- **Select the discrete AMD GPU.** The Intel GPU is about 7× slower.
- **Every layer type needs passing loop and continuity tests** before it counts as done.
- **Don't modify the source images in `branding/`.** Derive new files from them instead.
- **Export is H.264 via Apple's hardware encoder.** Use the bitrates in `PLAN.md`; don't encode without a bitrate limit.
- **Final checks are by eye in ProPresenter.** Say what you verified yourself and what needs the user to look.
