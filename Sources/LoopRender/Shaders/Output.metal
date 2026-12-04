#include "Common.h"
#include "ShaderTypes.h"

// ---------------------------------------------------------------------------
// Float composite -> 8-bit 4:2:0 video-range Rec. 709 YUV, with dither.
// One thread per 2x2 block. Luma goes to an r8 plane, chroma to an rg8 plane.

/// Triangular dither in LSBs, -1..1, seeded by frame and pixel.
inline float tpdf(uint2 pos, uint frame, uint channel) {
    uint h1 = hash4(pos.x, pos.y, frame, channel);
    uint h2 = hmix(h1 ^ 0x9e3779b9u);
    return hunit(h1) + hunit(h2) - 1.0f;
}

/// Smooth triangular-ish dither with features about `grain` pixels across:
/// bilinear value noise on a hashed lattice, two layers summed.
inline float grain_noise(uint2 pos, uint frame, uint channel, float grain) {
    if (grain <= 1.0f) return tpdf(pos, frame, channel);
    float2 p = (float2(pos) + 0.5f) / grain;
    float2 i = floor(p), f = p - i;
    f = f * f * (3.0f - 2.0f * f);
    int2 c = int2(i);
    float sum = 0.0f;
    for (uint layer = 0; layer < 2; layer++) {
        uint s = hash3(frame, channel, layer);
        float a = hunit(hash3(s, as_type<uint>(c.x), as_type<uint>(c.y)));
        float b = hunit(hash3(s, as_type<uint>(c.x + 1), as_type<uint>(c.y)));
        float d = hunit(hash3(s, as_type<uint>(c.x), as_type<uint>(c.y + 1)));
        float e = hunit(hash3(s, as_type<uint>(c.x + 1), as_type<uint>(c.y + 1)));
        sum += mix(mix(a, b, f.x), mix(d, e, f.x), f.y);
    }
    // Interpolation shrinks the spread; scale back to roughly the per-pixel range.
    return (sum - 1.0f) * 1.7f;
}

inline float quantise(float code, float d) {
    return clamp(rint(code + d), 0.0f, 255.0f) / 255.0f;
}

kernel void to_yuv420(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> luma [[texture(1)]],
                      texture2d<float, access::write> chroma [[texture(2)]],
                      constant OutputUniforms &o [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= chroma.get_width() || gid.y >= chroma.get_height()) return;
    const float3 kY = float3(0.2126f, 0.7152f, 0.0722f);
    float dith = o.dither;
    float3 sum = float3(0.0f);
    for (uint j = 0; j < 4; j++) {
        uint2 pos = gid * 2 + uint2(j & 1u, j >> 1);
        float3 rgb = saturate(src.read(pos).rgb);
        sum += rgb;
        float y = dot(rgb, kY);
        luma.write(float4(quantise(16.0f + 219.0f * y, dith * grain_noise(pos, o.frameIndex, 0u, o.grain))), pos);
    }
    float3 rgb = sum * 0.25f;
    float y = dot(rgb, kY);
    float cb = (rgb.b - y) / 1.8556f;
    float cr = (rgb.r - y) / 1.5748f;
    float dcb = dith * grain_noise(gid, o.frameIndex, 1u, o.grain * 0.5f);
    float dcr = dith * grain_noise(gid, o.frameIndex, 2u, o.grain * 0.5f);
    chroma.write(float4(quantise(128.0f + 224.0f * cb, dcb), quantise(128.0f + 224.0f * cr, dcr), 0, 0), gid);
}

// ---------------------------------------------------------------------------
// Readback for tests and stills.

kernel void to_buffer(texture2d<float, access::read> src [[texture(0)]],
                      device float4 *out [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= src.get_width() || gid.y >= src.get_height()) return;
    out[gid.y * src.get_width() + gid.x] = src.read(gid);
}

// ---------------------------------------------------------------------------
// Final grade (LoopCore/Grade.swift), on the whole composite. Per pixel, so it
// can't affect the loop. Brightness and contrast work on light (linear), so
// black stays black; saturation and tint in Oklab; the vignette last, fading
// towards its colour (black by default), and text-safe dimming over both.

#define TEXT_SAFE_CENTRE 1u
#define TEXT_SAFE_LOWER_THIRD 2u

kernel void grade(texture2d<float, access::read> src [[texture(0)]],
                  texture2d<float, access::write> dst [[texture(1)]],
                  constant GradeUniforms &g [[buffer(0)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float4 px = src.read(gid);
    float3 lin = srgb_to_linear(max(px.rgb, 0.0f));
    lin *= exp2(g.brightness);
    // Contrast: a power curve through mid-grey (0.18).
    lin = 0.18f * powr(max(lin / 0.18f, 0.0f), 1.0f + g.contrast);
    float3 lab = srgb_to_oklab(linear_to_srgb(lin));
    lab.yz *= 1.0f + g.saturation;
    lab.yz = mix(lab.yz, g.tint.yz, g.tintAmount);
    float3 c = oklab_to_srgb(lab);
    // Vignette: darkens towards the corners, by distance in frame heights.
    float2 p = (float2(gid) + 0.5f - g.size * 0.5f) / g.size.y;
    float r = length(p) / length(float2(0.5f * g.size.x / g.size.y, 0.5f));
    float vig = g.vignette * 0.85f * smoothstep(0.35f, 1.05f, r);
    float v = 1.0f - vig;
    // Text-safe dimming, in frame heights from the centre (y up): a soft
    // ellipse over the middle, or a soft band across the lower third.
    float2 q = float2(p.x, -p.y);
    float area = 0.0f;
    if (g.textSafeArea == TEXT_SAFE_CENTRE) {
        float2 e = q / float2(0.62f * g.size.x / g.size.y, 0.30f);
        area = 1.0f - smoothstep(0.55f, 1.0f, length(e));
    } else if (g.textSafeArea == TEXT_SAFE_LOWER_THIRD) {
        float d = abs(q.y + 0.27f);
        area = 1.0f - smoothstep(0.09f, 0.21f, d);
    }
    float dim = 1.0f - 0.7f * g.textSafeAmount * area;
    v *= dim;
    // Towards the vignette colour; with black this is just c * v, as before.
    c = linear_to_srgb(srgb_to_linear(c) * v + g.vignetteColor.rgb * (vig * dim));
    dst.write(float4(c, px.a), gid);
}

// ---------------------------------------------------------------------------
// Comfort check (ComfortCheck.swift): per cell of `block` x `block` pixels,
// the mean relative luminance (linear Rec. 709) and WCAG's red flash measure,
// (R - G - B) x 320 for saturated red (R / (R + G + B) >= 0.8), else 0.

kernel void comfort_cells(texture2d<float, access::read> src [[texture(0)]],
                          device float2 *out [[buffer(0)]],
                          constant uint &block [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    uint cw = src.get_width() / block, ch = src.get_height() / block;
    if (gid.x >= cw || gid.y >= ch) return;
    float l = 0.0f, r = 0.0f;
    for (uint y = 0; y < block; y++) {
        for (uint x = 0; x < block; x++) {
            float3 lin = srgb_to_linear(saturate(src.read(gid * block + uint2(x, y)).rgb));
            l += dot(lin, float3(0.2126f, 0.7152f, 0.0722f));
            float total = lin.r + lin.g + lin.b;
            if (total > 0.0f && lin.r >= 0.8f * total) r += max(0.0f, lin.r - lin.g - lin.b) * 320.0f;
        }
    }
    float k = 1.0f / float(block * block);
    out[gid.y * cw + gid.x] = float2(l * k, r * k);
}

/// For the GPU/CPU hash agreement test.
kernel void hash_probe(device const uint4 *in [[buffer(0)]],
                       device uint *out [[buffer(1)]],
                       uint i [[thread_position_in_grid]]) {
    uint4 v = in[i];
    out[i] = hash4(v.x, v.y, v.z, v.w);
}

// ---------------------------------------------------------------------------
// Preview: draw the composite scaled into the view.

struct PresentVertex {
    float4 position [[position]];
    float2 uv;
};

vertex PresentVertex present_vertex(uint vid [[vertex_id]]) {
    float2 pos = float2((vid << 1) & 2, vid & 2);
    PresentVertex v;
    v.position = float4(pos * 2.0f - 1.0f, 0.0f, 1.0f);
    v.uv = float2(pos.x, 1.0f - pos.y);
    return v;
}

// Dithered by one code, as exports are, so dark gradients in the preview
// don't show contour bands that the exported video doesn't have. Assumes an
// 8-bit drawable; the dither is fixed per screen pixel.
fragment float4 present_fragment(PresentVertex in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 c = saturate(tex.sample(s, in.uv).rgb);
    uint2 pos = uint2(in.position.xy);
    float3 d = float3(tpdf(pos, 0x5711u, 0u), tpdf(pos, 0x5711u, 1u), tpdf(pos, 0x5711u, 2u));
    return float4(saturate(c + d / 255.0f), 1.0f);
}
