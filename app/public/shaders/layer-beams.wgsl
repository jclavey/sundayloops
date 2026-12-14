//#include "layer.wgsl"

// Stage beams (FutureEffects.md §3): hard-edged beams of light from moving
// heads below or above the frame, sweeping through haze. Unlike Rays (soft
// shafts fanning from one point), each beam has its own source and crisp
// sides, and the haze it passes through shows in it.
//
// Each beam swings to and fro once per cycle (a sine of the cycle, so a whole
// number of cycles per loop, fract first so phase 1 is exactly phase 0); the
// haze drifts once round a circle in noise per cycle, so it loops with them.
struct BeamsParams {
    source: u32,               // 0 from below, 1 from above
    count: u32,                // beams, 1...12
    spread: f32,               // 0..1 of the frame's width the sources span
    beamWidth: f32,            // degrees across each beam
    reach: f32,                // frame heights: the light fades over this
    sweep: f32,                // degrees each way
    pattern: u32,              // 0 together, 1 mirrored, 2 chase, 3 crossing
    haze: f32,                 // 0..1: how much the haze breaks up the light
    softness: f32,             // 0..1: hard to soft edges
    intensity: f32,            // 0..1
    colors: array<vec4f, 4>,   // Oklab, the beams take them in turn
    colorsCount: u32,
    loopCycles: f32,           // whole sweeps per loop
}
@group(0) @binding(3) var<uniform> m: BeamsParams;

const BEAMS_MAX: u32 = 12u;

@compute @workgroup_size(16, 16)
fn layer_beams(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let cyc = fract(m.loopCycles * u.phase);
    let aspect = u.size.x / u.size.y;
    let n = clamp(m.count, 1u, BEAMS_MAX);
    let up = select(1.0, -1.0, m.source == 1u);     // the way the beams point
    let sy = -up * 0.53;                             // just outside the frame
    let half = 0.5 * clamp(m.beamWidth, 0.5, 40.0) * PI / 180.0;
    let px = 1.0 / u.size.y;
    let reach = max(m.reach, 0.1);

    // Haze: slow noise, the same for every beam, round a circle once per cycle.
    let circle = wander_circle(0.35, cyc);
    let hz = 0.5 + 0.7 * noise4(vec4f(p * vec2f(2.2, 1.4), circle), u.seed)
               + 0.35 * noise4(vec4f(p * 5.1 + 3.7, circle * 2.0), u.seed + 9u);
    let hazeMul = mix(1.0, clamp(hz, 0.15, 1.6), saturate(m.haze));

    var cols = m.colors;
    let nc = max(m.colorsCount, 1u);
    var light = 0.0;
    var colour = vec3f(0.0);
    for (var i = 0u; i < n; i++) {
        // -1..1 across the row of sources.
        var xn = 0.0;
        if (n > 1u) { xn = 2.0 * f32(i) / f32(n - 1u) - 1.0; }
        let s = vec2f(0.5 * xn * saturate(m.spread) * aspect, sy);
        // Leaning in a little towards the middle, then sweeping.
        var offset = 0.0;
        var dirSign = 1.0;
        switch m.pattern {
            case 1u: { dirSign = select(-1.0, 1.0, xn >= 0.0); }
            case 2u: { offset = f32(i) / f32(n); }
            case 3u: { dirSign = select(1.0, -1.0, (i & 1u) == 1u); }
            default: {}
        }
        let a = (-12.0 * xn + dirSign * m.sweep * sin_turns(cyc + offset)) * PI / 180.0;
        let dir = vec2f(sin(a), up * cos(a));
        let v = p - s;
        let along = dot(v, dir);
        if (along <= 0.0) { continue; }
        let across = abs(v.x * dir.y - v.y * dir.x);
        let ang = atan2(across, along);
        // A pixel and a half of edge, widened by the softness.
        // (At most half the beam's width, or beside the lamp it would light a line across the frame.)
        let edge = min(1.5 * px / along, 0.5 * half) + saturate(m.softness) * 0.8 * half;
        let inside = sstep(half + edge, max(half - edge, 0.0), ang);
        let r = ang / half;
        let profile = 0.7 + 0.3 * saturate(1.0 - r * r);
        // Brightest at the lamp, fading along the beam.
        let fall = exp(-along / reach);
        let lamp = exp(-dot(v, v) / 0.0025);
        let b = inside * profile * fall * hazeMul + 0.8 * lamp;
        light += b;
        colour += cols[i % nc].xyz * b;
    }
    if (light <= 1e-5) { composite(gid, vec3f(0.0), 0.0); return; }
    let c = oklab_to_srgb(colour / light);
    composite(gid, c, saturate(light * m.intensity));
}
