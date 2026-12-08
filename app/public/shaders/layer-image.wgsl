//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Image.swift
struct ImageParams {
    blur: f32,                 // 0..1 of 4% of the frame height
    darken: f32,
    treatment: u32,            // 0 original, 1 tint, 2 duotone
    tint: array<vec4f, 1>,     // Oklab
    duotone: array<vec4f, 2>,  // Oklab: shadows, highlights
    amount: f32,
    pan: f32,                  // orbit radius, frame heights
    zoom: f32,                 // extra zoom at the far point of each cycle
    loopCycles: f32,           // whole pan-and-zoom cycles per loop, signed
}
@group(0) @binding(3) var<uniform> m: ImageParams;
@group(0) @binding(4) var imageSampler: sampler;
@group(0) @binding(5) var image: texture_2d<f32>;

// The image covers the frame, with enough margin that panning and zooming
// never show an edge. Every pixel is a pure function of the phase.
@compute @workgroup_size(16, 16)
fn layer_image(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let aspect = u.size.x / u.size.y;
    let texSize = vec2f(textureDimensions(image, 0));
    let imageAspect = texSize.x / texSize.y;

    // One cycle: the view circles once and zooms in and back out. Angles in turns.
    let moving = m.loopCycles != 0.0;
    let pan = select(0.0, m.pan, moving);
    let start = hunit(hmix(u.seed));
    let a = start + m.loopCycles * u.phase;
    let offset = pan * vec2f(cos_turns(a), sin_turns(a));
    // Zoom is a quarter cycle on, so the loop point is mid-zoom, never at a turning point.
    let zoom = select(1.0, 1.0 + m.zoom * (0.5 + 0.5 * sin_turns(a - start)), moving);

    // Image height in frame heights: covers the frame plus the pan margin.
    let scale = max((aspect + 2.0 * pan) / imageAspect, 1.0 + 2.0 * pan) * zoom;
    let q = (p - offset) / scale;
    let uv = vec2f(q.x / imageAspect + 0.5, 0.5 - q.y);

    // Texels per output pixel picks the mip level. Blur samples a ring of
    // taps from a coarser level.
    let lod = log2(max(texSize.y / (scale * u.size.y), 1.0));
    let blurUV = m.blur * 0.04 / scale;             // radius in uv (heights)
    let blurTexels = blurUV * texSize.y;
    var c: vec3f;
    if (blurTexels > 1.0) {
        // 24 taps on a Vogel spiral, weighted towards the middle, from a mip
        // level a few times finer than the radius.
        let blurLod = max(lod, log2(blurTexels) - 3.0);
        c = vec3f(0.0);
        var wsum = 0.0;
        for (var i = 0u; i < 24u; i++) {
            let r = sqrt((f32(i) + 0.5) / 24.0);
            let ang = f32(i) * 2.39996323 / (2.0 * PI);   // turns
            let o = r * blurUV * vec2f(cos_turns(ang) / imageAspect, sin_turns(ang));
            let w = exp(-2.0 * r * r);
            c += w * textureSampleLevel(image, imageSampler, uv + o, blurLod).rgb;
            wsum += w;
        }
        c /= wsum;
    } else {
        c = textureSampleLevel(image, imageSampler, uv, lod).rgb;
    }

    if (m.treatment != 0u) {
        let lab = srgb_to_oklab(c);
        var treated: vec3f;
        if (m.treatment == 1u) { treated = oklab_to_srgb(vec3f(lab.x, m.tint[0].yz)); }
        else { treated = oklab_to_srgb(mix(m.duotone[0].xyz, m.duotone[1].xyz, saturate(lab.x))); }
        c = mix(c, treated, saturate(m.amount));
    }
    c *= 1.0 - saturate(m.darken);
    composite(gid, c, 1.0);
}
