#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Snow.swift
struct SnowParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // radius, frame heights
    float sizeVariety;
    float softness;
    float depth;
    float angle;        // direction of travel, degrees
    float sway;         // frame heights
    float loopCycles;   // whole frame heights per loop, signed
};

struct SnowFlake {
    float softness;
    float coverage(thread const Particle &q) const {
        float d = length(q.d);
        // Near flakes are a little softer, as if slightly out of focus.
        float soft = saturate(softness * mix(0.8f, 1.0f, q.z));
        return 1.0f - smoothstep(q.radius * (1.0f - soft), q.radius, d);
    }
};

kernel void layer_snow(texture2d<float, access::read> src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant LayerUniforms &u [[buffer(0)]],
                       constant SnowParams &m [[buffer(1)]],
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
    f.life = 10.0f;          // hides the repeat of a short fall
    f.fade = 0.2f;
    f.drift = 0.0f;
    f.sway = m.sway;
    f.swayRate = 0.2f;
    f.twinkle = 0.0f;
    f.twinkleRate = 0.0f;
    f.reach = 1.0f;
    SnowFlake shape = { m.softness };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
