---
name: sundayloops-effect
description: The rules and workflow for SundayLoops layer types (effects, particle types, modifiers): declarations, WGSL kernels, settings, file versions for older apps, references and checks. Use whenever adding or changing a layer type or one of its settings or choices, changing how an effect draws or moves, prototyping a look, porting an idea from a ShaderToy/GLSL/React Bits shader, or picking shader techniques (noise, warping, Voronoi, SDF shapes, kaleidoscope, volumetric light, lighting, post effects).
---

# Building a SundayLoops effect

This skill is the only place the rules for layer types are written down. `CLAUDE.md` keeps what applies to the whole app, so read it too: "How looping works" (every frame is a pure function of the project and a phase from 0 to 1, the loop styles, the solver, motion intensity, `layerMotion()`) and "Rules that are easy to break" (integer hashing, file format changes, frozen corpora, final checks by eye). If `CLAUDE.local.md` and `notes/` exist (the maintainer's, git-ignored), `notes/FutureEffects.md` has each planned effect's agreed description and section 5 (crisp looks: encoding, comfort, readability).

Most GPU-shader material (ShaderToy, the technique files here) assumes free-running `iTime`, `sin()` hashes and feedback buffers. None of those are allowed here, so translate the idea and write the code fresh.

## Files in this skill

- `loops.md`: the loop styles as WGSL (continuous, wander, lifetimes, flicker, tiled noise scroll, stepped changes) with code from the existing kernels. **Read it before writing any motion.**
- `translate.md`: GLSL/ShaderToy to SundayLoops WGSL: what each construct becomes and what can't come across.
- `techniques/*.md` (optional, not in git, made by `./fetch-techniques.sh`): GLSL maths references from shader-dev (MIT), with `sin` hashes removed. Read only the ones the routing table points to. If the folder is missing, work without it, or run the script. The licence notes are in `README.md`.

## Workflow

1. **Pin the look and the loop.** Say in a sentence what it looks like and how it moves, then pick the loop style (`loops.md`). Decide what one "cycle" is and its `perCycle`.
2. **Pick techniques** from the routing table and read those files for the maths only.
3. **Copy the structure of the nearest existing kernel** in `app/public/shaders/` (table below), and use the `common.wgsl` helpers.
4. **Declare it** (rules below). Copy a similar type's entry.
5. **Write the kernel** `app/public/shaders/layer-<id>.wgsl` (rules and skeleton below).
6. **Fast checks** (in `app/`): `npx vitest run shaders` checks the declaration against the kernel, then `npm test` and `npm run check`.
7. **Look at it:** in the app (`npm run tauri dev`) or with the `sundayloops` MCP tools (`add_layer`, `render_still` at several phases including 0 and just under 1, `show_motion`, `check`).
8. **Record and check references** (below). The type isn't done until its loop and continuity checks pass.
9. **Afterwards:** note what was built and what's still unchecked in `notes/FutureEffects.md` if it exists (don't commit `notes/`). Unchecked usually means a look by eye, Windows, Apple Silicon and the presentation software. Note that the website guide (`sundayloops.app/guides`, in the `sundayloops-site` repository) needs a line for the new type or setting.

## Declaring it

In `app/src/core/data/declarations.json` (`layerTypes`):

- `id`: stored in project files, **never change it**. Then `name`, `caption`, `summary` (what it looks like, for the AI assistant), `role` (`background`, `overlay` or `either`), `category` (the Add menu section), `shader` (the entry point), `defaultOpacity` and `defaultBlend`.
- `params`, each with `id`, `label`, `group`, `type` (kind and range: `number` with `min`/`max`/`format`, `choice` with `choices`, `colors` with `min`/`max` up to 4, toggles, images) and `default`. Optional fields:
  - `palette`: which palette colours it picks, e.g. `{ "n": 2, "pick": "lightest" }`.
  - `visibleWhen`: shown only for some values of another setting.
  - `advanced`: hidden under the advanced settings.
  - `randomise: false`: left alone by Randomise.
  - `start`: the value new layers get when it isn't the default. Files without the setting keep the default.
- `motion`: `style` (`continuous`, `wander` or `lifetimes`) and its `speed` setting. Continuous also has `perCycle` and `noun`. Add `flicker: true` for brightness-only motion, whose turning points the loop check's step ratios can't judge. A choice's value can carry its own `motion` and `motionNote`, with the same speed setting (e.g. Sprites' Movement: Drift is lifetimes, Travel continuous).
- `motionNote`: how it loops, in a sentence.
- Particle types repeat the shared particle settings: copy them from `snow` or `embers`.
- Default ranges should look calm: dark, slow and readable behind white lyrics.

**Settings are stored by name** and missing ones take their defaults, so adding a setting needs no format upgrade. Renaming or removing one does (`CLAUDE.md`: format changes). Randomise, the inspector and the assistant's tools all work from the declaration, so they need no changes. Built-in presets (`presets.json`) must pass limits, comfort and loop checks.

**File versions for older apps:** an older app drops settings it doesn't know (so its next save loses them) and fails on layer types it doesn't know, but refuses a newer file version with a message to update. So a file is written as the lowest version that can read it (`fileVersion` in `src/core/file.ts`), and anything added after a release (layer type, setting, choice or grade setting) is marked `since` in the declarations: one more than the newest version that release reads (`currentVersion`, in `src/core/project.ts`). If that's above `currentVersion`, raise it and add `tests/versions/known-v<old>.json`, what the released app knows (as `known-v4.json` is for 2.0.0). A test checks every marker against those snapshots.

## Writing the kernel

- `app/public/shaders/layer-<id>.wgsl`, starting `//#include "layer.wgsl"`, entry point as declared.
- Its settings struct at `@group(0) @binding(3)` has a member per setting, **named after the setting**, in any order. The renderer fills it by name (`src/render/wgsl.ts`).
  - Numbers: `f32`, `u32` or `i32`.
  - Choices: `u32`, the index in the declared list. Toggles: `u32`.
  - Colours: `array<vec4f, 4>` plus `<id>Count: u32`, in Oklab.
- Motion members:
  - Continuous: `loopCycles: f32`, whole cycles, signed. Take `fract(cycles * phase)` before adding an offset, so phase 1 is exactly phase 0.
  - Wander: `wanderRadius: f32`.
  - Lifetimes: the speed setting, as an ordinary member.
- **Images** are `texture_2d<f32>` bindings **named after the setting**, with `imageSampler`. `mipBlend` is for `sample_clamp_to_zero`.
- **Particles:** build on `particles.wgsl`. Fill a `ParticleField` and supply `particle_coverage`. For own colours, overload the shade as `layer-sprites.wgsl` does.
- **Positions:** settings `x` (0 to 1 from the left) and `y` (0 to 1 up from the bottom), turned into frame coordinates with `setting_pos` (`common.wgsl`). Sizes are in frame heights.
- **Randomness:** integer hashes only (`CLAUDE.md`). Put `u.seed` into every hash.

```wgsl
//#include "layer.wgsl"

// <Name>: what it draws. How it loops: one cycle = …
struct <Name>Params {
    x: f32,                    // 0..1 from the left (setting_pos)
    y: f32,                    // 0..1 up from the bottom
    size: f32,                 // frame heights
    look: u32,                 // a choice: index in the declared list
    colors: array<vec4f, 4>,   // Oklab, at most 4
    colorsCount: u32,
    loopCycles: f32,           // continuous: whole cycles per loop, signed
    // wanderRadius: f32,      // wander motion instead
}
@group(0) @binding(3) var<uniform> m: <Name>Params;

@compute @workgroup_size(16, 16)
fn layer_<id>(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size) - setting_pos(m.x, m.y, u.size); // frame heights, y up
    let cyc = fract(m.loopCycles * u.phase);   // fract FIRST, then add offsets
    let aa = 0.75 / u.size.y;                   // about one pixel, for edges
    // … coverage w (0..1) and a colour in Oklab …
    var cols = m.colors;
    let c = oklab_to_srgb(palette_oklab(cols, max(m.colorsCount, 1u), t));
    composite(gid, c, w);  // mixes over the layers below with the blend mode and opacity
}
```

What the kernel gets (`layer.wgsl`): `u.size` (pixels), `u.phase`, `u.duration` (s), `u.seed` (per layer), `u.isBackground`, and `src`, the composite so far (a modifier reads it with `textureLoad(src, gid, 0)`).

Helpers in `common.wgsl`:
- Hashing: `hmix`, `hash2`, `hash3`, `hash4`, then `hunit` for 0..1.
- `sstep`: smoothstep that allows e0 > e1.
- `sin_turns`, `cos_turns`: angles in turns. Use these, not raw `sin` of big arguments.
- Noise: `noise4`, `fbm4`, `noise4_with`, plus `wander_circle`.
- Colour: `palette_oklab`, `oklab_to_srgb`, `srgb_to_oklab`.
- Also `blend` and `PI`.

## Nearest existing kernel

| Building… | Start from |
|---|---|
| Rings, ripples, anything radial that steps outwards | `layer-rings.wgsl` |
| Organic curves or bands moving on noise (wander) | `layer-aurora.wgsl`, `layer-blobs.wgsl`, `layer-mesh.wgsl` |
| Scrolling noise (fog, smoke, clouds) | `layer-fog.wgsl` (noise tiled in x) |
| Cells, stained glass, shards (Voronoi) | `layer-facets.wgsl` |
| Grids, lines, waves, perspective floor | `layer-lines.wgsl` |
| Shapes from SDFs | `layer-shapes.wgsl` |
| Dot patterns driven by a field | `layer-halftone.wgsl` |
| Light shafts, beams, rays | `layer-beams.wgsl`, `layer-rays.wgsl` |
| Brightness-only flicker | `layer-glow.wgsl` (`flicker: true`) |
| Warping or reading an image | `layer-morph.wgsl`, `layer-picture.wgsl` |
| Particles | `layer-embers.wgsl` (lifetimes), `layer-snow.wgsl` (continuous), `layer-sprites.wgsl` (own shade) |

## Technique routing

| Want | Read | Notes for here |
|---|---|---|
| Value/gradient noise, FBM, ridged | `procedural-noise` | Use `noise4`/`fbm4`. Their 3rd and 4th dimensions are the wander circle |
| Liquid, silky, smoky distortion | `domain-warping` | Warp with `noise4(…, circle)`. Every warp level uses the same closed circle |
| Cells, cracks, crystals, stained glass | `voronoi-cellular-noise` | Cell points from `hash3(cell.x, cell.y, seed)`. Move points on circles, whole turns per loop |
| Crisp shapes, outlines, glows | `sdf-2d`, `sdf-tricks` | Distances in frame heights. AA with `aa = 0.75 / u.size.y` |
| Tiles, hexagons, truchet, geometric | `procedural-2d-pattern` | Scroll by whole tiles per cycle |
| Kaleidoscope, spirals, tunnels, polar | `polar-uv-manipulation` | Spin by whole turns per loop. A log-polar zoom loops when one cycle = one repeat |
| Palettes | `color-palette` | Colours come from the user's palette (Oklab, `palette_oklab`), not hard-coded cosine palettes. Slide `t` by whole cycles |
| Edges without shimmer | `anti-aliasing` | Analytic AA only (TAA needs history). Thin lines at least 3 px (encoding) |
| God rays, haze, light through fog | `volumetric-rendering` | Few steps (≤ 16 per pixel). Density from `fbm4` with the circle |
| Satin, folds, lit surfaces | `normal-estimation`, `lighting-model` | Height field from noise, normal from differences. Keep highlights under the brightness limit |
| Grain, vignette, fringing, glitch | `post-processing`, `camera-effects` | Modifier ideas. Grain is stepped and loops exactly. No bloom (the grade has it) |

Not usable: ray-marched 3D scenes beyond something tiny (cost at 1080p60 on an integrated GPU), fluids, cellular automata, physics, TAA, motion blur through history. Anything that needs the previous frame is out.

## References and checks

- `tests/shaders.test.ts` checks the declaration against the kernel.
- The type's reference scenes come from the declaration: default, each choice and toggle, seed, fastest, reversed, still, at several loop lengths and frame rates (`src/checks/referenceScenes.ts`).
- Record them with `app/scripts/record-references.sh`. It records new scenes only. Existing scenes are frozen, so use `--replace` only for a deliberate change in what one draws, and say why in the commit.
- Look at the contact sheet in `app/results/`.
- Run `loops` and `checks` on `checks/references` (`SUNDAYLOOPS_RUN=loops` or `checks` with `SUNDAYLOOPS_ARGS=scenes=<…/checks/references>&corpus=references`; see `app/README.md`, Check mode).
- **Every layer type needs passing loop and continuity checks before it counts as done.** New types have no Metal reference, so Metal parity doesn't apply to them.
- Cost: `SUNDAYLOOPS_RUN=bench`. It should stay comfortable at 1080p on an integrated GPU. Keep FBM to 4 octaves or fewer, and share per-column work through workgroup memory as aurora does.

## Easy to get wrong

- **`fract(cycles * phase)` before any offset.** `fract(cycles * phase + offset)` is fine. `cycles * phase + offset` fed to something that isn't periodic is not.
- **Speeds:** the kernel only sees `loopCycles` or `wanderRadius`, never the raw speed for continuous or wander motion.
- **Comfort:** high-contrast stripes, rings or grids that move are a photosensitivity risk even without flashing. Keep contrast and speed low by default.
- **Brightness:** results that are too bright are refused, so test with the default palette and the lightest one.
- **Encoding:** thin saturated lines on black bleed (4:2:0), and moving hard edges cost bits. Prefer soft edges and broad shapes, and avoid fine detail that changes every frame.
