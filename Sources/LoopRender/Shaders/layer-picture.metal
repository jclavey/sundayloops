#include "Layer.h"

// Settings: LoopCore/LayerTypes/Picture.swift
struct PictureParams {
    uint fit;           // 0 placed, 1 fill frame
    float x;            // centre, 0..1 across from the left
    float y;            // centre, 0..1 up from the bottom
    float size;         // height, frame heights
    float rotation;     // degrees, anticlockwise
    uint treatment;     // 0 original, 1 one colour
    float4 color[1];    // Oklab
    uint movement;      // 0 bob, 1 drift, 2 pulse, 3 rock, 4 breathe
    float amount;       // 0..1
    float loopCycles;   // whole movement cycles per loop, signed
};

// The image keeps its transparency: textures are premultiplied, so the
// colour is divided by alpha before compositing, and the layer's blend mode
// and opacity act only where the image is. Every pixel is a pure function
// of the phase.
kernel void layer_picture(texture2d<float, access::read> src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          constant LayerUniforms &u [[buffer(0)]],
                          constant PictureParams &m [[buffer(1)]],
                          texture2d<float, access::sample> image [[texture(2)]],
                          uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    // Placed: outside the image is transparent, and linear filtering against
    // that border smooths the image's edges, rotated or not. Filling the
    // frame: edges clamp, so the frame's own edge never blends towards
    // transparent (a small image magnified would fade over several pixels).
    constexpr sampler placed(filter::linear, mip_filter::linear, address::clamp_to_zero);
    constexpr sampler filling(filter::linear, mip_filter::linear, address::clamp_to_edge);

    float2 p = frame_pos(gid, u.size);
    float aspect = u.size.x / u.size.y;
    float2 tex_size = float2(image.get_width(), image.get_height());
    float image_aspect = tex_size.x / tex_size.y;

    // One cycle of movement. The fraction of a cycle is taken first, so
    // phase 1 is exactly phase 0. Every movement starts at its fastest
    // (the sine's zero), so the loop point is never at a turning point,
    // where motion pauses and the join check can't see a jump.
    bool moving = m.loopCycles != 0.0f;
    float amount = moving ? saturate(m.amount) : 0.0f;
    float a = 2.0f * M_PI_F * fract(m.loopCycles * u.phase);
    float wave = precise::sin(a);
    float shift = 0.05f * amount;                                   // bob and drift, frame heights
    float2 offset = m.movement == 0 ? float2(0.0f, shift * wave)
                  : m.movement == 1 ? shift * float2(precise::cos(a), wave)
                  : float2(0.0f);
    // Pulse only grows, so filling the frame never shows a gap.
    float grow = m.movement == 2 ? 1.0f + 0.08f * amount * (0.5f + 0.5f * wave) : 1.0f;
    float maxTilt = m.movement == 3 ? 6.0f * amount * (M_PI_F / 180.0f) : 0.0f;
    float tilt = maxTilt * wave;
    // Breathe fades the picture down and back up, never past full.
    float glow = m.movement == 4 ? 1.0f - 0.7f * amount * (0.5f + 0.5f * wave) : 1.0f;

    float2 centre;
    float height, angle;
    if (m.fit == 1) {
        // Covers the frame even at the furthest shift and tilt.
        float maxShift = m.movement <= 1 ? shift : 0.0f;
        float ex = 0.5f * aspect * precise::cos(maxTilt) + 0.5f * precise::sin(maxTilt) + maxShift;
        float ey = 0.5f * aspect * precise::sin(maxTilt) + 0.5f * precise::cos(maxTilt) + maxShift;
        height = max(2.0f * ex / image_aspect, 2.0f * ey);
        centre = 0.0f;
        angle = tilt;
    } else {
        height = max(m.size, 1e-3f);
        centre = setting_pos(m.x, m.y, u.size);
        angle = m.rotation * (M_PI_F / 180.0f) + tilt;
    }
    height *= grow;

    // Into the image's own frame: unrotate, then scale to 0..1.
    float2 d = p - centre - offset;
    float ca = precise::cos(angle), sa = precise::sin(angle);
    float2 q = float2(ca * d.x + sa * d.y, -sa * d.x + ca * d.y) / height;
    float2 uv = float2(q.x / image_aspect + 0.5f, 0.5f - q.y);

    // Texels per output pixel picks the mip level, so a large image drawn
    // small doesn't shimmer as it moves.
    float lod = log2(max(tex_size.y / (height * u.size.y), 1.0f));
    float4 s = m.fit == 1 ? image.sample(filling, uv, level(lod)) : image.sample(placed, uv, level(lod));
    if (s.a <= 0.0f) {
        composite(src, dst, gid, u, float3(0.0f), 0.0f);
        return;
    }
    // Unpremultiplied by the image's own alpha; breathing then fades the coverage.
    float3 c = m.treatment == 1 ? oklab_to_srgb(m.color[0].xyz) : s.rgb / s.a;
    composite(src, dst, gid, u, c, s.a * glow);
}
