//#include "layer.wgsl"
//#include "particles.wgsl"
//#include "particle-default-shade.wgsl"

// Settings: LoopCore/LayerTypes/Stars.swift
struct StarsParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    density: f32,              // per square frame height
    size: f32,                 // radius, frame heights
    sizeVariety: f32,
    glint: f32,                // 0..1
    depth: f32,
    angle: f32,                // direction of travel, degrees
    twinkle: f32,
    loopCycles: f32,           // whole frame heights per loop, signed
}
@group(0) @binding(3) var<uniform> m: StarsParams;

// Glint arms reach this many radii.
const STAR_GLINT_REACH: f32 = 10.0;

// A point of light, of its own brightness; about one in five of them has a
// cross of thin arms, by `glint`.
fn particle_coverage(q: Particle) -> f32 {
    let a = abs(q.d) / q.radius;
    let bright = 0.35 + 0.65 * hunit(hash2(q.hash, 11u));
    let core = exp(-2.0 * dot(a, a));
    let glint = saturate(m.glint);
    var arms = 0.0;
    if (glint > 0.0 && hunit(hash2(q.hash, 12u)) > 0.8) {
        // Thin arms along x and y, fading out along their length.
        arms = exp(-4.0 * a.y - a.x / 3.0) + exp(-4.0 * a.x - a.y / 3.0);
        arms *= glint * saturate(1.0 - max(a.x, a.y) / STAR_GLINT_REACH);
    }
    return bright * (core + 0.7 * arms);
}

@compute @workgroup_size(16, 16)
fn layer_stars(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    var f: ParticleField;
    f.density = m.density;
    f.size = m.size;
    f.sizeVariety = m.sizeVariety;
    f.depth = m.depth;
    f.planes = 3u;
    f.angle = m.angle;
    f.loopCycles = m.loopCycles;
    f.cycle = 1.0;             // the declaration's perCycle
    f.life = 20.0;             // hides the repeat of a short drift
    f.fade = 0.3;
    f.drift = 0.0;
    f.sway = 0.0;
    f.swayRate = 0.0;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.8;
    f.reach = select(2.0, STAR_GLINT_REACH, m.glint > 0.0);
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
