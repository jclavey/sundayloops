//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Flare.swift
struct FlareParams {
    look: u32,                 // 0 lens flare, 1 light leak
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    x: f32,                    // source, 0..1 across from the left (a little outside is off the frame)
    y: f32,                    // source, 0..1 up from the bottom
    ghosts: u32,               // 0...10
    streak: f32,               // 0..1
    count: u32,                // light leak glows, 1...4
    size: f32,                 // light leak glow radius, frame heights
    intensity: f32,
    drift: f32,                // frame heights
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: FlareParams;

const FLARE_MAX_GHOSTS: u32 = 10u;
const LEAK_MAX: u32 = 4u;

// The elements so far: Oklab colour weighted by light, total light, and the
// product of (1 - coverage).
struct FlareSum { lab: vec3f, total: f32, clear: f32 }

fn flare_add(acc: ptr<function, FlareSum>, colour: vec3f, w0: f32) {
    let w = saturate(w0);
    (*acc).lab += w * colour;
    (*acc).total += w;
    (*acc).clear *= 1.0 - w;
}

@compute @workgroup_size(16, 16)
fn layer_flare(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let s = hmix(u.seed);
    let count = max(m.colorsCount, 1u);
    var cols = m.colors;
    let circle = wander_circle(m.wanderRadius, u.phase);
    let intensity = max(m.intensity, 0.0);
    var acc = FlareSum(vec3f(0.0), 0.0, 1.0);

    if (m.look == 0u) {
        // The source wanders around its place and breathes.
        let wander = vec2f(noise4(vec4f(1.3, 0.0, circle), u.seed + 5u),
                           noise4(vec4f(4.1, 0.0, circle), u.seed + 9u));
        let source = setting_pos(m.x, m.y, u.size) + 2.0 * m.drift * wander;
        let breathe = 1.0 + 0.3 * noise4(vec4f(7.7, 0.0, circle), u.seed + 13u);
        let light = intensity * breathe;

        let d = p - source;
        let r2 = dot(d, d);
        let glow = exp(-r2 / 0.0015) + 0.35 * exp(-r2 / 0.03);
        let ringX = (sqrt(r2) - 0.22) / 0.015;
        let ring = 0.1 * exp(-(ringX * ringX));
        let streak = saturate(m.streak) * 0.7 * exp(-abs(d.y) / 0.004 - abs(d.x) / 0.5);
        flare_add(&acc, cols[0].xyz, light * (glow + ring + streak));

        // Ghosts on the line from the source through the middle of the frame:
        // t = 1 is the middle, t = 2 the source's mirror image.
        let n = min(m.ghosts, FLARE_MAX_GHOSTS);
        for (var k = 0u; k < n; k++) {
            let h = hash2(s, k + 1u);
            let t = mix(0.35, 2.3, hunit(hash2(h, 1u)));
            let g = source * (1.0 - t);
            let r = mix(0.015, 0.11, hunit(hash2(h, 2u)));
            let dist = length(p - g) / r;
            // A soft disc, a little brighter at its rim.
            let disc = (1.0 - sstep(0.75, 1.0, dist)) * (0.7 + 0.3 * sstep(0.5, 0.95, dist));
            let bright = mix(0.12, 0.35, hunit(hash2(h, 3u)));
            let ci = select(0u, 1u + k % (count - 1u), count > 1u);
            flare_add(&acc, cols[ci].xyz, light * bright * disc);
        }
    } else {
        // Large glows coming in from the sides of the frame, alternating
        // left and right (the seed picks which side is first), each within
        // 40° of the horizontal and a little way outside the edge.
        let aspect = u.size.x / u.size.y;
        let n = clamp(m.count, 1u, LEAK_MAX);
        let firstSide = hash2(s, 1u) & 1u;
        for (var k = 0u; k < n; k++) {
            let h = hash2(s, k + 10u);
            let theta = 0.5 * f32((k + firstSide) & 1u) + (hunit(hash2(h, 1u)) - 0.5) * (80.0 / 360.0);   // turns
            let edge = vec2f(cos_turns(theta) * (0.5 * aspect + 0.15), sin_turns(theta) * 0.65);
            let kk = f32(k) * 5.17;
            let wander = vec2f(noise4(vec4f(kk, 2.0, circle), u.seed + 21u),
                               noise4(vec4f(kk, 6.0, circle), u.seed + 33u));
            let c = edge + 2.0 * m.drift * wander;
            let breathe = 1.0 + 0.35 * noise4(vec4f(kk, 9.0, circle), u.seed + 47u);
            let r = max(m.size, 0.05) * (0.8 + 0.4 * hunit(hash2(h, 2u)));
            let t = length(p - c) / r;
            let w = intensity * breathe * exp(-2.5 * t * t);
            // Each glow takes a colour of the palette in turn, shading to the
            // first (the hottest) in its middle.
            let colour = mix(cols[k % count].xyz, cols[0].xyz, exp(-4.0 * t * t));
            flare_add(&acc, colour, w);
        }
    }
    var c = vec3f(0.0);
    if (acc.total > 1e-6) { c = oklab_to_srgb(acc.lab / acc.total); }
    composite(gid, c, 1.0 - acc.clear);
}
