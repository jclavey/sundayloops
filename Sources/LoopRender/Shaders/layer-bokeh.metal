#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Bokeh.swift
struct BokehParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // radius, frame heights
    float sizeVariety;
    uint shape;         // 0 circle, 1 hexagon
    float edge;         // 0..1, brightness of the rim
    float softness;     // soft edge width, fraction of the radius
    float depth;
    float angle;        // direction of travel, degrees
    float sway;         // frame heights
    float twinkle;      // shimmer
    float lifetime;     // seconds
    float speed;        // frame heights per second while alive
};

struct BokehDisc {
    uint hexagon;
    float edge;
    float softness;
    float coverage(thread const Particle &q) const {
        // Distance as a fraction of the radius: round, or a flat-sided
        // hexagon (every disc turned the same way, as with a real aperture).
        float2 a = abs(q.d) / q.radius;
        float d = hexagon ? max(dot(a, float2(0.8660254f, 0.5f)), a.y) / 0.9f : length(a);
        // Near discs are a little softer.
        float soft = clamp(softness * (0.7f + 0.6f * q.z), 0.02f, 1.0f);
        float inside = 1.0f - smoothstep(1.0f - soft, 1.0f, d);
        float rim = pow(saturate(d / (1.0f - 0.5f * soft)), 8.0f);
        return inside * (mix(0.8f, 0.55f, edge) + 0.6f * edge * rim);
    }
};

kernel void layer_bokeh(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant BokehParams &m [[buffer(1)]],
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
    f.fade = 0.4f;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.1f;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.3f;
    f.reach = 1.12f;   // a hexagon's corners reach 1/0.9 of the radius
    BokehDisc shape = { m.shape, saturate(m.edge), m.softness };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
