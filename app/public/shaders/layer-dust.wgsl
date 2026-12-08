//#include "layer.wgsl"
//#include "particles.wgsl"
//#include "particle-default-shade.wgsl"

// Settings: LoopCore/LayerTypes/Dust.swift
struct DustParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    density: f32,              // per square frame height
    size: f32,                 // radius, frame heights
    sizeVariety: f32,
    blur: f32,                 // 0..1, how out of focus the nearest motes are
    depth: f32,
    angle: f32,                // direction of travel, degrees
    sway: f32,                 // frame heights
    twinkle: f32,              // shimmer
    lifetime: f32,             // seconds
    speed: f32,                // frame heights per second while alive
}
@group(0) @binding(3) var<uniform> m: DustParams;

// A soft point. Near motes are spread out of focus: wider and fainter, so
// they keep about the same total light.
fn particle_coverage(q: Particle) -> f32 {
    let spread = 1.0 + 1.5 * saturate(m.blur) * q.z * q.z;
    let r = q.radius * spread;
    let d2 = dot(q.d, q.d) / (r * r);
    return exp(-2.0 * d2) * saturate(1.0 - d2 / 4.0) / sqrt(spread);
}

@compute @workgroup_size(16, 16)
fn layer_dust(@builtin(global_invocation_id) id: vec3u) {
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
    f.fade = 0.35;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.15;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.5;
    f.reach = 2.0 * (1.0 + 1.5 * saturate(m.blur));   // the blurred mote's extent, in radii
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
