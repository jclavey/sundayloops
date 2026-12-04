#include "Layer.h"

// Settings: LoopCore/LayerTypes/Flare.swift
struct FlareParams {
    uint look;          // 0 lens flare, 1 light leak
    float4 colors[4];   // Oklab
    uint colorsCount;
    float x;            // source, 0..1 across from the left (a little outside is off the frame)
    float y;            // source, 0..1 up from the bottom
    uint ghosts;        // 0...10
    float streak;       // 0..1
    uint count;         // light leak glows, 1...4
    float size;         // light leak glow radius, frame heights
    float intensity;
    float drift;        // frame heights
    float wanderRadius; // wander circle radius in noise units
};

#define FLARE_MAX_GHOSTS 10u
#define LEAK_MAX 4u

// Adds one element: Oklab colour weighted by its light, and its coverage.
inline void flare_add(thread float3 &lab, thread float &total, thread float &clear, float3 colour, float w) {
    w = saturate(w);
    lab += w * colour;
    total += w;
    clear *= 1.0f - w;
}

kernel void layer_flare(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant FlareParams &m [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 p = frame_pos(gid, u.size);
    uint s = hmix(u.seed);
    uint count = max(m.colorsCount, 1u);
    float a = 2.0f * M_PI_F * u.phase;
    float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));
    float intensity = max(m.intensity, 0.0f);

    float3 lab = 0.0f;
    float total = 0.0f;
    float clear = 1.0f;

    if (m.look == 0u) {
        // The source wanders around its place and breathes.
        float2 wander = float2(noise4(float4(1.3f, 0.0f, circle), u.seed + 5u),
                               noise4(float4(4.1f, 0.0f, circle), u.seed + 9u));
        float2 source = setting_pos(m.x, m.y, u.size) + 2.0f * m.drift * wander;
        float breathe = 1.0f + 0.3f * noise4(float4(7.7f, 0.0f, circle), u.seed + 13u);
        float light = intensity * breathe;

        float2 d = p - source;
        float r2 = dot(d, d);
        float glow = exp(-r2 / 0.0015f) + 0.35f * exp(-r2 / 0.03f);
        float ring = 0.1f * exp(-pow((sqrt(r2) - 0.22f) / 0.015f, 2.0f));
        float streak = saturate(m.streak) * 0.7f * exp(-abs(d.y) / 0.004f - abs(d.x) / 0.5f);
        flare_add(lab, total, clear, m.colors[0].xyz, light * (glow + ring + streak));

        // Ghosts on the line from the source through the middle of the frame:
        // t = 1 is the middle, t = 2 the source's mirror image.
        uint n = min(m.ghosts, FLARE_MAX_GHOSTS);
        for (uint k = 0; k < n; k++) {
            uint h = hash2(s, k + 1u);
            float t = mix(0.35f, 2.3f, hunit(hash2(h, 1u)));
            float2 g = source * (1.0f - t);
            float r = mix(0.015f, 0.11f, hunit(hash2(h, 2u)));
            float dist = length(p - g) / r;
            // A soft disc, a little brighter at its rim.
            float disc = (1.0f - smoothstep(0.75f, 1.0f, dist)) * (0.7f + 0.3f * smoothstep(0.5f, 0.95f, dist));
            float bright = mix(0.12f, 0.35f, hunit(hash2(h, 3u)));
            uint ci = count > 1u ? 1u + k % (count - 1u) : 0u;
            flare_add(lab, total, clear, m.colors[ci].xyz, light * bright * disc);
        }
    } else {
        // Large glows coming in from the sides of the frame, alternating
        // left and right (the seed picks which side is first), each within
        // 40° of the horizontal and a little way outside the edge.
        float aspect = u.size.x / u.size.y;
        uint n = clamp(m.count, 1u, LEAK_MAX);
        uint firstSide = hash2(s, 1u) & 1u;
        for (uint k = 0; k < n; k++) {
            uint h = hash2(s, k + 10u);
            float side = float((k + firstSide) & 1u) * M_PI_F;
            float theta = side + (hunit(hash2(h, 1u)) - 0.5f) * (80.0f * M_PI_F / 180.0f);
            float2 edge = float2(precise::cos(theta) * (0.5f * aspect + 0.15f), precise::sin(theta) * 0.65f);
            float kk = float(k) * 5.17f;
            float2 wander = float2(noise4(float4(kk, 2.0f, circle), u.seed + 21u),
                                   noise4(float4(kk, 6.0f, circle), u.seed + 33u));
            float2 c = edge + 2.0f * m.drift * wander;
            float breathe = 1.0f + 0.35f * noise4(float4(kk, 9.0f, circle), u.seed + 47u);
            float r = max(m.size, 0.05f) * (0.8f + 0.4f * hunit(hash2(h, 2u)));
            float t = length(p - c) / r;
            float w = intensity * breathe * exp(-2.5f * t * t);
            // Each glow takes a colour of the palette in turn, shading to the
            // first (the hottest) in its middle.
            float3 colour = mix(m.colors[k % count].xyz, m.colors[0].xyz, exp(-4.0f * t * t));
            flare_add(lab, total, clear, colour, w);
        }
    }

    float3 c = total > 1e-6f ? oklab_to_srgb(lab / total) : float3(0.0f);
    composite(src, dst, gid, u, c, 1.0f - clear);
}
