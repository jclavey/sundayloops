//#include "layer.wgsl"
//#include "particles.wgsl"
//#include "particle-default-shade.wgsl"

// Settings: LoopCore/LayerTypes/Embers.swift
struct EmbersParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    density: f32,
    size: f32,                 // radius of the hot core, frame heights
    sizeVariety: f32,
    glow: f32,
    depth: f32,
    angle: f32,                // direction of travel, degrees
    sway: f32,
    twinkle: f32,              // flicker
    lifetime: f32,             // seconds
    speed: f32,                // frame heights per second while alive
}
@group(0) @binding(3) var<uniform> m: EmbersParams;

// A hot core with a glow four times its radius, fading to nothing at the reach.
fn particle_coverage(q: Particle) -> f32 {
    let d2 = dot(q.d, q.d) / (q.radius * q.radius);
    let core = exp(-d2);
    let halo = m.glow * 0.35 * exp(-d2 / 6.0);
    return (core + halo) * saturate(1.0 - d2 / 16.0);
}

@compute @workgroup_size(16, 16)
fn layer_embers(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    var f: ParticleField;
    f.density = m.density;
    f.size = m.size;
    f.sizeVariety = m.sizeVariety;
    f.depth = m.depth;
    f.planes = 3u;
    f.angle = m.angle;
    f.loopCycles = 0.0;
    f.cycle = 0.0;
    f.life = max(m.lifetime, 0.1);
    f.fade = 0.3;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.3;
    f.twinkle = m.twinkle;
    f.twinkleRate = 1.5;
    f.reach = 4.0;
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
