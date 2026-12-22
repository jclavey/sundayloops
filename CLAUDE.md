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
- **Releases:** `node scripts/set-version.mjs <version>`, commit, then push a tag `v<version>`: `.github/workflows/release.yml` builds the Mac disk image and Windows installer and publishes them with the updater's `latest.json`. Not signed by Apple or Microsoft (no paid signing, by decision); the updater has its own key (repository secrets; the private key is outside the repo). `src-tauri/src/shipping.rs` has the updater, files opened from Finder or Explorer, and the Windows GPU setting.
  - **Release notes need the maintainer's approval first.** They are the tag's message (an annotated tag: `git tag -a v<version> -F notes.md`; a plain tag falls back to the commit message), shown on the GitHub release and in the app's update window. Turn the commits since the last tag into a short list for the people using the app (what they'll notice, in plain words, nothing internal), show it to the maintainer, and tag only with the approved text.
  - **Then the website** (`sl site app <version>` in sundayloops-tools) makes it live for installed copies: it stages a branch in sundayloops-site; show the maintainer what it staged and push only when they say so.
- **Check mode** runs anything that needs the GPU, inside the app, set by environment variables (`SUNDAYLOOPS_RUN=parity|loop|bench|hash|checks|randomise|export|editor|files`, `SUNDAYLOOPS_SCENES`, `SUNDAYLOOPS_ARGS`, `SUNDAYLOOPS_RESULTS`, `SUNDAYLOOPS_QUIT`; a check build with `SUNDAYLOOPS_CHECK_BUILD=1`). See `app/README.md`.
- **The assistant:** `SundayLoops --mcp` is a relay registered with Claude as `sundayloops`. It answers `initialize` and `tools/list` from `src-tauri/assistant-tools.json` (regenerate with `UPDATE_ASSISTANT_TOOLS=1 npx vitest run assistant`; a test fails if it's stale) and passes tool calls to the running app over a Unix-domain socket (`assistant.sock` in the app's data folder; `SUNDAYLOOPS_SOCKET` overrides), opening the app if needed. The tools describe layer types from their declarations, so new types and settings need no changes there. Every change is checked with limits and comfort and refused with the reasons; locked layers are left alone; each change is one named undo step.

## How looping works

- **Every frame is a pure function of the project and a phase from 0 to 1.** Nothing accumulates between frames, and phase 1 must equal phase 0. Frame `i` of `N` renders phase `i / N`; frame `N` is never encoded.
- **Loop styles:** continuous (a whole number of cycles per loop), wander (noise sampled around a circle in two extra dimensions, so it fits any length) and lifetimes (particles that live a whole number of lifetimes per loop).
- **Loop length** comes from `loopPlan()` in `src/core/solver.ts`, from 10 s (since milestone 5; Swift allowed 1 s, so its frozen plans under 10 s are allowed for in the tests) to 60 s. Cyclic motion uses the plan's whole cycles, never the layer's raw speed. The project's motion intensity scales every speed setting: read speeds as they render (`renderContent` in `src/core/project.ts`), not from the layer's stored values.
- **A choice can change how a layer loops** (Sprites' Movement: Drift is lifetimes, Travel the type's continuous motion). Ask `layerMotion()` (`src/core/content.ts`) how a layer moves, never `type.motion`.

## Adding a layer type

1. **Declare it** in `src/core/data/declarations.json` (`layerTypes`): id (stored in project files: never change it), name, summary (what it looks like, for the AI assistant), role (background, overlay or either), category (the Add menu section), params (id, label, group, `type` with kind and range, default, optional `palette` pick, `visibleWhen` and `start`: the value new layers get when it isn't the default, which files without the setting keep), motion (`style`, its `speed` setting; `flicker: true` for brightness-only motion, whose turning points the loop check's step ratios can't judge; a choice's value can carry its own `motion` and `motionNote`, with the same speed setting), motionNote, shader entry point, default opacity and blend. Particle types repeat the shared particle settings (copy them from `snow` or `embers`).
2. **Write its kernel** in `public/shaders/layer-<id>.wgsl` (including `layer.wgsl`), entry point as declared. Its settings struct at `@group(0) @binding(3)` has a member per setting, **named after the setting**: `f32`/`u32`/`i32` for numbers, `u32` for choices (index in the declared list) and toggles, `array<vec4f, n>` plus `<id>Count: u32` for colours (Oklab). Continuous motion gets `loopCycles: f32` (whole cycles, signed; take `fract(cycles * phase)` before adding an offset, so phase 1 is exactly phase 0); wander gets `wanderRadius: f32`; lifetimes motion gets its speed setting as an ordinary member. The renderer fills the struct by name (`src/render/wgsl.ts`).
3. **Images** are `texture_2d<f32>` bindings **named after the setting**, with `imageSampler`; `mipBlend` is for `sample_clamp_to_zero`. Particles: build on `particles.wgsl` (fill a `ParticleField`, supply `particle_coverage`; overload the shade as `layer-sprites.wgsl` does for own colours). **Positions:** settings `x` (0 to 1 from the left) and `y` (0 to 1 up from the bottom), turned into frame coordinates with `setting_pos` (`common.wgsl`); sizes in frame heights.
4. **Test it:** `tests/shaders.test.ts` checks the declaration against the kernel. Its reference scenes (default, each choice and toggle, seed, fastest, reversed, still, at several loop lengths and frame rates) come from the declaration: record them with `app/scripts/record-references.sh`, look at the contact sheet in `app/results/`, and run `loops` and `checks` on `checks/references`. New types have no Metal reference, so Metal parity doesn't apply to them.

Settings are stored by name and missing ones take their defaults, so adding a setting needs no format upgrade; renaming or removing one does. Randomise, the inspector and the assistant's tools work from the declaration. Built-in presets (`presets.json`) must pass limits, comfort and loop checks. The user guides are on the website (`sundayloops.app/guides`, in the `sundayloops-site` repository, not here): a new layer type or setting needs a line there too.

**File versions for older apps:** an older app drops settings it doesn't know (so its next save loses them) and fails on layer types it doesn't know, but refuses a newer file version with a message to update. So a file is written as the lowest version that can read it (`fileVersion` in `src/core/file.ts`), and anything added after a release (layer type, setting, choice or grade setting) is marked `since` in the declarations: one more than the newest version that release reads (`currentVersion`). If that's above `currentVersion`, raise it and add `tests/versions/known-v<old>.json`, what the released app knows (as `known-v4.json` is for 2.0.0); a test checks every marker against those snapshots.

## Rules that are easy to break

- **Use integer hashing for randomness, never `sin()`-based hashes** (they differ between GPUs). The CPU (`src/core/hash.ts`) and GPU (`common.wgsl`) hashes must match; check mode's `hash` run checks it.
- **The discrete GPU:** WebView2 uses the integrated one unless asked; the app asks by default (`SUNDAYLOOPS_GPU=low|system` to override).
- **Every layer type needs passing loop and continuity checks** before it counts as done.
- **Changing the project format means a new version number and an upgrade** in `src/core/file.ts`, with a test that the old version loads (`tests/old`). Projects are one `.sundayloop` file (a zip); don't bring back folder packages.
- **The frozen Swift answers** (`tests/reference`, `tests/old`, the parity corpus) only change for a deliberate change in behaviour, and the commit says why.
- **The reference corpus** (`app/checks/references`, the app's own frames, not in git) is frozen the same way: a recorded scene is recorded again (`--replace`) only for a deliberate change in what it draws, and the commit says why.
- **Export is hardware H.264 through WebCodecs, always with a bitrate limit** (`src/export/rate.ts`, per platform). Keep the encoder primer (the loop's last second is encoded first and dropped) and the static 3-pixel grain dither: both fix measured problems, a quality pulse at the loop point and banding in dark gradients.
- **The page must not feel like a browser:** no browser keys, menus, selection or zoom.
- **Brand files (`branding/`, `src-tauri/icons/`) are copies.** Change them in the maintainer's brand master and copy them in; don't edit them here.
- **Final checks are by eye** in the presentation software, on the Mac and Windows. Say what you verified yourself and what needs a person to look.
