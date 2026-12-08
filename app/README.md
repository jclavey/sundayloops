# SundayLoops (Tauri)

The next version of SundayLoops, for the Mac and Windows: Tauri 2, Svelte 5,
TypeScript and WebGPU (WGSL). It's being brought up to parity with the Swift
app in the repository root, which stays in use until this one passes its
checks. It started as the app-shell spike; it now draws all 18 layer types,
matching the Metal renderer, and has the core, the checks and export.

```
src/core/      project model, declarations, loop solver, file format, undo (plain TypeScript)
src/render/    WebGPU renderer and preview
src/export/    WebCodecs H.264 export and the mp4 writer
src/files/     the open project's file, images
src/editor/    Svelte interface
src/checks/    check mode's renderer checks (hash, parity with Metal, loop, speed)
public/shaders WGSL: one kernel per layer type, the particle core, output
public/projects example projects
src-tauri/     Rust: files (the .sundayloop zip), the file scope, dialogs, the window
tests/         Vitest: the core against data from the Swift code (tests/swift, tests/old)
checks/        the renderer checks' scenes, and the Windows check kit
```

## Building

Needs Node 22 and Rust (stable), plus Xcode on the Mac.

- `npm ci` once, then `npm run tauri dev` runs the app with live reloading.
- `npm run check` type checks; `npm test` runs the Vitest suites;
  `cargo test --lib --manifest-path src-tauri/Cargo.toml` the Rust tests.
- `npx tauri build --target universal-apple-darwin --bundles app` builds the
  universal Mac app into `src-tauri/target/universal-apple-darwin/release/bundle/macos/`.
- `scripts/build-windows.sh` cross-builds for Windows on a Mac (no installer)
  and makes the Windows check kit in `dist-windows/`. Installers are made by CI
  on Windows (`.github/workflows/app.yml`), which also builds the Mac app.
- `npm run swift-data` regenerates `tests/swift` and the declarations from
  the Swift code (`looptool spike-core`).

## Files

The page reads and writes files only through Rust commands, and only paths
the user picked in the app's own dialogs (remembered for the next launch), the
app's data and cache folders and the examples. See `src-tauri/src/scope.rs`.

## Check mode

Scripted runs for testing, set by environment variables: `SUNDAYLOOPS_RUN`
(`parity`, `loop`, `bench`, …, or `editor`, `files`, `export`),
`SUNDAYLOOPS_SCENES`, `SUNDAYLOOPS_ARGS` (query-string form),
`SUNDAYLOOPS_RESULTS` (default `results/`) and `SUNDAYLOOPS_QUIT`; on
Windows, `SUNDAYLOOPS_GPU=high|low`. The renderer checks need Metal's
reference frames in `checks/scenes` (made with `looptool scene`, not in git)
and a check build (`SUNDAYLOOPS_CHECK_BUILD=1`) to include them.

`SUNDAYLOOPS_RUN=export` exports projects and checks each file as the app
does after every export: `SUNDAYLOOPS_ARGS=out=<folder>&projects=<a.json>,<b.json>`,
with `quality=standard,high,maximum` (each), `qps=10,13` or `bitrates=20`
(fixed rate control, one pass, for calibration), `psnr=1` (compare every
frame with a render), `banding=0,300` (and measure banding at those frames),
`keep=0` (delete each movie after checking), `res=` and `fps=` overrides.
`scripts/build-windows.sh --export` makes the Windows export kit.
