//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Blobs.swift
struct BlobsParams {
    colors: array<vec4f, 5>,   // Oklab
    colorsCount: u32,
    count: u32,                // 1...12
    size: f32,                 // radius, frame heights
    softness: f32,
    drift: f32,                // frame heights
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: BlobsParams;

const BLOBS_MAX: u32 = 12u;

// Each blob sits at a seeded spot and wanders around it on a closed noise
// path, swelling and shrinking a little on another. Worked out once per
// workgroup (one thread each), as in the mesh gradient.
var<workgroup> blobs: array<vec3f, 12>;   // centre, radius

@compute @workgroup_size(16, 16)
fn layer_blobs(@builtin(global_invocation_id) id: vec3u, @builtin(local_invocation_index) tid: u32) {
    let n = clamp(m.count, 1u, BLOBS_MAX);
    let aspect = u.size.x / u.size.y;
    let halfExtent = vec2f(aspect * 0.5, 0.5);

    if (tid < n) {
        let s = hmix(u.seed);
        let start = vec2f(hunit(hash2(s, 1u)), hunit(hash2(s, 2u)));
        let r2 = fract(start + f32(tid + 1u) * vec2f(0.7548776662, 0.5698402910));
        let base = (r2 * 2.0 - 1.0) * halfExtent * 0.9;
        let circle = wander_circle(m.wanderRadius, u.phase);
        let k = f32(tid) * 7.31;
        let dx = noise4(vec4f(k, 0.0, circle), u.seed + 11u);
        let dy = noise4(vec4f(k, 3.7, circle), u.seed + 23u);
        let ds = noise4(vec4f(k, 8.2, circle), u.seed + 37u);
        // Sizes vary by seed (0.7 to 1.3×) and breathe by about ±25%.
        let r = m.size * (0.7 + 0.6 * hunit(hash2(s, tid + 100u))) * (1.0 + 0.5 * ds);
        blobs[tid] = vec3f(base + m.drift * 2.0 * vec2f(dx, dy), max(r, 1e-3));
    }
    workgroupBarrier();
    let gid = id.xy;
    if (outside(gid)) { return; }

    let p = frame_pos(gid, u.size);
    let soft = clamp(m.softness, 0.05, 1.0);
    var cols = m.colors;
    let count = max(m.colorsCount, 1u);
    let s = hmix(u.seed ^ 0x9e3779b9u);
    let offset = s % count;
    var lab = vec3f(0.0);
    var wsum = 0.0;
    var clear = 1.0;
    for (var i = 0u; i < n; i++) {
        let t = length(p - blobs[i].xy) / blobs[i].z;
        let a = sstep(1.0, 1.0 - soft, t);
        let ci = select(hash2(s, i) % count, (i + offset) % count, i < count);
        lab += a * cols[ci].xyz;
        wsum += a;
        clear *= 1.0 - a;
    }
    var c = vec3f(0.0);
    if (wsum > 1e-6) { c = oklab_to_srgb(lab / wsum); }
    composite(gid, c, 1.0 - clear);
}
