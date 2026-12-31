# SundayLoops

App for the Mac and Windows for building seamlessly looping motion backgrounds (mp4) to play behind song lyrics in presentation software such as ProPresenter. Designs are built from layers (a background, then effects, particles and images) and exported as H.264.

See `README.md` for what the app does and `app/README.md` for the layout, check mode and building for Windows. If a `CLAUDE.local.md` exists, it has the maintainer's own notes and takes precedence.

## Stack

Tauri 2, Svelte 5 (with Vite, not SvelteKit), TypeScript and WebGPU (WGSL), with a little Rust for native work only: files, the `.sundayloop` zip, the file scope, dialogs, the window, the assistant's socket and relay. The web view is WebKit on the Mac and WebView2 (Chromium) on Windows; both must work. Universal Mac app (arm64 + x86_64) and Windows x64. Keep dependencies few and pinned.

The original Swift/Metal app was retired in December 2026; it's in git history at the tag `swift-final`. Its answers are kept as frozen test data (below).

```
app/
  src/core/       project model, declarations, loop solver, file format, undo, limits, randomise, presets (plain TypeScript, no Svelte)
  src/core/data/  declarations.json (every layer type, blend mode, grade setting and limit) and presets.json: the source
  src/render/     WebGPU renderer, preview, images, WGSL loading and struct packing
  src/export/     WebCodecs H.264 export, the mp4 writer, rate control per platform, checks after export
  src/checks/     check mode: hash, parity with Metal, loop, speed, comfort, safe randomise
  src/editor/     Svelte interface; src/ui/ the component library (Bits UI)
  src/files/      the open project's file, images, the user's palettes and presets
  src/assistant/  the AI assistant's tools, run in the app
  public/shaders/ WGSL: layer-<id>.wgsl per type, common, particles, grade, output
  public/sprite-library/ the built-in sprites (CC0): copied in by the tools repository's `sl sprites sync app`, never edited here
  src-tauri/      Rust (files, scope, window, socket, MCP relay)
  tests/          Vitest; tests/reference and tests/old are the Swift app's answers, frozen
  checks/         check-mode scenes (the Metal parity corpus and the reference corpus, not in git) and the Windows check kit
branding/         the README's wordmark (the brand's master copy is elsewhere: see CLAUDE.local.md)
Examples/         older example projects (JSON, version 2), used by the Windows export checks
```

### Commands (in `app/`)

- `npm ci` once; `npm run tauri dev` runs the app with live reloading.
- `npm run check` type checks; `npm test` runs Vitest (a few seconds, no GPU); `cargo test --lib --manifest-path src-tauri/Cargo.toml` the Rust tests (cargo is in `~/.cargo/bin`).
- `npx tauri build --target universal-apple-darwin --bundles app` builds the universal Mac app. `scripts/build-windows.sh` cross-builds for Windows on a Mac and makes the Windows check kits; installers come from CI on Windows.
- **Releases:** `node scripts/set-version.mjs <version>`, commit, then push a tag `v<version>`: `.github/workflows/release.yml` builds the Mac disk image and Windows installer and publishes the notes as a GitHub release. The files aren't on the release (the app is downloaded only from the website; a pre-release does have them): they're the run's `release-assembled` artifact, kept 90 days, which `sl site app` copies to the site with the updater's `latest.json`. Not signed by Apple or Microsoft (no paid signing, by decision); the updater has its own key (repository secrets; the private key is outside the repo). `src-tauri/src/shipping.rs` has the updater, files opened from Finder or Explorer, and the Windows GPU setting.
  - **Release notes need the maintainer's approval first.** They are the tag's message (an annotated tag: `git tag -a v<version> -F notes.md`; a plain tag falls back to the commit message), shown on the GitHub release and in the app's update window. Turn the commits since the last tag into a short list for the people using the app (what they'll notice, in plain words, nothing internal), show it to the maintainer, and tag only with the approved text.
  - **Then the website** (`sl site app <version>` in sundayloops-tools) makes it live for installed copies: it stages a branch in sundayloops-site; show the maintainer what it staged and push only when they say so.
- **Check mode** runs anything that needs the GPU, inside the app, set by environment variables (`SUNDAYLOOPS_RUN=parity|loop|bench|hash|checks|randomise|export|editor|files`, `SUNDAYLOOPS_SCENES`, `SUNDAYLOOPS_ARGS`, `SUNDAYLOOPS_RESULTS`, `SUNDAYLOOPS_QUIT`; a check build with `SUNDAYLOOPS_CHECK_BUILD=1`). See `app/README.md`.
- **The assistant:** `SundayLoops --mcp` is a relay registered with Claude as `sundayloops`. It answers `initialize` and `tools/list` from `src-tauri/assistant-tools.json` (regenerate with `UPDATE_ASSISTANT_TOOLS=1 npx vitest run assistant`; a test fails if it's stale) and passes tool calls to the running app over a Unix-domain socket (`assistant.sock` in the app's data folder; `SUNDAYLOOPS_SOCKET` overrides), opening the app if needed. The tools describe layer types from their declarations, so new types and settings need no changes there. Every change is checked with limits and comfort and refused with the reasons; locked layers are left alone; each change is one named undo step.

## How looping works

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`; frame `N` is never encoded.
- **Loop styles:** continuous (a whole number of cycles per loop), wander (noise sampled around a circle in two extra dimensions, so it fits any length) and lifetimes (particles that live a whole number of lifetimes per loop).
- **Loop length** comes from `loopPlan()` in `src/core/solver.ts`, from 10 s (since milestone 5; Swift allowed 1 s, so its frozen plans under 10 s are allowed for in the tests) to 60 s. Cyclic motion uses the plan's whole cycles, never the layer's raw speed. The project's motion intensity scales every speed setting: read speeds as they render (`renderContent` in `src/core/project.ts`), not from the layer's stored values.
- **A choice can change how a layer loops** (Sprites' Movement: Drift is lifetimes, Travel the type's continuous motion). Ask `layerMotion()` (`src/core/content.ts`) how a layer moves, never `type.motion`.

## Layer types and effects

**Use the `sundayloops-effect` skill** (`.claude/skills/sundayloops-effect/`) for any work on a layer type: adding one, changing a setting, choice or how it draws or moves. It is the only place the rules for declarations, kernels, settings, `since` markers and file versions for older apps, references and checks are written. Read it before starting.

## Rules that are easy to break

- **Use integer hashing for randomness, never `sin()`-based hashes** (they differ between GPUs). The CPU (`src/core/hash.ts`) and GPU (`common.wgsl`) hashes must match; check mode's `hash` run checks it.
- **The discrete GPU:** WebView2 uses the integrated one unless asked; the app asks by default (`SUNDAYLOOPS_GPU=low|system` to override).
- **Changing the project format means a new version number and an upgrade** in `src/core/file.ts`, with a test that the old version loads (`tests/old`). Additions to the declarations use `since` markers instead (the `sundayloops-effect` skill). Projects are one `.sundayloop` file (a zip); don't bring back folder packages.
- **The frozen Swift answers** (`tests/reference`, `tests/old`, the parity corpus) only change for a deliberate change in behaviour, and the commit says why.
- **The reference corpus** (`app/checks/references`, the app's own frames, not in git) is frozen the same way: a recorded scene is recorded again (`--replace`) only for a deliberate change in what it draws, and the commit says why.
- **Export is hardware H.264 through WebCodecs, always with a bitrate limit** (`src/export/rate.ts`, per platform). Keep the encoder primer (the loop's last second is encoded first and dropped) and the static 3-pixel grain dither: both fix measured problems, a quality pulse at the loop point and banding in dark gradients.
- **The page must not feel like a browser:** no browser keys, menus, selection or zoom.
- **Brand files (`branding/`, `src-tauri/icons/`) are copies.** Change them in the maintainer's brand master and copy them in; don't edit them here.
- **Final checks are by eye** in the presentation software, on the Mac and Windows. Say what you verified yourself and what needs a person to look.
