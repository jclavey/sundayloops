// The particle core, shared by every particle layer type. Particles are
// stateless: each one's position, size, colour and brightness are a pure
// function of the settings, the seed and the phase, so a pixel finds the
// particles near it by looking in a few grid cells.
//
// A particle kernel fills a `ParticleField` from its settings (and constants
// of its own), defines a shape (a struct with
// `float coverage(thread const Particle &q) const`, 0..1), and calls
// `particles(...)`, which returns the colour and coverage to composite.
// Particles take their colours from the layer's colours, unless the type
// overloads `particle_shade` for its shape (see below).
//
// How it loops:
// - **Depth.** Particles sit on 1-4 depth planes. Far planes are smaller,
//   slower and dimmer, by `depth`.
// - **Flow** (`loopCycles` ≠ 0). Each plane travels along `angle` and wraps.
//   Its grid is stretched along the travel by the plane's speed factor (and
//   squeezed across, so cells keep their area), so every plane moves exactly
//   one tile per loop: the tile is the whole loop's travel,
//   |loopCycles| × `cycle`. A slow field in a short loop therefore repeats
//   within the frame; giving it lifetimes hides that (see below).
// - **Lifetimes** (`life` > 0). Each particle lives a whole number of
//   lifetimes per loop, 0.75 to 1.25 × `life` seconds, from a staggered
//   start; it fades in and out, and each life puts it somewhere new in its
//   cell. With flow, a life's place also depends on which repeat of the tile
//   the cell is in, so repeats don't show the same particles.
// - **Drift** (`drift` > 0, with lifetimes). Particles move along `angle`
//   while they live, `drift` frame heights per second at the nearest plane.
// - **Sway** and **twinkle** run a whole number of cycles per loop, at
//   about `swayRate` and `twinkleRate` per second, varying per particle.
//
// The phase is wrapped first, so phase 1 computes exactly what phase 0 does.
#pragma once
#include "Common.h"

#define PARTICLE_MAX_PLANES 4u
#define PARTICLE_MAX_SLOTS 4u

struct ParticleField {
    float density;      // particles per square frame height, all planes together
    float size;         // average radius at the nearest plane, frame heights
    float sizeVariety;  // 0..1
    float depth;        // 0..1: how much smaller, slower and dimmer far planes are
    uint planes;        // depth planes, 1..4
    float angle;        // direction of travel, degrees
    float loopCycles;   // flow: whole cycles per loop, signed; 0 for none
    float cycle;        // flow: one cycle's distance, frame heights
    float life;         // lifetime in seconds; 0 lives for ever
    float fade;         // fraction of a life spent fading in, and again fading out (≤ 0.5)
    float drift;        // frame heights per second while alive (with lifetimes)
    float sway;         // frame heights, side to side across the travel
    float swayRate;     // cycles per second, roughly
    float twinkle;      // 0..1
    float twinkleRate;  // cycles per second, roughly
    float reach;        // the shape's extent, in radii (1 for a disc, more for a glow)
};

/// One particle as seen from one pixel.
struct Particle {
    float2 d;           // pixel minus particle centre, frame heights (y up)
    float2 dir;         // direction of travel
    float radius;       // frame heights
    float z;            // depth plane: 0 farthest, 1 nearest
    float age;          // 0..1 through this life (0.5 when it lives for ever)
    uint hash;          // stable for this life: for the type's own variety
};

inline int particle_mod(int a, int n) { int m = a % n; return m < 0 ? m + n : m; }

/// A particle's colour (Oklab, xyz) and coverage (w). By default the colour
/// is the one picked from the layer's colours (`lab`) and the coverage is
/// the shape's. A type whose particles have their own colours (an image
/// sprite) declares a non-template overload for its shape before calling
/// `particles(...)`; it's found at instantiation and preferred over this.
template <typename Shape>
inline float4 particle_shade(thread const Shape &shape, thread const Particle &q, float3 lab) {
    return float4(lab, shape.coverage(q));
}

/// Whole cycles per loop for a rate in cycles per second, at least one.
inline float particle_cycles(float rate, float duration) { return max(1.0f, rint(rate * duration)); }

/// Colour (display-encoded) in xyz, coverage in w.
template <typename Shape>
inline float4 particles(float2 p, thread const ParticleField &f, constant float4 *colors, uint colorCount,
                        uint seed, float phase, float duration, thread const Shape &shape) {
    float a = f.angle * (M_PI_F / 180.0f);
    float2 dir = float2(precise::cos(a), precise::sin(a));
    float2 perp = float2(-dir.y, dir.x);
    float along = dot(p, dir);
    float across = dot(p, perp);

    // Phase 1 is phase 0, exactly.
    float ph = fract(phase);
    uint planes = clamp(f.planes, 1u, PARTICLE_MAX_PLANES);
    uint count = max(colorCount, 1u);
    float density = max(f.density, 0.01f) / float(planes);
    bool flow = f.loopCycles != 0.0f;
    bool lives = f.life > 0.0f;
    float tile = abs(f.loopCycles) * f.cycle;              // flow: whole loop's travel, grid units
    float travel = sign(f.loopCycles) * tile * ph;
    float fade = clamp(f.fade, 1e-3f, 0.5f);
    float drift = lives ? max(f.drift, 0.0f) : 0.0f;

    float3 lab = 0.0f;
    float total = 0.0f;
    float clear = 1.0f;
    for (uint k = 0; k < planes; k++) {
        float z = planes == 1u ? 1.0f : float(k) / float(planes - 1u);
        float s = mix(1.0f, mix(0.35f, 1.0f, z), saturate(f.depth));      // size, speed and sway
        float dim = mix(1.0f, mix(0.45f, 1.0f, z), saturate(f.depth));
        uint ps = hash2(seed, 0x9E37u + k);

        // Cells are at least as big as a particle's reach, so the 3 × 3
        // around a pixel hold every particle that touches it.
        float maxRadius = f.size * s * (1.0f + 0.8f * saturate(f.sizeVariety));
        float reach = maxRadius * max(f.reach, 1.0f) + f.sway * s + 0.5f * drift * s * 1.25f * f.life;
        // Flow stretches the grid by s along the travel, so a cell is
        // (cell × s) by (cell / s) in the frame.
        float cell = max(rsqrt(density), flow ? reach / s : reach);
        float cellAlong = cell;
        int wrap = 0;
        if (flow) {
            wrap = max(1, int(floor(tile / cell + 1e-3f)));
            cellAlong = tile / float(wrap);
        }
        // Counts that should come out whole (30 cells across a tile of 3 at
        // a cell of 0.1, one slot at a density of 100) can land a bit either
        // side on different GPUs: NVIDIA's maths put 2 slots where Metal had
        // 1, moving half the stars. Within 0.001 of a whole number counts as it.
        float slots = min(ceil(density * cellAlong * cell - 1e-3f), float(PARTICLE_MAX_SLOTS));
        float presence = density * cellAlong * cell / slots;

        // The pixel in grid units.
        float u = flow ? along / s - travel : along;
        float v = flow ? across * s : across;
        int ci = int(floor(u / cellAlong));
        int cj = int(floor(v / cell));
        // Usually 1; more only when a short tile makes cells short.
        int reachCells = flow ? min(3, int(ceil(reach / (cellAlong * s)))) : 1;

        for (int di = -reachCells; di <= reachCells; di++) {
            int i = ci + di;
            int im = flow ? particle_mod(i, wrap) : i;
            int repeatIndex = flow ? (i - im) / wrap : 0;
            // Gap from the pixel to this column of cells, in the frame.
            float gu = di < 0 ? u - float(i + 1) * cellAlong : (di > 0 ? float(i) * cellAlong - u : 0.0f);
            gu *= flow ? s : 1.0f;
            if (gu >= reach) continue;
            for (int dj = -1; dj <= 1; dj++) {
                int j = cj + dj;
                // Every particle of a cell stays within `reach` of it, so
                // cells farther than that are skipped before any hashing.
                float gv = dj < 0 ? v - float(j + 1) * cell : (dj > 0 ? float(j) * cell - v : 0.0f);
                gv /= flow ? s : 1.0f;
                if (gu * gu + gv * gv >= reach * reach) continue;
                for (uint slot = 0; slot < uint(slots); slot++) {
                    uint hb = hash4(ps, as_type<uint>(im), as_type<uint>(j), slot);
                    if (hunit(hb) >= presence) continue;

                    float age = 0.5f, envelope = 1.0f, lifeSeconds = 0.0f;
                    uint h = hb;
                    if (lives) {
                        float variety = 0.75f + 0.5f * hunit(hash2(hb, 1u));
                        float n = max(1.0f, rint(duration / (f.life * variety)));   // lifetimes per loop
                        lifeSeconds = duration / n;
                        // Whole lives so far, and the fraction through this
                        // one. The fraction of the loop is taken first, so
                        // there's no rounding at the join.
                        float t = n * ph;
                        float into = fract(t) + hunit(hash2(hb, 2u));
                        // Integer arithmetic: with fast maths, g / n in floats
                        // can come out just under a whole number (7 / 7 as
                        // 0.99999994), which put a different life at the join.
                        int g = int(floor(t)) + int(floor(into));
                        int ni = int(n);
                        age = fract(into);
                        int lifeIndex = g % ni;
                        int rounds = g / ni;   // g ≥ 0
                        // With flow, each repeat of the tile is a different
                        // set of cells, so repeats in view differ. Over a loop
                        // the field moves one tile (the pixel's repeat index
                        // steps by -direction) while every particle starts
                        // its next round of lives: the two cancel, so the
                        // loop closes.
                        int lap = flow ? repeatIndex + int(sign(f.loopCycles)) * rounds : 0;
                        h = hash3(hb, uint(lifeIndex), as_type<uint>(lap));
                        envelope = smoothstep(0.0f, fade, age) * smoothstep(1.0f, 1.0f - fade, age);
                    }

                    // Centre in grid units, then in the frame.
                    float cu = (float(i) + hunit(hash2(h, 3u))) * cellAlong;
                    float cv = (float(j) + hunit(hash2(h, 4u))) * cell;
                    float pAlong = flow ? (cu + travel) * s : cu;
                    float pAcross = flow ? cv / s : cv;
                    pAlong += drift * s * min(lifeSeconds, 1.25f * f.life) * (age - 0.5f);
                    if (f.sway > 0.0f) {
                        float c = particle_cycles(f.swayRate * (0.7f + 0.6f * hunit(hash2(h, 5u))), duration);
                        pAcross += f.sway * s * precise::sin(2.0f * M_PI_F * (c * ph + hunit(hash2(h, 6u))));
                    }

                    Particle q;
                    q.dir = dir;
                    q.d = dir * (along - pAlong) + perp * (across - pAcross);
                    q.radius = f.size * s * (1.0f + 0.8f * saturate(f.sizeVariety) * (2.0f * hunit(hash2(h, 7u)) - 1.0f));
                    q.z = z;
                    q.age = age;
                    q.hash = h;
                    float r = q.radius * max(f.reach, 1.0f);
                    if (dot(q.d, q.d) >= r * r) continue;

                    float bright = dim * envelope;
                    if (f.twinkle > 0.0f) {
                        float c = particle_cycles(f.twinkleRate * (0.7f + 0.6f * hunit(hash2(h, 8u))), duration);
                        float wave = 0.5f + 0.5f * precise::sin(2.0f * M_PI_F * (c * ph + hunit(hash2(h, 9u))));
                        bright *= 1.0f - saturate(f.twinkle) * wave;
                    }
                    float4 shade = particle_shade(shape, q, colors[hash2(h, 10u) % count].xyz);
                    float w = saturate(shade.w) * bright;
                    if (w <= 0.0f) continue;

                    lab += w * shade.xyz;
                    total += w;
                    clear *= 1.0f - w;
                }
            }
        }
    }
    float3 c = total > 1e-6f ? oklab_to_srgb(lab / total) : float3(0.0f);
    return float4(c, 1.0f - clear);
}
