#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Dust.swift
struct DustParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // radius, frame heights
    float sizeVariety;
    float blur;         // 0..1, how out of focus the nearest motes are
    float depth;
    float angle;        // direction of travel, degrees
    float sway;         // frame heights
    float twinkle;      // shimmer
    float lifetime;     // seconds
    float speed;        // frame heights per second while alive
};

// A soft point. Near motes are spread out of focus: wider and fainter, so
// they keep about the same total light.
struct Mote {
    float blur;
    float coverage(thread const Particle &q) const {
        float spread = 1.0f + 1.5f * blur * q.z * q.z;
        float r = q.radius * spread;
        float d2 = dot(q.d, q.d) / (r * r);
        return exp(-2.0f * d2) * saturate(1.0f - d2 / 4.0f) / sqrt(spread);
    }
};

kernel void layer_dust(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant LayerUniforms &u [[buffer(0)]],
                       constant DustParams &m [[buffer(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    LAYER_GUARD;
    ParticleField f;
    f.density = m.density;
    f.size = m.size;
    f.sizeVariety = m.sizeVariety;
    f.depth = m.depth;
    f.planes = 3;
    f.angle = m.angle;
    f.loopCycles = 0.0f;
    f.cycle = 0.0f;
    f.life = max(m.lifetime, 0.1f);
    f.fade = 0.35f;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.15f;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.5f;
    f.reach = 2.0f * (1.0f + 1.5f * saturate(m.blur));   // the blurred mote's extent, in radii
    Mote shape = { saturate(m.blur) };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
