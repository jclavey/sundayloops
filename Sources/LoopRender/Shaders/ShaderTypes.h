// Structs shared with Swift. Keep in step with `ShaderTypes.swift`.
// (Layer settings structs live in each layer's .metal file and are filled
// by name from reflection, so they have no Swift copy.)
//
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

struct GradeUniforms {
    float4 tint;        // Oklab (w unused)
    float4 vignetteColor; // linear sRGB (w unused); black by default
    float2 size;        // output size in pixels
    float brightness;   // stops
    float contrast;     // log-space slope change around mid-grey
    float saturation;   // chroma scale - 1
    float tintAmount;
    float vignette;
    float textSafeAmount;
    uint textSafeArea;  // TEXT_SAFE_* in Output.metal
    uint pad0, pad1, pad2;
};

struct OutputUniforms {
    uint frameIndex;    // seeds the dither
    float dither;       // dither amplitude in 8-bit codes (0 = off)
    float grain;        // dither grain size in pixels (1 = per pixel)
    uint pad1;
};
