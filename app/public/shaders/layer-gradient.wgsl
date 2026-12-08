//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Gradient.swift
struct GradientParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    kind: u32,                 // 0 linear, 1 radial
    angle: f32,                // degrees
    x: f32,
    y: f32,
    radius: f32,
    loopCycles: f32,           // whole turns per loop, signed
}
@group(0) @binding(3) var<uniform> g: GradientParams;

@compute @workgroup_size(16, 16)
fn layer_gradient(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let spin = g.loopCycles * u.phase;   // turns
    var t: f32;
    if (g.kind == 0u) {
        let a = g.angle / 360.0 + spin;
        let d = vec2f(cos_turns(a), sin_turns(a));
        let half_extent = abs(d.x) * 0.5 * u.size.x / u.size.y + abs(d.y) * 0.5;
        t = dot(p, d) / (2.0 * half_extent) + 0.5;
    } else {
        var orbit = vec2f(0.0);
        if (g.loopCycles != 0.0) { orbit = 0.12 * vec2f(cos_turns(spin), sin_turns(spin)); }
        t = length(p - setting_pos(g.x, g.y, u.size) - orbit) / max(g.radius, 1e-3);
    }
    let c = oklab_to_srgb(palette_oklab(g.colors, g.colorsCount, t));
    composite(gid, c, 1.0);
}
