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

fragment float4 present_fragment(PresentVertex in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return float4(saturate(tex.sample(s, in.uv).rgb), 1.0f);
}
