#include "Layer.h"

// Settings: LoopCore/LayerTypes/Gradient.swift
struct GradientParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    uint kind;          // 0 linear, 1 radial
    float angle;        // degrees
    float x;            // centre, 0..1 across from the left
    float y;            // centre, 0..1 up from the bottom
    float radius;
    float loopCycles;   // whole turns per loop, signed
};

kernel void layer_gradient(texture2d<float, access::read> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           constant LayerUniforms &u [[buffer(0)]],
                           constant GradientParams &g [[buffer(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 p = frame_pos(gid, u.size);
    float spin = 2.0f * M_PI_F * g.loopCycles * u.phase;
    float t;
    if (g.kind == 0) {
        float a = g.angle * (M_PI_F / 180.0f) + spin;
        float2 d = float2(precise::cos(a), precise::sin(a));
        // Span the whole frame in the gradient direction.
        float half_extent = abs(d.x) * 0.5f * u.size.x / u.size.y + abs(d.y) * 0.5f;
        t = dot(p, d) / (2.0f * half_extent) + 0.5f;
    } else {
        float2 orbit = g.loopCycles != 0.0f ? 0.12f * float2(precise::cos(spin), precise::sin(spin)) : float2(0.0f);
        t = length(p - setting_pos(g.x, g.y, u.size) - orbit) / max(g.radius, 1e-3f);
    }
    float3 c = oklab_to_srgb(palette_oklab(g.colors, g.colorsCount, t));
    composite(src, dst, gid, u, c, 1.0f);
}
