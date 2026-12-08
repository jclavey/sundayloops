//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Morph.swift
struct MorphParams {
    source: u32,               // 0 colours, 1 image
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    scale: f32,
    warp: f32,
    contrast: f32,
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: MorphParams;
@group(0) @binding(4) var imageSampler: sampler;
@group(0) @binding(5) var image: texture_2d<f32>;

// Image source: how far one unit of warp moves the image, in frame heights.
const kImageShiftPerWarp: f32 = 0.06;

@compute @workgroup_size(16, 16)
fn layer_morph(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let fp = frame_pos(gid, u.size);
    let p = fp * m.scale;

    // Wander: every lookup uses the same closed circle in z and w (the
    // fraction is taken first, so phase 1 is exactly phase 0).
    let circle = wander_circle(m.wanderRadius, fract(u.phase));
    let qx = fbm4(vec4f(p, circle), u.seed);
    let qy = fbm4(vec4f(p + vec2f(5.2, 1.3), circle), u.seed + 101u);

    if (m.source == 1u) {
        // The image covers the frame with a margin of the largest shift, so
        // the warp never pulls in an edge (x / sqrt(1 + x²) stays inside ±1).
        let maxShift = kImageShiftPerWarp * max(m.warp, 0.0);
        let w = 2.0 * vec2f(qx, qy);
        let shift = maxShift * w * inverseSqrt(1.0 + w * w);
        let aspect = u.size.x / u.size.y;
        let texSize = vec2f(textureDimensions(image, 0));
        let imageAspect = texSize.x / texSize.y;
        let height = max((aspect + 2.0 * maxShift) / imageAspect, 1.0 + 2.0 * maxShift);
        let q = (fp + shift) / height;
        let uv = vec2f(q.x / imageAspect + 0.5, 0.5 - q.y);
        let lod = log2(max(texSize.y / (height * u.size.y), 1.0));
        let s = textureSampleLevel(image, imageSampler, uv, lod);
        // Textures are premultiplied: keep the image's transparency.
        var c = vec3f(0.0);
        if (s.a > 0.0) { c = s.rgb / s.a; }
        composite(gid, c, s.a);
        return;
    }

    let v = fbm4(vec4f(p + m.warp * vec2f(qx, qy) * 2.0, circle), u.seed + 202u);
    let t = 0.5 + v * 1.6 * m.contrast;
    composite(gid, oklab_to_srgb(palette_oklab(m.colors, m.colorsCount, t)), 1.0);
}
