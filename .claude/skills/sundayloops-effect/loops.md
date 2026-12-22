# Loop patterns in WGSL

The model (pure function of phase, phase 1 = phase 0, the three styles, the solver, `layerMotion()`) is in `CLAUDE.md`, "How looping works". This file is how each style is written in a kernel. The solver turns each speed into whole cycles or a wander radius, so the kernel never sees the raw speed (except lifetimes).

## Continuous: a whole number of cycles per loop

Declaration: `"motion": { "style": "continuous", "speed": "speed", "perCycle": 60, "noun": "cycle" }`. With a speed in "/min", `perCycle: 60` makes one cycle per unit, so the period in seconds is `perCycle / |speed|`. Kernel member: `loopCycles: f32` (signed, whole).

```wgsl
let cyc = fract(m.loopCycles * u.phase);     // 0..1 once per cycle; phase 1 → exactly 0
```

What a cycle can be (each is periodic in `cyc`):
- **Scroll by one repeat:** `x - period * cyc` where the picture repeats every `period`. Rings: `v = r / spacing - cyc`. Tiles: one tile.
- **Turn:** an angle of `cyc` turns: `sin_turns(cyc + a)`, `cos_turns(cyc + a)`. For n-fold symmetry, a cycle can be 1/n of a turn.
- **Pulse or breathe:** `0.5 - 0.5 * cos_turns(cyc)`.
- **Palette slide:** `palette_oklab(cols, n, fract(t + cyc))` only if the palette wraps. Otherwise use a ping-pong `abs(2 * fract(...) - 1)`.
- **Several rates in one layer:** use whole multiples, `fract(k * m.loopCycles * u.phase)` with integer `k`. Glow uses `f1, f2, f3` built from `round(abs(m.loopCycles))`.

Always reduce with `fract` before anything that isn't periodic. `cyc + offset` is fine inside `fract`, `sin_turns` or `cos_turns`.

### Noise that scrolls (fog)

Plain noise doesn't repeat, so scrolling it can't loop. Fog makes the noise lattice tile in x with `noise4_with` (`layer-fog.wgsl`), scrolls one tile per cycle, and also goes once round a small circle in z and w so the shape changes as it drifts:

```wgsl
fn noise4_tiled_x(p: vec4f, seed: u32, period: i32) -> f32 {
    let cx = i32(floor(p.x));
    let x0 = ((cx % period) + period) % period;
    return noise4_with(p, seed, x0, (x0 + 1) % period);
}
let turn = fract(m.loopCycles * u.phase);
let circle = wander_circle(0.4, turn);
var q = vec4f((p.x - CYCLE * turn) * f32(cells) / CYCLE, p.y * sy, circle);
// each octave: q = q * 2.0 + vec4f(f32(3 * period), …); period *= 2  (so it still tiles)
```

## Wander: noise round a circle (fits any loop length)

Declaration: `"motion": { "style": "wander", "speed": "speed" }`. Kernel member: `wanderRadius: f32` (noise units, from the speed and the loop length).

```wgsl
let circle = wander_circle(m.wanderRadius, u.phase);   // once round per loop
let n = noise4(vec4f(p * scale, circle), u.seed + 11u);
let f = fbm4(vec4f(p * scale, circle), u.seed + 23u);  // every octave scales the circle too, so it stays closed
```

Use different seed offsets for independent fields. For domain warping, every warp level samples with the same `circle`. Offsets in x and y are fine, offsets in z and w are not unless they're constant.

## Lifetimes: particles

Declaration: `"motion": { "style": "lifetimes", "speed": "speed" }`. Build on `particles.wgsl`: fill a `ParticleField` (`life`, `fade`, `drift`, `sway`, `twinkle`, `reach`, `loopCycles = 0` for lifetimes) and define `particle_coverage(q: Particle) -> f32`. Particles live a whole number of lifetimes per loop. Copy `layer-embers.wgsl` and the shared particle settings from `snow` or `embers` in the declarations.

## Flicker: brightness only

Add `"flicker": true` to a continuous motion when only brightness changes (the loop check's step ratios can't judge its turning points). See `layer-glow.wgsl`: sums of `sin_turns(fract(k * phase) + hunit(hash2(h, i)))` with whole `k`.

## Stepped changes (grain, glitches)

Something that changes every frame is very expensive in H.264. Step it at about 12 fps: pick the pattern by `u32(floor(u.phase * steps))` with `steps` a whole number, hashed with the seed. It loops because the step index wraps at phase 1.

## Checking the join

- Render phase 0 and a phase just under 1 (e.g. 0.999) and compare.
- Look for anything not reduced by `fract`, anything that uses `u.duration` as if it were time, and accumulated state (impossible in a kernel, but beware "time" made from `phase * duration` fed to non-periodic functions).
- Then the real checks: `loops` and `checks` on the reference corpus.
