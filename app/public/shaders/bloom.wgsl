// Bloom (FutureEffects.md §4), before the grade: the composite's bright
// parts, taken down to a quarter of its size and blurred, which the grade adds
// back as light. Per frame and per pixel, so it can't affect the loop.
//
//   bloom_down    each quarter-size texel: the mean of its 4 x 4 pixels' light
//                 above a soft threshold, in linear light. The threshold is on
//                 the brightest channel, so a saturated blue line blooms as a
//                 white one does, and a dark background doesn't.
//   bloom_blur_h  then bloom_blur_v: a Gaussian, sigma in quarter-size texels.
// WORKING_FORMAT is replaced by the loader, as in layer.wgsl.

//#include "common.wgsl"

struct BloomUniforms {
    srcSize: vec2u,            // the composite (bloom_down) or the quarter-size image (blurs)
    dstSize: vec2u,
    sigma: f32,                // quarter-size texels
    taps: u32,                 // each side
}

@group(0) @binding(0) var bloomSrc: texture_2d<f32>;
@group(0) @binding(1) var bloomDst: texture_storage_2d<WORKING_FORMAT, write>;
@group(0) @binding(2) var<uniform> b: BloomUniforms;

@compute @workgroup_size(16, 16)
fn bloom_down(@builtin(global_invocation_id) id: vec3u) {
    if (id.x >= b.dstSize.x || id.y >= b.dstSize.y) { return; }
    var sum = vec3f(0.0);
    var n = 0.0;
    for (var j = 0u; j < 4u; j++) {
        for (var i = 0u; i < 4u; i++) {
            let pos = id.xy * 4u + vec2u(i, j);
            if (pos.x >= b.srcSize.x || pos.y >= b.srcSize.y) { continue; }
            let lin = srgb_to_linear(max(textureLoad(bloomSrc, pos, 0).rgb, vec3f(0.0)));
            let peak = max(lin.r, max(lin.g, lin.b));
            sum += lin * sstep(0.04, 0.5, peak);
            n += 1.0;
        }
    }
    textureStore(bloomDst, id.xy, vec4f(sum / max(n, 1.0), 1.0));
}

fn bloom_blur(id: vec2u, step: vec2i) {
    if (id.x >= b.dstSize.x || id.y >= b.dstSize.y) { return; }
    let last = vec2i(b.srcSize) - 1;
    let k = -0.5 / (b.sigma * b.sigma);
    var sum = vec3f(0.0);
    var total = 0.0;
    for (var t = -i32(b.taps); t <= i32(b.taps); t++) {
        let w = exp(k * f32(t * t));
        let pos = clamp(vec2i(id) + step * t, vec2i(0), last);
        sum += w * textureLoad(bloomSrc, pos, 0).rgb;
        total += w;
    }
    textureStore(bloomDst, id, vec4f(sum / total, 1.0));
}

@compute @workgroup_size(16, 16)
fn bloom_blur_h(@builtin(global_invocation_id) id: vec3u) { bloom_blur(id.xy, vec2i(1, 0)); }

@compute @workgroup_size(16, 16)
fn bloom_blur_v(@builtin(global_invocation_id) id: vec3u) { bloom_blur(id.xy, vec2i(0, 1)); }
