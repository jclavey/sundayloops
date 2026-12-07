// Port of the export and preview parts of Shaders/Output.metal.

//#include "common.wgsl"

/// Triangular dither in LSBs, -1..1, seeded by frame and pixel.
fn tpdf(pos: vec2u, frame: u32, channel: u32) -> f32 {
    let h1 = hash4(pos.x, pos.y, frame, channel);
    let h2 = hmix(h1 ^ 0x9e3779b9u);
    return hunit(h1) + hunit(h2) - 1.0;
}

fn grain_noise(pos: vec2u, frame: u32, channel: u32, grain: f32) -> f32 {
    if (grain <= 1.0) { return tpdf(pos, frame, channel); }
    let p = (vec2f(pos) + 0.5) / grain;
    let i = floor(p);
    var f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    let c = vec2i(i);
    var sum = 0.0;
    for (var layer = 0u; layer < 2u; layer++) {
        let s = hash3(frame, channel, layer);
        let a = hunit(hash3(s, bitcast<u32>(c.x), bitcast<u32>(c.y)));
        let b = hunit(hash3(s, bitcast<u32>(c.x + 1), bitcast<u32>(c.y)));
        let d = hunit(hash3(s, bitcast<u32>(c.x), bitcast<u32>(c.y + 1)));
        let e = hunit(hash3(s, bitcast<u32>(c.x + 1), bitcast<u32>(c.y + 1)));
        sum += mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
    }
    return (sum - 1.0) * 1.7;
}

fn quantise(code: f32, d: f32) -> u32 { return u32(clamp(round(code + d), 0.0, 255.0)); }

// ---------------------------------------------------------------------------
// Float composite -> 8-bit 4:2:0 video-range Rec. 709, NV12 in a buffer
// (WebGPU can't write video textures). One thread per 4 x 2 pixels: two luma
// words and one chroma word (Cb Cr Cb Cr).

struct OutputUniforms {
    width: u32,
    height: u32,
    frameIndex: u32,
    dither: f32,
    grain: f32,
}

@group(0) @binding(0) var yuvSrc: texture_2d<f32>;
@group(0) @binding(1) var<storage, read_write> nv12: array<u32>;
@group(0) @binding(2) var<uniform> o: OutputUniforms;

fn luma_code(pos: vec2u, rgb: vec3f) -> u32 {
    let y = dot(rgb, vec3f(0.2126, 0.7152, 0.0722));
    return quantise(16.0 + 219.0 * y, o.dither * grain_noise(pos, o.frameIndex, 0u, o.grain));
}

fn chroma_codes(cpos: vec2u, rgb: vec3f) -> u32 {
    let y = dot(rgb, vec3f(0.2126, 0.7152, 0.0722));
    let cb = (rgb.b - y) / 1.8556;
    let cr = (rgb.r - y) / 1.5748;
    let dcb = o.dither * grain_noise(cpos, o.frameIndex, 1u, o.grain * 0.5);
    let dcr = o.dither * grain_noise(cpos, o.frameIndex, 2u, o.grain * 0.5);
    return quantise(128.0 + 224.0 * cb, dcb) | (quantise(128.0 + 224.0 * cr, dcr) << 8u);
}

@compute @workgroup_size(16, 16)
fn to_nv12(@builtin(global_invocation_id) id: vec3u) {
    let wordsPerRow = o.width / 4u;
    if (id.x >= wordsPerRow || id.y >= o.height / 2u) { return; }
    let x0 = id.x * 4u;
    let y0 = id.y * 2u;
    var row0 = 0u;
    var row1 = 0u;
    var chroma = 0u;
    for (var b = 0u; b < 2u; b++) {          // two 2x2 blocks across
        var sum = vec3f(0.0);
        for (var j = 0u; j < 4u; j++) {
            let pos = vec2u(x0 + b * 2u + (j & 1u), y0 + (j >> 1u));
            let rgb = saturate(textureLoad(yuvSrc, pos, 0).rgb);
            sum += rgb;
            let code = luma_code(pos, rgb);
            let shift = (b * 2u + (j & 1u)) * 8u;
            if ((j >> 1u) == 0u) { row0 |= code << shift; } else { row1 |= code << shift; }
        }
        chroma |= chroma_codes(vec2u(id.x * 2u + b, id.y), sum * 0.25) << (b * 16u);
    }
    nv12[y0 * wordsPerRow + id.x] = row0;
    nv12[(y0 + 1u) * wordsPerRow + id.x] = row1;
    nv12[o.height * wordsPerRow + id.y * wordsPerRow + id.x] = chroma;
}

// ---------------------------------------------------------------------------
// Preview: draw the composite scaled into the canvas, dithered by one code.

struct PresentOut {
    @builtin(position) position: vec4f,
    @location(0) uv: vec2f,
}

@vertex
fn present_vertex(@builtin(vertex_index) vid: u32) -> PresentOut {
    let pos = vec2f(f32((vid << 1u) & 2u), f32(vid & 2u));
    var v: PresentOut;
    v.position = vec4f(pos * 2.0 - 1.0, 0.0, 1.0);
    v.uv = vec2f(pos.x, 1.0 - pos.y);
    return v;
}

@group(0) @binding(0) var presentTex: texture_2d<f32>;
@group(0) @binding(1) var presentSampler: sampler;

@fragment
fn present_fragment(in: PresentOut) -> @location(0) vec4f {
    let c = saturate(textureSample(presentTex, presentSampler, in.uv).rgb);
    let pos = vec2u(in.position.xy);
    let d = vec3f(tpdf(pos, 0x5711u, 0u), tpdf(pos, 0x5711u, 1u), tpdf(pos, 0x5711u, 2u));
    return vec4f(saturate(c + d / 255.0), 1.0);
}
