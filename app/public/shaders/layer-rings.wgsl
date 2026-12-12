//#include "layer.wgsl"

// Rings (FutureEffects.md §3): concentric glowing circles around a point,
// solid or dashed, coloured from the centre out to their reach and fading
// there (and in at the centre, where new rings appear).
//
// Movement, a whole number of cycles per loop (fract first, so phase 1 gives
// exactly phase 0's values):
//   outward, inward  the rings move one spacing per cycle; every ring looks
//                    alike, so the picture repeats each cycle;
//   turn             the rings stay put and each ring's dashes move on by one
//                    dash per cycle, alternate rings opposite ways.
struct RingsParams {
    x: f32,                    // centre: 0..1 across from the left
    y: f32,                    // 0..1 up from the bottom
    spacing: f32,              // between rings, frame heights
    reach: f32,                // rings fade out by this distance, frame heights
    pattern: u32,              // 0 solid, 1 dashed
    segments: u32,             // dashes round each ring
    dashLength: f32,           // of each dash's share of the ring, 0..1
    width: f32,                // line width, frame heights
    glow: f32,                 // 0..1
    glowSize: f32,             // frame heights
    colors: array<vec4f, 4>,   // Oklab, from the centre outwards
    colorsCount: u32,
    movement: u32,             // 0 outward, 1 inward, 2 turn
    loopCycles: f32,           // whole cycles per loop
}
@group(0) @binding(3) var<uniform> m: RingsParams;

// A ring's line and glow at distance d from it (frame heights).
fn rings_light(d: f32, half: f32, aa: f32, gs: f32) -> vec2f {
    let core = 1.0 - sstep(half - aa, half + aa, d);
    let x = d / gs;
    let halo = saturate(m.glow) * (0.6 * exp(-x * x) + 0.25 / (1.0 + 4.0 * x * x));
    return vec2f(core, halo);
}

@compute @workgroup_size(16, 16)
fn layer_rings(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size) - setting_pos(m.x, m.y, u.size);
    let r = length(p);
    let s = max(m.spacing, 1e-3);
    let cyc = fract(m.loopCycles * u.phase);
    let aa = 0.75 / u.size.y;
    let half = max(0.5 * m.width, aa);
    let gs = max(m.glowSize, 1e-4);

    // Rings sit where v is a whole number.
    var v = r / s;
    if (m.movement == 0u) { v -= cyc; }
    if (m.movement == 1u) { v += cyc; }
    let nearest = floor(v + 0.5);
    let d1 = abs(v - nearest) * s;                   // the nearest ring
    let d2 = s - d1;                                 // the next one the other side

    var along1 = 0.0;                                // distance outside the dash, along the ring (frame heights)
    var along2 = 0.0;
    if (m.pattern == 1u) {
        let n = f32(max(m.segments, 2u));
        let a = atan2(p.y, p.x) / (2.0 * PI);
        let dl = clamp(m.dashLength, 0.05, 0.95);
        // Turning: alternate rings each way, one dash per cycle (rings don't move then, so their numbers hold).
        var spin1 = 0.0;
        var spin2 = 0.0;
        if (m.movement == 2u) {
            let other = select(nearest + 1.0, nearest - 1.0, v < nearest);
            spin1 = select(cyc, -cyc, (i32(nearest) & 1) == 1) + 0.5 * f32(i32(nearest) & 1);
            spin2 = select(cyc, -cyc, (i32(other) & 1) == 1) + 0.5 * f32(i32(other) & 1);
        }
        // Where in its dash's share this point is, 0..1; outside the dash beyond dl.
        let w1 = fract(a * n + spin1);
        let w2 = fract(a * n + spin2);
        let out1 = select(0.0, min(w1 - dl, 1.0 - w1), w1 > dl) - select(0.0, min(w1, dl - w1), w1 <= dl);
        let out2 = select(0.0, min(w2 - dl, 1.0 - w2), w2 > dl) - select(0.0, min(w2, dl - w2), w2 <= dl);
        // In frame heights round the ring.
        along1 = out1 / n * 2.0 * PI * r;
        along2 = out2 / n * 2.0 * PI * r;
    }

    let l1 = rings_light(d1, half, aa, gs);
    let l2 = rings_light(d2, half, aa, gs);
    // A dash's ends: crisp for the line, soft for the glow.
    let e1 = vec2f(1.0 - sstep(-aa, aa, along1), exp(-pow(max(along1, 0.0) / gs, 2.0)));
    let e2 = vec2f(1.0 - sstep(-aa, aa, along2), exp(-pow(max(along2, 0.0) / gs, 2.0)));
    let core = max(l1.x * e1.x, l2.x * e2.x);
    let halo = saturate(l1.y * e1.y + l2.y * e2.y);

    // Fade in at the centre, where rings appear, and out at the reach.
    let reach = max(m.reach, s);
    let env = sstep(0.0, 0.6 * s, r) * (1.0 - sstep(0.55 * reach, reach, r));
    let w = saturate(core + halo * (1.0 - core)) * env;

    var cols = m.colors;
    let colour = palette_oklab(cols, max(m.colorsCount, 1u), r / reach);
    let c = oklab_to_srgb(mix(colour, vec3f(1.0, 0.0, 0.0), 0.3 * core));
    composite(gid, c, w);
}
