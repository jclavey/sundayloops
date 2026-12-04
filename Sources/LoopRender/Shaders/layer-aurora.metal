#include "Layer.h"

// Settings: LoopCore/LayerTypes/Aurora.swift
struct AuroraParams {
    uint look;          // 0 silk, 1 aurora
    float4 colors[4];   // Oklab
    uint colorsCount;
    uint bands;         // 1...6
    float y;            // where the bands sit, 0..1 up from the bottom
    float height;       // wave height, frame heights
    float waves;        // crests per frame height, roughly
    float thickness;    // frame heights
    float softness;
    float wanderRadius; // wander circle radius in noise units
};

#define AURORA_MAX_BANDS 6
#define AURORA_MAX_COLUMNS 32

// Each band is a curve y(x) that ripples on a closed noise path, with a
// thickness and a sheen (silk) or rays (aurora) that vary along it.
// Returns centre, thickness, sheen or rays.
inline float3 aurora_curve(constant AuroraParams &m, constant LayerUniforms &u, uint i, uint n,
                           uint x_px, float2 circle) {
    float x = (float(x_px) + 0.5f - u.size.x * 0.5f) / u.size.y;
    float nx = x * m.waves;
    float band = float(i) * 5.3f;
    float spacing = max(m.thickness * 2.0f, 0.04f);
    float centre = (m.y - 0.5f) + (float(i) - 0.5f * float(n - 1)) * spacing
                 + m.height * 2.0f * noise4(float4(nx, band, circle), u.seed + 11u);
    float thick = m.thickness * (1.0f + 0.5f * noise4(float4(nx * 1.7f, band + 2.1f, circle), u.seed + 23u));
    float detail;
    if (m.look == 1) {
        // Fine vertical rays along the curtain.
        float r = noise4(float4(nx * 12.0f + 40.0f, band + 4.4f, circle), u.seed + 37u);
        detail = pow(saturate(0.55f + 1.6f * r), 1.5f);
    } else {
        // Broad sheen, as if the ribbon turns to catch the light.
        detail = saturate(0.65f + 1.2f * noise4(float4(nx * 2.3f + 20.0f, band + 4.4f, circle), u.seed + 37u));
    }
    return float3(centre, max(thick, 1e-3f), detail);
}

// The curves depend only on x, so they're worked out once per column of the
// threadgroup and shared, rather than for every pixel.
kernel void layer_aurora(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant LayerUniforms &u [[buffer(0)]],
                         constant AuroraParams &m [[buffer(1)]],
                         uint2 gid [[thread_position_in_grid]],
                         uint2 lid [[thread_position_in_threadgroup]],
                         uint2 tpg [[threads_per_threadgroup]]) {
    threadgroup float3 curve[AURORA_MAX_BANDS * AURORA_MAX_COLUMNS];
    uint n = clamp(m.bands, 1u, uint(AURORA_MAX_BANDS));
    uint cols = min(tpg.x, uint(AURORA_MAX_COLUMNS));
    bool aurora = m.look == 1;

    float a = 2.0f * M_PI_F * u.phase;
    float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));

    uint tid = lid.y * tpg.x + lid.x;
    for (uint k = tid; k < n * cols; k += tpg.x * tpg.y) {
        uint i = k / cols, col = k % cols;
        curve[i * AURORA_MAX_COLUMNS + col] = aurora_curve(m, u, i, n, gid.x - lid.x + col, circle);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    LAYER_GUARD;

    float y = frame_pos(gid, u.size).y;
    float soft = clamp(m.softness, 0.05f, 1.0f);
    float3 lab = 0.0f;
    float wsum = 0.0f;
    float clear = 1.0f;
    for (uint i = 0; i < n; i++) {
        // Columns past the shared array (only if threadgroups grow) work it out themselves.
        float3 c = lid.x < cols ? curve[i * AURORA_MAX_COLUMNS + lid.x] : aurora_curve(m, u, i, n, gid.x, circle);
        float dy = y - c.x, th = c.y;
        float w, t;
        if (aurora) {
            // The curve is the curtain's lower edge: brightest there, fading
            // slowly upwards and quickly downwards.
            float below = smoothstep(1.0f, 1.0f - soft, -dy / (0.4f * th));
            float above = exp(-max(dy, 0.0f) / (1.5f * th));
            w = (dy < 0.0f ? below : above) * c.z;
            t = saturate(dy / (4.0f * th));
        } else {
            w = smoothstep(1.0f, 1.0f - soft, abs(dy) / th) * c.z;
            t = (float(i) + 0.5f + 0.3f * clamp(dy / th, -1.0f, 1.0f)) / float(n);
        }
        lab += w * palette_oklab(m.colors, m.colorsCount, t);
        wsum += w;
        clear *= 1.0f - saturate(w);
    }
    float3 col = wsum > 1e-6f ? oklab_to_srgb(lab / wsum) : float3(0.0f);
    composite(src, dst, gid, u, col, 1.0f - clear);
}
