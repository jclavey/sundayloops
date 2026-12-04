#include "Layer.h"

// Settings: LoopCore/LayerTypes/Rays.swift
struct RaysParams {
    float4 colors[1];   // Oklab
    float x;            // origin, 0..1 across from the left (outside is off the frame)
    float y;            // origin, 0..1 up from the bottom
    float angle;        // degrees
    float spread;       // degrees
    float count;        // rays across the fan
    float reach;        // frame heights
    float intensity;
    float wanderRadius; // wander circle radius in noise units
};

// Ray brightness is noise sampled on a circle of directions around the
// origin, so it's seamless all the way round, and around the wander circle
// in the other two dimensions, so it shimmers and loops.
kernel void layer_rays(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant LayerUniforms &u [[buffer(0)]],
                       constant RaysParams &m [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 d = frame_pos(gid, u.size) - setting_pos(m.x, m.y, u.size);
    float dist = length(d);
    float2 dir = dist > 1e-5f ? d / dist : float2(1.0f, 0.0f);

    float a = 2.0f * M_PI_F * u.phase;
    float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));

    // About `count` rays across the fan: noise cells around the whole circle.
    float spread = clamp(m.spread, 1.0f, 360.0f);
    float cells = max(m.count, 1.0f) * 360.0f / spread;
    float r = cells / (2.0f * M_PI_F);
    float n = 0.7f * noise4(float4(dir * r, circle), u.seed)
            + 0.3f * noise4(float4(dir * r * 2.3f + 7.1f, circle), u.seed + 17u);
    float shafts = pow(saturate(0.5f + 1.4f * n), 2.0f);

    // Fan mask: full inside the middle 60% of the spread, fading to its edge.
    float mask = 1.0f;
    if (spread < 360.0f) {
        float fan = m.angle * (M_PI_F / 180.0f);
        float off = abs(atan2(dir.x * precise::sin(fan) - dir.y * precise::cos(fan),
                              dir.x * precise::cos(fan) + dir.y * precise::sin(fan)));
        float half_spread = 0.5f * spread * (M_PI_F / 180.0f);
        mask = smoothstep(half_spread, 0.6f * half_spread, off);
    }

    float reach = max(m.reach, 0.05f);
    float fade = exp(-dist / reach);
    // A soft glow at the source, where the rays crowd together.
    float glow = exp(-(dist * dist) / (0.02f * reach * reach));
    float light = m.intensity * (mask * shafts * fade + 0.5f * glow * mask);

    float3 c = oklab_to_srgb(m.colors[0].xyz);
    composite(src, dst, gid, u, c, saturate(light));
}
