//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Fog.swift
struct FogParams {
    colors: array<vec4f, 1>,   // Oklab
    density: f32,
    scale: f32,                // features per frame height
    height: f32,               // reach up the frame, 0 bottom to 1 top
    loopCycles: f32,           // whole cycles per loop, signed
}
@group(0) @binding(3) var<uniform> m: FogParams;

// One cycle in the declaration's speed units: 4 frame heights.
const FOG_CYCLE: f32 = 4.0;

/// 4D gradient noise whose lattice repeats every `period` cells in x.
fn noise4_tiled_x(p: vec4f, seed: u32, period: i32) -> f32 {
    let cx = i32(floor(p.x));
    let x0 = ((cx % period) + period) % period;
    return noise4_with(p, seed, x0, (x0 + 1) % period);
}

// Fractal noise stretched sideways, tiling every 4 frame heights across.
// Each cycle it scrolls one tile across and goes once round a small circle
// in z and w, so it changes shape as it drifts and both close at the loop
// point. Every octave doubles the cells per tile, so it tiles too.
@compute @workgroup_size(16, 16)
fn layer_fog(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);

    let cells = max(i32(round(FOG_CYCLE * m.scale * 0.5)), 1);
    let sx = f32(cells) / FOG_CYCLE;
    let sy = max(m.scale, 0.1);

    // Only the fraction of a cycle matters (phase 1 is exactly phase 0).
    let turn = fract(m.loopCycles * u.phase);
    let circle = wander_circle(0.4, turn);
    let x = (p.x - FOG_CYCLE * turn) * sx + f32(cells) * hunit(hmix(u.seed));
    var q = vec4f(x, p.y * sy, circle);

    var sum = 0.0;
    var amp = 0.5;
    var norm = 0.0;
    var period = cells;
    for (var o = 0u; o < 4u; o++) {
        sum += amp * noise4_tiled_x(q, u.seed + o * 1013u, period);
        norm += amp;
        q = q * 2.0 + vec4f(f32(3 * period), -9.1, 0.0, 0.0);
        period *= 2;
        amp *= 0.5;
    }
    let f = sum / norm;   // roughly -0.5..0.5

    // Thickest at the bottom, thinning out towards `height`.
    let fromBottom = p.y + 0.5;
    let h = max(m.height, 0.05);
    let layer = 1.0 - sstep(0.2 * h, h, fromBottom);
    let thick = saturate(0.45 + 1.6 * f + 0.3 * (layer - 0.5));
    let alpha = saturate(m.density) * layer * sstep(0.0, 1.0, thick);
    composite(gid, oklab_to_srgb(m.colors[0].xyz), alpha);
}
