#pragma once
#include <metal_stdlib>
using namespace metal;

// ---------------------------------------------------------------------------
// Integer hashing. Matches `LoopHash` in LoopCore exactly.
// Never use sin()-based hashes: they differ between GPUs.

inline uint hmix(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}
inline uint hash2(uint a, uint b) { return hmix(hmix(a) ^ b); }
inline uint hash3(uint a, uint b, uint c) { return hmix(hash2(a, b) ^ c); }
inline uint hash4(uint a, uint b, uint c, uint d) { return hmix(hash3(a, b, c) ^ d); }
inline float hunit(uint h) { return float(h >> 8) * (1.0f / 16777216.0f); }

// ---------------------------------------------------------------------------
// 4D gradient noise. Wander loops sample it around a circle in z and w.

inline float grad4(uint h, float4 f) {
    uint k = h & 31u;
    float a = k < 24u ? f.x : f.y;
    float b = k < 16u ? f.y : f.z;
    float c = k < 8u ? f.z : f.w;
    return ((k & 1u) ? -a : a) + ((k & 2u) ? -b : b) + ((k & 4u) ? -c : c);
}

inline float4 fade4(float4 t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); }

/// Roughly -1..1.
inline float noise4(float4 p, uint seed) {
    float4 i = floor(p);
    float4 f = p - i;
    int4 c = int4(i);
    float4 u = fade4(f);
    uint s = hmix(seed);

    float zw[4];
    for (uint corner = 0; corner < 4; corner++) {
        uint dz = corner & 1u, dw = corner >> 1;
        uint hzw = hash2(s ^ as_type<uint>(c.z + int(dz)), as_type<uint>(c.w + int(dw)));
        float4 fo = f - float4(0, 0, float(dz), float(dw));
        float h00 = grad4(hash3(hzw, as_type<uint>(c.x),     as_type<uint>(c.y)),     fo - float4(0, 0, 0, 0));
        float h10 = grad4(hash3(hzw, as_type<uint>(c.x + 1), as_type<uint>(c.y)),     fo - float4(1, 0, 0, 0));
        float h01 = grad4(hash3(hzw, as_type<uint>(c.x),     as_type<uint>(c.y + 1)), fo - float4(0, 1, 0, 0));
        float h11 = grad4(hash3(hzw, as_type<uint>(c.x + 1), as_type<uint>(c.y + 1)), fo - float4(1, 1, 0, 0));
        zw[corner] = mix(mix(h00, h10, u.x), mix(h01, h11, u.x), u.y);
    }
    float v = mix(mix(zw[0], zw[1], u.z), mix(zw[2], zw[3], u.z), u.w);
    return v * 0.5f;
}

/// Fractal noise. Every octave scales the whole 4D point, including the
/// wander circle, so each octave's path stays closed.
inline float fbm4(float4 p, uint seed) {
    float sum = 0.0f, amp = 0.5f, norm = 0.0f;
    for (uint o = 0; o < 4; o++) {
        sum += amp * noise4(p, seed + o * 1013u);
        norm += amp;
        p = p * 2.0f + float4(17.3f, -9.1f, 0.0f, 0.0f);
        amp *= 0.5f;
    }
    return sum / norm;
}

// ---------------------------------------------------------------------------
// Colour. The working space is display-encoded sRGB, so blend modes match
// common design tools. Gradients and palettes mix in Oklab.

inline float3 linear_to_srgb(float3 x) {
    float3 lo = x * 12.92f;
    float3 hi = 1.055f * powr(max(x, 0.0f), 1.0f / 2.4f) - 0.055f;
    return select(hi, lo, x <= 0.0031308f);
}

inline float3 oklab_to_srgb(float3 lab) {
    float l = lab.x + 0.3963377774f * lab.y + 0.2158037573f * lab.z;
    float m = lab.x - 0.1055613458f * lab.y - 0.0638541728f * lab.z;
    float s = lab.x - 0.0894841775f * lab.y - 1.2914855480f * lab.z;
    l = l * l * l; m = m * m * m; s = s * s * s;
    float3 lin = float3(
         4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s,
        -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s,
        -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s);
    return linear_to_srgb(saturate(lin));
}

inline float3 srgb_to_linear(float3 x) {
    float3 lo = x / 12.92f;
    float3 hi = powr(max((x + 0.055f) / 1.055f, 0.0f), 2.4f);
    return select(hi, lo, x <= 0.04045f);
}

inline float3 srgb_to_oklab(float3 c) {
    float3 lin = srgb_to_linear(saturate(c));
    float l = 0.4122214708f * lin.r + 0.5363325363f * lin.g + 0.0514459929f * lin.b;
    float m = 0.2119034982f * lin.r + 0.6806995451f * lin.g + 0.1073969566f * lin.b;
    float s = 0.0883024619f * lin.r + 0.2817188376f * lin.g + 0.6299787005f * lin.b;
    l = powr(max(l, 0.0f), 1.0f / 3.0f); m = powr(max(m, 0.0f), 1.0f / 3.0f); s = powr(max(s, 0.0f), 1.0f / 3.0f);
    return float3(
        0.2104542553f * l + 0.7936177850f * m - 0.0040720468f * s,
        1.9779984951f * l - 2.4285922050f * m + 0.4505937099f * s,
        0.0259040371f * l + 0.7827717662f * m - 0.8086757660f * s);
}

/// Evenly spaced palette lookup, t in 0..1.
inline float3 palette_oklab(constant float4 *colors, uint count, float t) {
    t = saturate(t) * float(count - 1);
    uint i = min(uint(t), count - 2);
    return mix(colors[i].xyz, colors[i + 1].xyz, t - float(i));
}

// ---------------------------------------------------------------------------
// Blending, in display-encoded colour.

#define BLEND_NORMAL 0
#define BLEND_SCREEN 1
#define BLEND_ADD 2
#define BLEND_SOFT_LIGHT 3
#define BLEND_MULTIPLY 4
// Brighter of the two, per channel: never darkens, and where the light is
// brighter it keeps its own colour (gold over dark green stays gold, where
// screen and add drift towards olive).
#define BLEND_LIGHTEN 5

inline float3 soft_light(float3 b, float3 s) {
    // W3C compositing spec.
    float3 d = select(sqrt(b), ((16.0f * b - 12.0f) * b + 4.0f) * b, b <= 0.25f);
    return select(b + (2.0f * s - 1.0f) * (d - b), b - (1.0f - 2.0f * s) * b * (1.0f - b), s <= 0.5f);
}

inline float3 blend(float3 dst, float3 src, uint mode) {
    switch (mode) {
        case BLEND_SCREEN: return 1.0f - (1.0f - dst) * (1.0f - src);
        case BLEND_ADD: return dst + src;
        case BLEND_SOFT_LIGHT: return soft_light(saturate(dst), saturate(src));
        case BLEND_MULTIPLY: return dst * src;
        case BLEND_LIGHTEN: return max(dst, src);
        default: return src;
    }
}

/// Position relative to frame height, origin at the centre, y up.
inline float2 frame_pos(uint2 gid, float2 size) {
    float2 p = (float2(gid) + 0.5f - size * 0.5f) / size.y;
    return float2(p.x, -p.y);
}

/// A position setting (x 0 to 1 across from the left, y 0 to 1 up from the
/// bottom, the same in every layer type) in `frame_pos` coordinates.
inline float2 setting_pos(float x, float y, float2 size) {
    return float2((x - 0.5f) * size.x / size.y, y - 0.5f);
}
