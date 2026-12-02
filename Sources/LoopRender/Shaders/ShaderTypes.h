// Structs shared with Swift. Keep in step with `ShaderTypes.swift`:
// float4 fields first, then 4-byte scalars, padded to 16 bytes.
#pragma once
#include <metal_stdlib>

struct LayerUniforms {
    float2 size;        // output size in pixels
    float phase;        // 0..1, never wrapped by the renderer
    float duration;     // loop length in seconds
    float opacity;
    uint blendMode;
    uint seed;
    uint isBackground;  // 1: composite over black, ignoring the input
};

struct GradientParams {
    float4 colors[4];   // Oklab, w unused
    uint count;
    uint kind;          // 0 linear, 1 radial
    float angle;        // radians
    float turns;
    float2 center;
    float radius;
    float pad;
};

struct MorphParams {
    float4 colors[4];   // Oklab, w unused
    uint count;
    float scale;
    float warp;
    float contrast;
    float radius;       // wander circle radius in noise units
    float pad0;
    float pad1;
    float pad2;
};

struct OutputUniforms {
    uint frameIndex;    // seeds the dither
    float dither;       // dither amplitude in 8-bit codes (0 = off)
    float grain;        // dither grain size in pixels (1 = per pixel)
    uint pad1;
};
