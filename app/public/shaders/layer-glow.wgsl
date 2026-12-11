//#include "layer.wgsl"

// Glow (milestone 5): soft points of light, a bright core in a wider halo.
// One light, or a row of them between two points, or a curve that sags
// between them. Each light flickers on its own: a few waves, each a whole
// number of cycles per loop (so the flicker meets itself at the loop point),
// at frequencies and phases hashed from the seed and the light's index, so
// lights don't flicker together and the flicker doesn't look regular.
struct GlowParams {
    arrangement: u32,          // 0 single, 1 row, 2 curve
    x: f32,                    // the light, or the first: 0..1 across from the left
    y: f32,                    // 0..1 up from the bottom
    x2: f32,                   // the last light (row and curve)
    y2: f32,
    count: u32,                // lights in a row or curve, 2...12
    sag: f32,                  // the curve's dip at its middle, frame heights (negative arches up)
    colors: array<vec4f, 4>,   // Oklab; the lights take them in turn
    colorsCount: u32,
    size: f32,                 // core radius, frame heights
    halo: f32,                 // halo radius, in core radii
    intensity: f32,
    flicker: f32,              // depth: the light dims by up to this much
    loopCycles: f32,           // whole flicker cycles per loop
}
@group(0) @binding(3) var<uniform> m: GlowParams;

const GLOW_MAX: u32 = 12u;

// Where light i of n is.
fn glow_light_pos(i: u32, n: u32) -> vec2f {
    let a = setting_pos(m.x, m.y, u.size);
    if (n <= 1u) { return a; }
    let b = setting_pos(m.x2, m.y2, u.size);
    let t = f32(i) / f32(n - 1u);
    var p = mix(a, b, t);
    if (m.arrangement == 2u) { p.y -= 4.0 * m.sag * t * (1.0 - t); }
    return p;
}

// Light i's brightness at this phase, from 1 - depth to 1. Three waves at
// whole numbers of cycles per loop: the flicker speed's own, one a little over
// half of it and one a little under one and a half times, each a hashed cycle
// or so off, so they never line up into a regular beat. None is much faster
// than the flicker speed, so even the fastest stays several frames a cycle.
fn glow_flicker(i: u32, s: u32) -> f32 {
    let n = round(abs(m.loopCycles));
    if (n < 0.5 || m.flicker <= 0.0) { return 1.0; }
    let h = hash2(s, i + 101u);
    let f1 = n;
    let f2 = max(1.0, floor(0.55 * n) + f32(hash2(h, 1u) & 1u));
    let f3 = ceil(1.45 * n) + f32(hash2(h, 2u) & 1u);
    // fract first, so phase 1 gives exactly phase 0's values (adding the
    // offset to a whole number of cycles would round its low bits away).
    let w = 0.55 * sin_turns(fract(f1 * u.phase) + hunit(hash2(h, 3u)))
          + 0.3 * sin_turns(fract(f2 * u.phase) + hunit(hash2(h, 4u)))
          + 0.15 * sin_turns(fract(f3 * u.phase) + hunit(hash2(h, 5u)));
    // w is within -1..1; 1 is full brightness.
    return 1.0 - saturate(m.flicker) * 0.5 * (1.0 - w);
}

@compute @workgroup_size(16, 16)
fn layer_glow(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let s = hmix(u.seed);
    let count = max(m.colorsCount, 1u);
    var cols = m.colors;
    let n = select(1u, clamp(m.count, 2u, GLOW_MAX), m.arrangement != 0u);
    let core = max(m.size, 1e-4);
    let haloR = core * max(m.halo, 1.0);
    let intensity = max(m.intensity, 0.0);

    // Oklab colour weighted by light, total light, and the product of (1 - coverage).
    var lab = vec3f(0.0);
    var total = 0.0;
    var clear = 1.0;
    for (var i = 0u; i < n; i++) {
        let d = length(p - glow_light_pos(i, n));
        let f = glow_flicker(i, s);
        // The halo breathes a little with the flicker; the core keeps its size.
        let tc = d / core;
        let th = d / (haloR * (0.9 + 0.1 * f));
        let coreLight = exp(-tc * tc);
        let haloLight = 0.45 * exp(-th * th) + 0.12 / (1.0 + 4.0 * th * th);
        let w = saturate(intensity * f * (coreLight + haloLight));
        // The core is whiter than the halo.
        let colour = mix(cols[i % count].xyz, vec3f(1.0, 0.0, 0.0), 0.6 * coreLight);
        lab += w * colour;
        total += w;
        clear *= 1.0 - w;
    }
    var c = vec3f(0.0);
    if (total > 1e-6) { c = oklab_to_srgb(lab / total); }
    composite(gid, c, 1.0 - clear);
}
