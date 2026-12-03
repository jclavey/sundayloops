#include "Layer.h"

// Settings: LoopCore/LayerTypes/Fog.swift
struct FogParams {
    float4 colors[1];   // Oklab
    float density;
    float scale;        // features per frame height
    float height;       // reach up the frame, 0 bottom to 1 top
    float loopCycles;   // whole cycles per loop, signed
};

// One cycle in the declaration's speed units: 4 frame heights.
#define FOG_CYCLE 4.0f

/// 4D gradient noise (as `noise4`) whose lattice repeats every `period`
/// cells in x, so the pattern tiles sideways.
inline float noise4_tiled_x(float4 p, uint seed, int period) {
    float4 i = floor(p);
    float4 f = p - i;
    int4 c = int4(i);
    float4 u = fade4(f);
    uint s = hmix(seed);
    int x0 = ((c.x % period) + period) % period;
    int x1 = (x0 + 1) % period;

    float zw[4];
    for (uint corner = 0; corner < 4; corner++) {
        uint dz = corner & 1u, dw = corner >> 1;
        uint hzw = hash2(s ^ as_type<uint>(c.z + int(dz)), as_type<uint>(c.w + int(dw)));
        float4 fo = f - float4(0, 0, float(dz), float(dw));
        float h00 = grad4(hash3(hzw, as_type<uint>(x0), as_type<uint>(c.y)),     fo - float4(0, 0, 0, 0));
        float h10 = grad4(hash3(hzw, as_type<uint>(x1), as_type<uint>(c.y)),     fo - float4(1, 0, 0, 0));
        float h01 = grad4(hash3(hzw, as_type<uint>(x0), as_type<uint>(c.y + 1)), fo - float4(0, 1, 0, 0));
        float h11 = grad4(hash3(hzw, as_type<uint>(x1), as_type<uint>(c.y + 1)), fo - float4(1, 1, 0, 0));
        zw[corner] = mix(mix(h00, h10, u.x), mix(h01, h11, u.x), u.y);
    }
    return mix(mix(zw[0], zw[1], u.z), mix(zw[2], zw[3], u.z), u.w) * 0.5f;
}

// The fog is fractal noise stretched sideways, tiling every 4 frame heights
// across. Each cycle it scrolls one tile across and goes once round a small
// circle in z and w, so it changes shape as it drifts and both close at the
// loop point. Every octave doubles the cells per tile, so it tiles too.
kernel void layer_fog(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      constant LayerUniforms &u [[buffer(0)]],
                      constant FogParams &m [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 p = frame_pos(gid, u.size);

    // Whole cells per tile across (stretched 2:1 sideways), and the scale that gives.
    int cells = max(int(round(FOG_CYCLE * m.scale * 0.5f)), 1);
    float sx = float(cells) / FOG_CYCLE;
    float sy = max(m.scale, 0.1f);

    // Only the fraction of a cycle matters; taking it first makes phase 1
    // exactly phase 0 (a whole number of cycles), with no rounding.
    float turn = fract(m.loopCycles * u.phase);
    float a = 2.0f * M_PI_F * turn;
    float2 circle = 0.4f * float2(precise::cos(a), precise::sin(a));
    // A seeded start so different seeds don't share a tile edge.
    float x = (p.x - FOG_CYCLE * turn) * sx + float(cells) * hunit(hmix(u.seed));
    float4 q = float4(x, p.y * sy, circle);

    float sum = 0.0f, amp = 0.5f, norm = 0.0f;
    int period = cells;
    for (uint o = 0; o < 4; o++) {
        sum += amp * noise4_tiled_x(q, u.seed + o * 1013u, period);
        norm += amp;
        // Doubling keeps whole cells per tile (and doubles the scroll, so it
        // still moves whole tiles per loop). A shift doesn't affect tiling.
        q = q * 2.0f + float4(float(3 * period), -9.1f, 0.0f, 0.0f);
        period *= 2;
        amp *= 0.5f;
    }
    float f = sum / norm;   // roughly -0.5..0.5

    // Thickest at the bottom, thinning out towards `height`.
    float from_bottom = p.y + 0.5f;
    float h = max(m.height, 0.05f);
    float layer = 1.0f - smoothstep(0.2f * h, h, from_bottom);
    float thick = saturate(0.45f + 1.6f * f + 0.3f * (layer - 0.5f));
    float alpha = saturate(m.density) * layer * smoothstep(0.0f, 1.0f, thick);

    composite(src, dst, gid, u, oklab_to_srgb(m.colors[0].xyz), alpha);
}
