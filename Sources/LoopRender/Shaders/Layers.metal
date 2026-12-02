#include "Common.h"
#include "ShaderTypes.h"

// Each layer kernel reads the composite so far and writes the composite
// with this layer applied. Every output is a pure function of the
// parameters and the phase.

inline void composite(texture2d<float, access::read> src, texture2d<float, access::write> dst,
                      uint2 gid, constant LayerUniforms &u, float3 color, float alpha) {
    float3 below = u.isBackground ? float3(0.0f) : src.read(gid).rgb;
    float3 c = mix(below, blend(below, color, u.blendMode), saturate(alpha * u.opacity));
    dst.write(float4(c, 1.0f), gid);
}

kernel void layer_gradient(texture2d<float, access::read> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           constant LayerUniforms &u [[buffer(0)]],
                           constant GradientParams &g [[buffer(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= uint(u.size.x) || gid.y >= uint(u.size.y)) return;
    float2 p = frame_pos(gid, u.size);
    float spin = 2.0f * M_PI_F * g.turns * u.phase;
    float t;
    if (g.kind == 0) {
        float a = g.angle + spin;
        float2 d = float2(precise::cos(a), precise::sin(a));
        // Span the whole frame in the gradient direction.
        float half_extent = abs(d.x) * 0.5f * u.size.x / u.size.y + abs(d.y) * 0.5f;
        t = dot(p, d) / (2.0f * half_extent) + 0.5f;
    } else {
        float2 orbit = g.turns != 0.0f ? 0.12f * float2(precise::cos(spin), precise::sin(spin)) : float2(0.0f);
        t = length(p - g.center - orbit) / max(g.radius, 1e-3f);
    }
    float3 c = oklab_to_srgb(palette_oklab(g.colors, g.count, t));
    composite(src, dst, gid, u, c, 1.0f);
}

kernel void layer_morph(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant MorphParams &m [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= uint(u.size.x) || gid.y >= uint(u.size.y)) return;
    float2 p = frame_pos(gid, u.size) * m.scale;

    // Wander: every lookup uses the same closed circle in z and w.
    float a = 2.0f * M_PI_F * u.phase;
    float2 circle = m.radius * float2(precise::cos(a), precise::sin(a));

    float qx = fbm4(float4(p, circle), u.seed);
    float qy = fbm4(float4(p + float2(5.2f, 1.3f), circle), u.seed + 101u);
    float v = fbm4(float4(p + m.warp * float2(qx, qy) * 2.0f, circle), u.seed + 202u);

    float t = 0.5f + v * 1.6f * m.contrast;
    float3 c = oklab_to_srgb(palette_oklab(m.colors, m.count, t));
    composite(src, dst, gid, u, c, 1.0f);
}
