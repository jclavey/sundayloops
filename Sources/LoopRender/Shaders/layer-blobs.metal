#include "Layer.h"

// Settings: LoopCore/LayerTypes/Blobs.swift
struct BlobsParams {
    float4 colors[5];   // Oklab
    uint colorsCount;
    uint count;         // 1...12
    float size;         // radius, frame heights
    float softness;
    float drift;        // frame heights
    float wanderRadius; // wander circle radius in noise units
};

#define BLOBS_MAX 12

// Each blob sits at a seeded spot and wanders around it on a closed noise
// path, swelling and shrinking a little on another. Blob positions are
// worked out once per threadgroup (one thread each), as in the mesh gradient.
kernel void layer_blobs(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant BlobsParams &m [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]],
                        uint tid [[thread_index_in_threadgroup]]) {
    threadgroup float3 blobs[BLOBS_MAX];   // centre, radius
    uint n = clamp(m.count, 1u, uint(BLOBS_MAX));
    float aspect = u.size.x / u.size.y;
    float2 half_extent = float2(aspect * 0.5f, 0.5f);

    if (tid < n) {
        // R2 low-discrepancy sequence from a seeded start: even coverage for
        // any count, different for each seed.
        uint s = hmix(u.seed);
        float2 start = float2(hunit(hash2(s, 1u)), hunit(hash2(s, 2u)));
        float2 r2 = fract(start + float(tid + 1) * float2(0.7548776662f, 0.5698402910f));
        float2 base = (r2 * 2.0f - 1.0f) * half_extent * 0.9f;

        float a = 2.0f * M_PI_F * u.phase;
        float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));
        float k = float(tid) * 7.31f;
        float dx = noise4(float4(k, 0.0f, circle), u.seed + 11u);
        float dy = noise4(float4(k, 3.7f, circle), u.seed + 23u);
        float ds = noise4(float4(k, 8.2f, circle), u.seed + 37u);
        // Sizes vary by seed (0.7 to 1.3×) and breathe by about ±25%.
        float r = m.size * (0.7f + 0.6f * hunit(hash2(s, tid + 100u))) * (1.0f + 0.5f * ds);
        blobs[tid] = float3(base + m.drift * 2.0f * float2(dx, dy), max(r, 1e-3f));
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    LAYER_GUARD;

    float2 p = frame_pos(gid, u.size);
    float soft = clamp(m.softness, 0.05f, 1.0f);
    uint count = max(m.colorsCount, 1u);
    uint s = hmix(u.seed ^ 0x9e3779b9u);
    uint offset = s % count;

    float3 lab = 0.0f;
    float wsum = 0.0f;
    float clear = 1.0f;   // product of (1 - coverage)
    for (uint i = 0; i < n; i++) {
        float t = length(p - blobs[i].xy) / blobs[i].z;
        float a = smoothstep(1.0f, 1.0f - soft, t);
        // The first blobs take each colour once; the rest are hashed.
        uint ci = i < count ? (i + offset) % count : hash2(s, i) % count;
        lab += a * m.colors[ci].xyz;
        wsum += a;
        clear *= 1.0f - a;
    }
    float alpha = 1.0f - clear;
    float3 c = wsum > 1e-6f ? oklab_to_srgb(lab / wsum) : float3(0.0f);
    composite(src, dst, gid, u, c, alpha);
}
