#include "Layer.h"

// Settings: LoopCore/LayerTypes/Streaks.swift
struct StreaksParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float angle;        // direction of travel, degrees
    float length;       // frame heights
    float thickness;    // frame heights
    float density;      // lanes per frame height
    float loopCycles;   // whole cycles per loop, signed
};

// One cycle in the declaration's speed units: 3 frame heights.
#define STREAK_CYCLE 3.0f

// The frame is cut into lanes along the direction of travel. Each lane has
// at most one streak, which repeats every `tile` frame heights along the
// lane. A lane's speed is r × the layer's speed and its tile is r × the
// cycle, so every lane moves exactly `loopCycles` tiles per loop: lanes run
// at different speeds and still close the loop. The shortest tile (2.1) is
// longer than the frame's diagonal, so a lane never shows two heads at once.
kernel void layer_streaks(texture2d<float, access::read> src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          constant LayerUniforms &u [[buffer(0)]],
                          constant StreaksParams &m [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 p = frame_pos(gid, u.size);
    float a = m.angle * (M_PI_F / 180.0f);
    float2 dir = float2(precise::cos(a), precise::sin(a));
    float along = dot(p, dir);
    float across = dot(p, float2(-dir.y, dir.x));

    float density = max(m.density, 0.5f);
    int lane0 = int(floor(across * density));
    uint s = hmix(u.seed);
    uint count = max(m.colorsCount, 1u);

    float travel = fract(m.loopCycles * u.phase);
    float3 lab = 0.0f;
    float total = 0.0f;
    // A streak's glow can spill into the next lanes.
    for (int j = -2; j <= 2; j++) {
        int lane = lane0 + j;
        uint h = hash2(s, as_type<uint>(lane));
        if (hunit(h) > 0.65f) continue;   // empty lane

        float r = 0.7f + 0.7f * hunit(hash2(h, 1u));
        float tile = STREAK_CYCLE * r;
        float centre = (float(lane) + 0.5f + 0.6f * (hunit(hash2(h, 2u)) - 0.5f)) / density;
        float len = min(m.length * (0.6f + 0.8f * hunit(hash2(h, 3u))), 0.85f * tile);
        float thick = max(m.thickness * (0.6f + 0.8f * hunit(hash2(h, 4u))), 1e-4f);
        float bright = 0.5f + 0.5f * hunit(hash2(h, 5u));
        float start = tile * hunit(hash2(h, 6u));

        // Distance ahead of the head, wrapped into (-(tile - margin), margin].
        // Only the fraction of a cycle matters; taking it first makes phase 1
        // exactly phase 0 (a whole number of cycles), with no rounding.
        float head = start + travel * tile;
        float margin = 4.0f * thick;
        float d = along - head;
        d = margin - fract((margin - d) / tile) * tile;

        // The front fades in over the first 20% of the streak (and a little
        // ahead of the tip), so the brightest point sits behind the tip; the
        // tail fades out behind it.
        float front = smoothstep(2.0f * thick, -0.2f * len, d);
        float tail = pow(saturate(1.0f + d / len), 2.0f);
        tail *= front;
        float x = across - centre;
        float profile = exp(-(x * x) / (thick * thick)) + 0.25f * exp(-(x * x) / (16.0f * thick * thick));
        float w = bright * tail * profile;
        if (w <= 0.0f) continue;

        uint ci = hash2(h, 7u) % count;
        lab += w * m.colors[ci].xyz;
        total += w;
    }
    float3 c = total > 1e-6f ? oklab_to_srgb(lab / total) : float3(0.0f);
    composite(src, dst, gid, u, c, saturate(total));
}
