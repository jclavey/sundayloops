#include "Layer.h"

// Settings: LoopCore/LayerTypes/Mesh.swift
struct MeshParams {
    float4 colors[5];   // Oklab
    uint colorsCount;
    uint points;        // 3...12
    float softness;
    float drift;        // frame heights
    float wanderRadius; // wander circle radius in noise units
};

#define MESH_MAX_POINTS 12

// Each point sits at a seeded spot in a rectangle a little larger than the
// frame and wanders around it on a closed noise path. Pixel colour is the
// Gaussian-weighted mix of the points' colours, in Oklab.
//
// The points are worked out once per threadgroup (one thread each), then
// shared: it's the same for every pixel and would otherwise dominate the cost.
kernel void layer_mesh(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant LayerUniforms &u [[buffer(0)]],
                       constant MeshParams &m [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]],
                       uint tid [[thread_index_in_threadgroup]]) {
    threadgroup float2 pts[MESH_MAX_POINTS];
    uint n = clamp(m.points, 3u, uint(MESH_MAX_POINTS));
    float aspect = u.size.x / u.size.y;
    float2 half_extent = float2(aspect * 0.5f + 0.1f, 0.6f);

    if (tid < n) {
        // R2 low-discrepancy sequence from a seeded start: even coverage
        // for any count, different for each seed.
        uint s = hmix(u.seed);
        float2 start = float2(hunit(hash2(s, 1u)), hunit(hash2(s, 2u)));
        float2 r2 = fract(start + float(tid + 1) * float2(0.7548776662f, 0.5698402910f));
        float2 base = (r2 * 2.0f - 1.0f) * half_extent;

        float a = 2.0f * M_PI_F * u.phase;
        float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));
        float k = float(tid) * 7.31f;
        float dx = noise4(float4(k, 0.0f, circle), u.seed + 11u);
        float dy = noise4(float4(k, 3.7f, circle), u.seed + 23u);
        pts[tid] = base + m.drift * 2.0f * float2(dx, dy);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    LAYER_GUARD;

    float2 p = frame_pos(gid, u.size);
    // Spacing between points if they were evenly spread.
    float spacing = sqrt(4.0f * half_extent.x * half_extent.y / float(n));
    float inv = 1.0f / (2.0f * pow(m.softness * spacing, 2.0f));

    float d2[MESH_MAX_POINTS];
    float nearest = 1e9f;
    for (uint i = 0; i < n; i++) {
        float2 d = p - pts[i];
        d2[i] = dot(d, d);
        nearest = min(nearest, d2[i]);
    }
    uint count = max(m.colorsCount, 1u);
    uint s = hmix(u.seed ^ 0x9e3779b9u);
    uint offset = s % count;
    float3 lab = 0.0f;
    float wsum = 0.0f;
    for (uint i = 0; i < n; i++) {
        // Relative to the nearest point, so weights never all underflow.
        float w = exp(-(d2[i] - nearest) * inv);
        // The first points take each colour once, so every colour shows; the
        // rest are hashed. (Cycling colours in order would line same-coloured
        // points up in columns: R2's x-step times a small count is nearly whole.)
        uint ci = i < count ? (i + offset) % count : hash2(s, i) % count;
        lab += w * m.colors[ci].xyz;
        wsum += w;
    }
    composite(src, dst, gid, u, oklab_to_srgb(lab / wsum), 1.0f);
}
