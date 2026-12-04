#include "Layer.h"

// Settings: LoopCore/LayerTypes/Morph.swift
struct MorphParams {
    uint source;        // 0 colours, 1 image
    float4 colors[4];   // Oklab
    uint colorsCount;
    float scale;
    float warp;
    float contrast;
    float wanderRadius; // wander circle radius in noise units
};

// Image source: how far one unit of warp moves the image, in frame heights.
constant float kImageShiftPerWarp = 0.06f;

kernel void layer_morph(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant MorphParams &m [[buffer(1)]],
                        texture2d<float, access::sample> image [[texture(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    float2 fp = frame_pos(gid, u.size);
    float2 p = fp * m.scale;

    // Wander: every lookup uses the same closed circle in z and w. The
    // fraction is taken first, so phase 1 is exactly phase 0: an image's
    // sharp edges show differences in the noise too small to see in colour.
    float a = 2.0f * M_PI_F * fract(u.phase);
    float2 circle = m.wanderRadius * float2(precise::cos(a), precise::sin(a));

    float qx = fbm4(float4(p, circle), u.seed);
    float qy = fbm4(float4(p + float2(5.2f, 1.3f), circle), u.seed + 101u);

    if (m.source == 1) {
        // The image covers the frame with a margin of the largest shift, so
        // the warp never pulls in an edge. The shift is bounded smoothly
        // (x / sqrt(1 + x²) stays inside ±1), so the margin always holds.
        float maxShift = kImageShiftPerWarp * max(m.warp, 0.0f);
        float2 w = 2.0f * float2(qx, qy);
        float2 shift = maxShift * w * rsqrt(1.0f + w * w);

        float aspect = u.size.x / u.size.y;
        float2 tex_size = float2(image.get_width(), image.get_height());
        float image_aspect = tex_size.x / tex_size.y;
        float height = max((aspect + 2.0f * maxShift) / image_aspect, 1.0f + 2.0f * maxShift);
        float2 q = (fp + shift) / height;
        float2 uv = float2(q.x / image_aspect + 0.5f, 0.5f - q.y);

        constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float lod = log2(max(tex_size.y / (height * u.size.y), 1.0f));
        float4 s = image.sample(smp, uv, level(lod));
        // Textures are premultiplied: keep the image's transparency.
        float alpha = s.a;
        float3 c = alpha > 0.0f ? s.rgb / alpha : float3(0.0f);
        composite(src, dst, gid, u, c, alpha);
        return;
    }

    float v = fbm4(float4(p + m.warp * float2(qx, qy) * 2.0f, circle), u.seed + 202u);
    float t = 0.5f + v * 1.6f * m.contrast;
    float3 c = oklab_to_srgb(palette_oklab(m.colors, m.colorsCount, t));
    composite(src, dst, gid, u, c, 1.0f);
}
