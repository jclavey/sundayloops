//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Mesh.swift
struct MeshParams {
    colors: array<vec4f, 5>,   // Oklab
    colorsCount: u32,
    points: u32,               // 3...12
    softness: f32,
    drift: f32,                // frame heights
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: MeshParams;

const MESH_MAX_POINTS: u32 = 12u;

// Each point sits at a seeded spot in a rectangle a little larger than the
// frame and wanders around it on a closed noise path. Pixel colour is the
// Gaussian-weighted mix of the points' colours, in Oklab. The points are
// worked out once per workgroup (one thread each), then shared.
var<workgroup> pts: array<vec2f, 12>;

@compute @workgroup_size(16, 16)
fn layer_mesh(@builtin(global_invocation_id) id: vec3u, @builtin(local_invocation_index) tid: u32) {
    let n = clamp(m.points, 3u, MESH_MAX_POINTS);
    let aspect = u.size.x / u.size.y;
    let halfExtent = vec2f(aspect * 0.5 + 0.1, 0.6);

    if (tid < n) {
        // R2 low-discrepancy sequence from a seeded start.
        let s = hmix(u.seed);
        let start = vec2f(hunit(hash2(s, 1u)), hunit(hash2(s, 2u)));
        let r2 = fract(start + f32(tid + 1u) * vec2f(0.7548776662, 0.5698402910));
        let base = (r2 * 2.0 - 1.0) * halfExtent;
        let circle = wander_circle(m.wanderRadius, u.phase);
        let k = f32(tid) * 7.31;
        let dx = noise4(vec4f(k, 0.0, circle), u.seed + 11u);
        let dy = noise4(vec4f(k, 3.7, circle), u.seed + 23u);
        pts[tid] = base + m.drift * 2.0 * vec2f(dx, dy);
    }
    workgroupBarrier();
    let gid = id.xy;
    if (outside(gid)) { return; }

    let p = frame_pos(gid, u.size);
    // Spacing between points if they were evenly spread.
    let spacing = sqrt(4.0 * halfExtent.x * halfExtent.y / f32(n));
    let inv = 1.0 / (2.0 * pow(m.softness * spacing, 2.0));

    var d2: array<f32, 12>;
    var nearest = 1e9;
    for (var i = 0u; i < n; i++) {
        let d = p - pts[i];
        d2[i] = dot(d, d);
        nearest = min(nearest, d2[i]);
    }
    var cols = m.colors;
    let count = max(m.colorsCount, 1u);
    let s = hmix(u.seed ^ 0x9e3779b9u);
    let offset = s % count;
    var lab = vec3f(0.0);
    var wsum = 0.0;
    for (var i = 0u; i < n; i++) {
        // Relative to the nearest point, so weights never all underflow.
        let w = exp(-(d2[i] - nearest) * inv);
        // The first points take each colour once; the rest are hashed.
        let ci = select(hash2(s, i) % count, (i + offset) % count, i < count);
        lab += w * cols[ci].xyz;
        wsum += w;
    }
    composite(gid, oklab_to_srgb(lab / wsum), 1.0);
}
