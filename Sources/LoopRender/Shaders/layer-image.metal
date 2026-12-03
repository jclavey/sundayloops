#include "Layer.h"

// Settings: LoopCore/LayerTypes/Image.swift
struct ImageParams {
    float blur;         // 0..1 of 4% of the frame height
    float darken;
    uint treatment;     // 0 original, 1 tint, 2 duotone
    float4 tint[1];     // Oklab
    float4 duotone[2];  // Oklab: shadows, highlights
    float amount;
    float pan;          // orbit radius, frame heights
    float zoom;         // extra zoom at the far point of each cycle
    float loopCycles;   // whole pan-and-zoom cycles per loop, signed
};

// The image covers the frame, with enough margin that panning and zooming
// never show an edge. Every pixel is a pure function of the phase.
kernel void layer_image(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant ImageParams &m [[buffer(1)]],
                        texture2d<float, access::sample> image [[texture(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float2 p = frame_pos(gid, u.size);
    float aspect = u.size.x / u.size.y;
    float2 tex_size = float2(image.get_width(), image.get_height());
    float image_aspect = tex_size.x / tex_size.y;

    // One cycle: the view circles once and zooms in and back out.
    bool moving = m.loopCycles != 0.0f;
    float pan = moving ? m.pan : 0.0f;
    float start = 2.0f * M_PI_F * hunit(hmix(u.seed));
    float a = start + 2.0f * M_PI_F * m.loopCycles * u.phase;
    float2 offset = pan * float2(precise::cos(a), precise::sin(a));
    // Zoom is a quarter cycle on, so the loop point is mid-zoom, never at a
    // turning point (where motion pauses and the join check can't see a jump).
    float zoom = moving ? 1.0f + m.zoom * (0.5f + 0.5f * precise::sin(a - start)) : 1.0f;

    // Image height in frame heights: covers the frame plus the pan margin.
    float scale = max((aspect + 2.0f * pan) / image_aspect, 1.0f + 2.0f * pan) * zoom;
    float2 q = (p - offset) / scale;
    float2 uv = float2(q.x / image_aspect + 0.5f, 0.5f - q.y);

    // Texels per output pixel picks the mip level, so large images don't
    // shimmer while panning. Blur samples a ring of taps from a coarser level.
    float texels_per_pixel = tex_size.y / (scale * u.size.y);
    float lod = log2(max(texels_per_pixel, 1.0f));
    float blur_uv = m.blur * 0.04f / scale;              // radius in uv (heights)
    float blur_texels = blur_uv * tex_size.y;
    float3 c;
    if (blur_texels > 1.0f) {
        // 24 taps on a Vogel spiral, weighted towards the middle, from a mip
        // level a few times finer than the radius so the mip blocks don't show.
        float blur_lod = max(lod, log2(blur_texels) - 3.0f);
        c = 0.0f;
        float wsum = 0.0f;
        for (uint i = 0; i < 24; i++) {
            float r = sqrt((float(i) + 0.5f) / 24.0f);
            float ang = float(i) * 2.39996323f;
            float2 o = r * blur_uv * float2(precise::cos(ang) / image_aspect, precise::sin(ang));
            float w = exp(-2.0f * r * r);
            c += w * image.sample(smp, uv + o, level(blur_lod)).rgb;
            wsum += w;
        }
        c /= wsum;
    } else {
        c = image.sample(smp, uv, level(lod)).rgb;
    }

    if (m.treatment != 0) {
        float3 lab = srgb_to_oklab(c);
        float3 treated = m.treatment == 1
            ? oklab_to_srgb(float3(lab.x, m.tint[0].yz))
            : oklab_to_srgb(mix(m.duotone[0].xyz, m.duotone[1].xyz, saturate(lab.x)));
        c = mix(c, treated, saturate(m.amount));
    }
    c *= 1.0f - saturate(m.darken);
    composite(src, dst, gid, u, c, 1.0f);
}
