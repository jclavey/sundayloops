//#include "layer.wgsl"
//#include "particles.wgsl"
//#include "particle-default-shade.wgsl"

// Settings: LoopCore/LayerTypes/Bokeh.swift
struct BokehParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    density: f32,              // per square frame height
    size: f32,                 // radius, frame heights
    sizeVariety: f32,
    shape: u32,                // 0 circle, 1 hexagon
    edge: f32,                 // 0..1, brightness of the rim
    softness: f32,             // soft edge width, fraction of the radius
    depth: f32,
    angle: f32,                // direction of travel, degrees
    sway: f32,                 // frame heights
    twinkle: f32,              // shimmer
    lifetime: f32,             // seconds
    speed: f32,                // frame heights per second while alive
}
@group(0) @binding(3) var<uniform> m: BokehParams;

// A disc, round or a flat-sided hexagon (every disc turned the same way, as
// with a real aperture), with a brighter rim. Near discs are a little softer.
fn particle_coverage(q: Particle) -> f32 {
    let a = abs(q.d) / q.radius;
    var d = length(a);
    if (m.shape != 0u) { d = max(dot(a, vec2f(0.8660254, 0.5)), a.y) / 0.9; }
    let soft = clamp(m.softness * (0.7 + 0.6 * q.z), 0.02, 1.0);
    let inside = 1.0 - sstep(1.0 - soft, 1.0, d);
    let rim = pow(saturate(d / (1.0 - 0.5 * soft)), 8.0);
    let edge = saturate(m.edge);
    return inside * (mix(0.8, 0.55, edge) + 0.6 * edge * rim);
}

@compute @workgroup_size(16, 16)
fn layer_bokeh(@builtin(global_invocation_id) id: vec3u) {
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
    f.fade = 0.4;
    f.drift = m.speed;
    f.sway = m.sway;
    f.swayRate = 0.1;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.3;
    f.reach = 1.12;            // a hexagon's corners reach 1/0.9 of the radius
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
