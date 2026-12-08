//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Rays.swift
struct RaysParams {
    colors: array<vec4f, 1>,   // Oklab
    x: f32,                    // origin, 0..1 across from the left (outside is off the frame)
    y: f32,                    // origin, 0..1 up from the bottom
    angle: f32,                // degrees
    spread: f32,               // degrees
    count: f32,                // rays across the fan
    reach: f32,                // frame heights
    intensity: f32,
    wanderRadius: f32,         // wander circle radius in noise units
}
@group(0) @binding(3) var<uniform> m: RaysParams;

// Ray brightness is noise sampled on a circle of directions around the
// origin, so it's seamless all the way round, and around the wander circle
// in the other two dimensions, so it shimmers and loops.
@compute @workgroup_size(16, 16)
fn layer_rays(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let d = frame_pos(gid, u.size) - setting_pos(m.x, m.y, u.size);
    let dist = length(d);
    var dir = vec2f(1.0, 0.0);
    if (dist > 1e-5) { dir = d / dist; }
    let circle = wander_circle(m.wanderRadius, u.phase);

    // About `count` rays across the fan: noise cells around the whole circle.
    let spread = clamp(m.spread, 1.0, 360.0);
    let cells = max(m.count, 1.0) * 360.0 / spread;
    let r = cells / (2.0 * PI);
    let n = 0.7 * noise4(vec4f(dir * r, circle), u.seed)
          + 0.3 * noise4(vec4f(dir * r * 2.3 + 7.1, circle), u.seed + 17u);
    let shafts = pow(saturate(0.5 + 1.4 * n), 2.0);

    // Fan mask: full inside the middle 60% of the spread, fading to its edge.
    var mask = 1.0;
    if (spread < 360.0) {
        let fan = m.angle / 360.0;   // turns
        let sf = sin_turns(fan);
        let cf = cos_turns(fan);
        let off = abs(atan2(dir.x * sf - dir.y * cf, dir.x * cf + dir.y * sf));
        let halfSpread = 0.5 * spread * (PI / 180.0);
        mask = sstep(halfSpread, 0.6 * halfSpread, off);
    }

    let reach = max(m.reach, 0.05);
    let fade = exp(-dist / reach);
    // A soft glow at the source, where the rays crowd together.
    let glow = exp(-(dist * dist) / (0.02 * reach * reach));
    let light = m.intensity * (mask * shafts * fade + 0.5 * glow * mask);
    composite(gid, oklab_to_srgb(m.colors[0].xyz), saturate(light));
}
