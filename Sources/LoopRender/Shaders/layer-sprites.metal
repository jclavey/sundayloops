#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Sprites.swift
struct SpritesParams {
    uint coloring;      // 0 own colours, 1 tinted
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // half the longest side, frame heights
    float sizeVariety;
    float turn;         // 0..1: random starting angle, up to all the way round
    float spin;         // turns a minute
    float depth;
    float angle;        // direction of travel, degrees
    float sway;         // frame heights
    float twinkle;      // shimmer
    float lifetime;     // seconds
    float loopCycles;   // whole frame heights per loop, signed
};

// One sprite: the image in a square two radii across (its longest side
// fits), turned and spinning. Spin is whole turns per loop, so it closes.
struct Sprite {
    texture2d<float, access::sample> image;
    uint tinted;
    float turn;
    float spin;         // turns a minute
    float phase;        // wrapped, 0..1
    float duration;
    float pixelsPerHeight;
};

// Sprites have their own colours: the image's, or the image times the
// layer's colour picked for this particle. Coverage is the image's alpha.
inline float4 particle_shade(thread const Sprite &s, thread const Particle &q, float3 lab) {
    constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_zero);
    float a = (2.0f * hunit(hash2(q.hash, 13u)) - 1.0f) * M_PI_F * saturate(s.turn);
    if (s.spin > 0.0f) {
        float rate = s.spin * (0.6f + 0.8f * hunit(hash2(q.hash, 14u)));
        float turns = max(1.0f, rint(rate * s.duration / 60.0f));
        float way = (hash2(q.hash, 15u) & 1u) ? 1.0f : -1.0f;
        a += 2.0f * M_PI_F * way * fract(turns * s.phase);
    }
    float ca = precise::cos(a), sa = precise::sin(a);
    float2 local = float2(ca * q.d.x + sa * q.d.y, -sa * q.d.x + ca * q.d.y) / (2.0f * q.radius);   // -0.5..0.5

    float2 tex_size = float2(s.image.get_width(), s.image.get_height());
    float aspect = tex_size.x / tex_size.y;
    float2 uv = aspect >= 1.0f ? float2(local.x + 0.5f, 0.5f - local.y * aspect)
                               : float2(local.x / aspect + 0.5f, 0.5f - local.y);
    float lod = log2(max(max(tex_size.x, tex_size.y) / (2.0f * q.radius * s.pixelsPerHeight), 1.0f));
    float4 c = s.image.sample(smp, uv, level(lod));
    if (c.a <= 0.0f) return float4(lab, 0.0f);
    float3 rgb = c.rgb / c.a;
    if (s.tinted) rgb *= oklab_to_srgb(lab);
    return float4(srgb_to_oklab(rgb), c.a);
}

kernel void layer_sprites(texture2d<float, access::read> src [[texture(0)]],
                          texture2d<float, access::write> dst [[texture(1)]],
                          constant LayerUniforms &u [[buffer(0)]],
                          constant SpritesParams &m [[buffer(1)]],
                          texture2d<float, access::sample> sprite [[texture(2)]],
                          uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    ParticleField f;
    f.density = m.density;
    f.size = m.size;
    f.sizeVariety = m.sizeVariety;
    f.depth = m.depth;
    f.planes = 3;
    f.angle = m.angle;
    f.loopCycles = m.loopCycles;
    f.cycle = 1.0f;          // the declaration's perCycle
    f.life = max(m.lifetime, 0.1f);
    f.fade = 0.2f;
    f.drift = 0.0f;
    f.sway = m.sway;
    f.swayRate = 0.15f;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.3f;
    f.reach = 1.42f;         // a turned square's corners reach √2 radii
    Sprite shape = { sprite, m.coloring, m.turn, max(m.spin, 0.0f), fract(u.phase), u.duration, u.size.y };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
