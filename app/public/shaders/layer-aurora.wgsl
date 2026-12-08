//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Aurora.swift
struct AuroraParams {
    look: u32,                 // 0 silk, 1 aurora
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    bands: u32,                // 1...6
    y: f32,                    // where the bands sit, 0..1 up from the bottom
    height: f32,               // wave height, frame heights
    waves: f32,                // crests per frame height, roughly
    thickness: f32,            // frame heights
    softness: f32,
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: AuroraParams;

const AURORA_MAX_BANDS: u32 = 6u;
const AURORA_COLUMNS: u32 = 16u;   // the workgroup's width

// Each band is a curve y(x) that ripples on a closed noise path, with a
// thickness and a sheen (silk) or rays (aurora) that vary along it.
// Returns centre, thickness, sheen or rays.
fn aurora_curve(i: u32, n: u32, xPx: u32, circle: vec2f) -> vec3f {
    let x = (f32(xPx) + 0.5 - u.size.x * 0.5) / u.size.y;
    let nx = x * m.waves;
    let band = f32(i) * 5.3;
    let spacing = max(m.thickness * 2.0, 0.04);
    let centre = (m.y - 0.5) + (f32(i) - 0.5 * f32(n - 1u)) * spacing
               + m.height * 2.0 * noise4(vec4f(nx, band, circle), u.seed + 11u);
    let thick = m.thickness * (1.0 + 0.5 * noise4(vec4f(nx * 1.7, band + 2.1, circle), u.seed + 23u));
    var detail: f32;
    if (m.look == 1u) {
        // Fine vertical rays along the curtain.
        let r = noise4(vec4f(nx * 12.0 + 40.0, band + 4.4, circle), u.seed + 37u);
        detail = pow(saturate(0.55 + 1.6 * r), 1.5);
    } else {
        // Broad sheen, as if the ribbon turns to catch the light.
        detail = saturate(0.65 + 1.2 * noise4(vec4f(nx * 2.3 + 20.0, band + 4.4, circle), u.seed + 37u));
    }
    return vec3f(centre, max(thick, 1e-3), detail);
}

// The curves depend only on x, so they're worked out once per column of the
// workgroup and shared.
var<workgroup> curve: array<vec3f, 96>;   // AURORA_MAX_BANDS × AURORA_COLUMNS

@compute @workgroup_size(16, 16)
fn layer_aurora(@builtin(global_invocation_id) id: vec3u, @builtin(local_invocation_id) lid: vec3u) {
    let n = clamp(m.bands, 1u, AURORA_MAX_BANDS);
    let circle = wander_circle(m.wanderRadius, u.phase);
    let tid = lid.y * 16u + lid.x;
    for (var k = tid; k < n * AURORA_COLUMNS; k += 256u) {
        let i = k / AURORA_COLUMNS;
        let col = k % AURORA_COLUMNS;
        curve[i * AURORA_COLUMNS + col] = aurora_curve(i, n, id.x - lid.x + col, circle);
    }
    workgroupBarrier();
    let gid = id.xy;
    if (outside(gid)) { return; }

    let y = frame_pos(gid, u.size).y;
    let soft = clamp(m.softness, 0.05, 1.0);
    var lab = vec3f(0.0);
    var wsum = 0.0;
    var clear = 1.0;
    for (var i = 0u; i < n; i++) {
        let c = curve[i * AURORA_COLUMNS + lid.x];
        let dy = y - c.x;
        let th = c.y;
        var w: f32;
        var t: f32;
        if (m.look == 1u) {
            // The curve is the curtain's lower edge: brightest there, fading
            // slowly upwards and quickly downwards.
            let below = sstep(1.0, 1.0 - soft, -dy / (0.4 * th));
            let above = exp(-max(dy, 0.0) / (1.5 * th));
            w = select(above, below, dy < 0.0) * c.z;
            t = saturate(dy / (4.0 * th));
        } else {
            w = sstep(1.0, 1.0 - soft, abs(dy) / th) * c.z;
            t = (f32(i) + 0.5 + 0.3 * clamp(dy / th, -1.0, 1.0)) / f32(n);
        }
        lab += w * palette_oklab(m.colors, m.colorsCount, t);
        wsum += w;
        clear *= 1.0 - saturate(w);
    }
    var col = vec3f(0.0);
    if (wsum > 1e-6) { col = oklab_to_srgb(lab / wsum); }
    composite(gid, col, 1.0 - clear);
}
