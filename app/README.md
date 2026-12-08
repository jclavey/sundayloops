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
src/assistant/ the AI assistant's tools, run in the app
public/shaders WGSL: one kernel per layer type, the particle core, output
public/projects example projects
src-tauri/     Rust: files (the .sundayloop zip), the file scope, dialogs, the window,
               the assistant's socket and its MCP relay (SundayLoops --mcp)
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

## AI assistant control (MCP)

Describe a look to Claude and it builds it in the app: it reads the project,
adds and changes layers, sets palettes, the grade, the loop and export, renders
stills and filmstrips to see what it made, runs the checks and exports. The
tools are the Swift app's, with the same names and wording. Changes that put a
setting out of range, make the background too bright for lyrics or make it
flash are refused with the reason; each change is one undo step
("Undo Claude: Add Snow").

Help › Connect to Claude… shows the command for this copy of the app. On the
Mac, with the app in Applications:

```
claude mcp add --scope user sundayloops-next -- '/Applications/SundayLoops.app/Contents/MacOS/SundayLoops' --mcp
```

On Windows it's the installed `SundayLoops.exe`, quoted, with `--mcp`. It's
`sundayloops-next` until the Swift app (registered as `sundayloops`) is
retired.

`SundayLoops --mcp` is a relay: it answers MCP's `initialize` and
`tools/list` itself (from `src-tauri/assistant-tools.json`, generated from
`src/assistant/specs.ts`: `UPDATE_ASSISTANT_TOOLS=1 npx vitest run assistant`
rewrites it, and a test fails if it's stale), and passes each tool call to the
running app, opening the app first if it isn't running. They talk over a
Unix-domain socket, `assistant.sock` in the app's data folder (Windows 10 1803
and later have these too), which only your user account can open; there's no
network port. `SUNDAYLOOPS_SOCKET` sets another path, for both.

## Files

The page reads and writes files only through Rust commands, and only paths
the user picked in the app's own dialogs (remembered for the next launch), the
app's data and cache folders and the examples. See `src-tauri/src/scope.rs`.
Paths an assistant tool call names (a project to open or create, an image, an
export) are allowed too, since only the user's own relay can reach the socket.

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
