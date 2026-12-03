#include "Layer.h"

// Settings: LoopCore/LayerTypes/Morph.swift
struct MorphParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float scale;
    float warp;
    float contrast;
    float wanderRadius; // wander circle radius in noise units
};

kernel void layer_morph(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant MorphParams &m [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 p = frame_pos(gid, u.size) * m.scale;

    // Wander: every lookup uses the same closed circle in z and w.
    float a = 2.0f * M_PI_F * u.phase;
    float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));

    float qx = fbm4(float4(p, circle), u.seed);
    float qy = fbm4(float4(p + float2(5.2f, 1.3f), circle), u.seed + 101u);
    float v = fbm4(float4(p + m.warp * float2(qx, qy) * 2.0f, circle), u.seed + 202u);

    float t = 0.5f + v * 1.6f * m.contrast;
    float3 c = oklab_to_srgb(palette_oklab(m.colors, m.colorsCount, t));
    composite(src, dst, gid, u, c, 1.0f);
}
