//#include "layer.wgsl"
//#include "particles.wgsl"
//#include "particle-default-shade.wgsl"

// Settings: LoopCore/LayerTypes/Snow.swift
struct SnowParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    density: f32,
    size: f32,
    sizeVariety: f32,
    softness: f32,
    depth: f32,
    angle: f32,
    sway: f32,
    loopCycles: f32,
}
@group(0) @binding(3) var<uniform> m: SnowParams;

// The flake's shape (SnowFlake in layer-snow.metal). Near flakes are a
// little softer, as if slightly out of focus.
fn particle_coverage(q: Particle) -> f32 {
    let soft = saturate(m.softness * mix(0.8, 1.0, q.z));
    return 1.0 - sstep(q.radius * (1.0 - soft), q.radius, length(q.d));
}

@compute @workgroup_size(16, 16)
fn layer_snow(@builtin(global_invocation_id) id: vec3u) {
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
    f.cycle = 1.0;
    f.life = 10.0;
    f.fade = 0.2;
    f.drift = 0.0;
    f.sway = m.sway;
    f.swayRate = 0.2;
    f.twinkle = 0.0;
    f.twinkleRate = 0.0;
    f.reach = 1.0;
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
