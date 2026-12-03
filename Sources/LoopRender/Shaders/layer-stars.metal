#include "Layer.h"
#include "Particles.h"

// Settings: LoopCore/LayerTypes/Stars.swift
struct StarsParams {
    float4 colors[4];   // Oklab
    uint colorsCount;
    float density;      // per square frame height
    float size;         // radius, frame heights
    float sizeVariety;
    float glint;        // 0..1
    float depth;
    float angle;        // direction of travel, degrees
    float twinkle;
    float loopCycles;   // whole frame heights per loop, signed
};

// Glint arms reach this many radii.
#define STAR_GLINT_REACH 10.0f

// A point of light, of its own brightness; about one in five of them has a
// cross of thin arms, by `glint`.
struct Star {
    float glint;
    float coverage(thread const Particle &q) const {
        float2 a = abs(q.d) / q.radius;
        float bright = 0.35f + 0.65f * hunit(hash2(q.hash, 11u));
        float core = exp(-2.0f * dot(a, a));
        float arms = 0.0f;
        if (glint > 0.0f && hunit(hash2(q.hash, 12u)) > 0.8f) {
            // Thin arms along x and y, fading out along their length.
            arms = exp(-4.0f * a.y - a.x / 3.0f) + exp(-4.0f * a.x - a.y / 3.0f);
            arms *= glint * saturate(1.0f - max(a.x, a.y) / STAR_GLINT_REACH);
        }
        return bright * (core + 0.7f * arms);
    }
};

kernel void layer_stars(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant LayerUniforms &u [[buffer(0)]],
                        constant StarsParams &m [[buffer(1)]],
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
    f.life = 20.0f;          // hides the repeat of a short drift
    f.fade = 0.3f;
    f.drift = 0.0f;
    f.sway = 0.0f;
    f.swayRate = 0.0f;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.8f;
    f.reach = m.glint > 0.0f ? STAR_GLINT_REACH : 2.0f;
    Star shape = { saturate(m.glint) };
    float4 c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration, shape);
    composite(src, dst, gid, u, c.rgb, c.a);
}
