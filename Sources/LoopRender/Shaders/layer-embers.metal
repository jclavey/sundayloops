#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Embers.swift
struct EmbersParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // radius of the hot core, frame heights
    float sizeVariety;
    float glow;
    float depth;
    float angle;        // direction of travel, degrees
    float sway;         // frame heights
    float twinkle;      // flicker
    float lifetime;     // seconds
    float speed;        // frame heights per second while alive
};

// A hot core with a glow four times its radius.
struct Ember {
    float glow;
    float coverage(thread const Particle &q) const {
        float d2 = dot(q.d, q.d) / (q.radius * q.radius);
        float core = exp(-d2);
        float halo = glow * 0.35f * exp(-d2 / 6.0f);
        // Fades out to nothing at the reach (4 radii).
        return (core + halo) * saturate(1.0f - d2 / 16.0f);
    }
};

kernel void layer_embers(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant LayerUniforms &u [[buffer(0)]],
                         constant EmbersParams &m [[buffer(1)]],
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
    f.fade = 0.3f;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.3f;
    f.twinkle = m.twinkle;
    f.twinkleRate = 1.5f;
    f.reach = 4.0f;
    Ember shape = { m.glow };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
