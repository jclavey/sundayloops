// Port of the grade kernel in Shaders/Output.metal: the final grade
// (LoopCore/Grade.swift) on the whole composite. Per pixel, so it can't
// affect the loop. Bloom first (bloom.wgsl's blurred light, added in linear
// light, when bloom is on). Brightness and contrast work on light (linear), so black
// stays black; saturation and tint in Oklab; the vignette last, fading
// towards its colour (black by default), and text-safe dimming over both.
// WORKING_FORMAT is replaced by the loader, as in layer.wgsl.

//#include "common.wgsl"

struct GradeUniforms {
    tint: vec4f,               // Oklab (w unused)
    vignetteColor: vec4f,      // linear sRGB (w unused); black by default
    size: vec2f,               // output size in pixels
    brightness: f32,           // stops
    contrast: f32,             // log-space slope change around mid-grey
    saturation: f32,           // chroma scale - 1
    tintAmount: f32,
    vignette: f32,
    textSafeAmount: f32,
    textSafeArea: u32,         // 0 off, 1 centre, 2 lower third
    bloom: f32,                // gain on the bloom image; 0 is off (and bloomTex isn't read)
}

@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var dst: texture_storage_2d<WORKING_FORMAT, write>;
@group(0) @binding(2) var<uniform> g: GradeUniforms;
@group(0) @binding(3) var bloomTex: texture_2d<f32>;   // a quarter of the size, linear light

const TEXT_SAFE_CENTRE: u32 = 1u;
const TEXT_SAFE_LOWER_THIRD: u32 = 2u;

// The bloom image at this pixel: bilinear by hand (rgba32float, used by the checks, isn't filterable).
fn bloom_at(gid: vec2u) -> vec3f {
    let size = vec2i(textureDimensions(bloomTex));
    let q = (vec2f(gid) + 0.5) / 4.0 - 0.5;
    let i = floor(q);
    let f = q - i;
    let a = clamp(vec2i(i), vec2i(0), size - 1);
    let c = clamp(vec2i(i) + 1, vec2i(0), size - 1);
    let top = mix(textureLoad(bloomTex, a, 0).rgb, textureLoad(bloomTex, vec2i(c.x, a.y), 0).rgb, f.x);
    let bottom = mix(textureLoad(bloomTex, vec2i(a.x, c.y), 0).rgb, textureLoad(bloomTex, c, 0).rgb, f.x);
    return mix(top, bottom, f.y);
}

@compute @workgroup_size(16, 16)
fn grade(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (gid.x >= u32(g.size.x) || gid.y >= u32(g.size.y)) { return; }
    let px = textureLoad(src, gid, 0);
    var lin = srgb_to_linear(max(px.rgb, vec3f(0.0)));
    if (g.bloom > 0.0) { lin += g.bloom * bloom_at(gid); }
    lin *= exp2(g.brightness);
    // Contrast: a power curve through mid-grey (0.18).
    lin = 0.18 * pow(max(lin / 0.18, vec3f(0.0)), vec3f(1.0 + g.contrast));
    var lab = srgb_to_oklab(linear_to_srgb(lin));
    lab = vec3f(lab.x, lab.yz * (1.0 + g.saturation));
    lab = vec3f(lab.x, mix(lab.yz, g.tint.yz, g.tintAmount));
    var c = oklab_to_srgb(lab);
    // Vignette: darkens towards the corners, by distance in frame heights.
    let p = (vec2f(gid) + 0.5 - g.size * 0.5) / g.size.y;
    let r = length(p) / length(vec2f(0.5 * g.size.x / g.size.y, 0.5));
    let vig = g.vignette * 0.85 * sstep(0.35, 1.05, r);
    var v = 1.0 - vig;
    // Text-safe dimming, in frame heights from the centre (y up): a soft
    // ellipse over the middle, or a soft band across the lower third.
    let q = vec2f(p.x, -p.y);
    var area = 0.0;
    if (g.textSafeArea == TEXT_SAFE_CENTRE) {
        let e = q / vec2f(0.62 * g.size.x / g.size.y, 0.30);
        area = 1.0 - sstep(0.55, 1.0, length(e));
    } else if (g.textSafeArea == TEXT_SAFE_LOWER_THIRD) {
        let d = abs(q.y + 0.27);
        area = 1.0 - sstep(0.09, 0.21, d);
    }
    let dim = 1.0 - 0.7 * g.textSafeAmount * area;
    v *= dim;
    // Towards the vignette colour; with black this is just c * v.
    c = linear_to_srgb(srgb_to_linear(c) * v + g.vignetteColor.rgb * (vig * dim));
    textureStore(dst, gid, vec4f(c, px.a));
}
