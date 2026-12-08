//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Streaks.swift
struct StreaksParams {
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    angle: f32,                // direction of travel, degrees
    length: f32,               // frame heights
    thickness: f32,            // frame heights
    density: f32,              // lanes per frame height
    loopCycles: f32,           // whole cycles per loop, signed
}
@group(0) @binding(3) var<uniform> m: StreaksParams;

// One cycle in the declaration's speed units: 3 frame heights.
const STREAK_CYCLE: f32 = 3.0;

// The frame is cut into lanes along the direction of travel. Each lane has
// at most one streak, which repeats every `tile` frame heights along the
// lane. A lane's speed is r × the layer's speed and its tile is r × the
// cycle, so every lane moves exactly `loopCycles` tiles per loop. The
// shortest tile (2.1) is longer than the frame's diagonal, so a lane never
// shows two heads at once.
@compute @workgroup_size(16, 16)
fn layer_streaks(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let a = m.angle / 360.0;   // turns
    let dir = vec2f(cos_turns(a), sin_turns(a));
    let along = dot(p, dir);
    let across = dot(p, vec2f(-dir.y, dir.x));

    let density = max(m.density, 0.5);
    let lane0 = i32(floor(across * density));
    let s = hmix(u.seed);
    var cols = m.colors;
    let count = max(m.colorsCount, 1u);

    let travel = fract(m.loopCycles * u.phase);
    var lab = vec3f(0.0);
    var total = 0.0;
    // A streak's glow can spill into the next lanes.
    for (var j = -2; j <= 2; j++) {
        let lane = lane0 + j;
        let h = hash2(s, bitcast<u32>(lane));
        if (hunit(h) > 0.65) { continue; }   // empty lane

        let r = 0.7 + 0.7 * hunit(hash2(h, 1u));
        let tile = STREAK_CYCLE * r;
        let centre = (f32(lane) + 0.5 + 0.6 * (hunit(hash2(h, 2u)) - 0.5)) / density;
        let len = min(m.length * (0.6 + 0.8 * hunit(hash2(h, 3u))), 0.85 * tile);
        let thick = max(m.thickness * (0.6 + 0.8 * hunit(hash2(h, 4u))), 1e-4);
        let bright = 0.5 + 0.5 * hunit(hash2(h, 5u));
        let start = tile * hunit(hash2(h, 6u));

        // Distance ahead of the head, wrapped into (-(tile - margin), margin].
        let head = start + travel * tile;
        let margin = 4.0 * thick;
        var d = along - head;
        d = margin - fract((margin - d) / tile) * tile;

        // The front fades in over the first 20% of the streak (and a little
        // ahead of the tip); the tail fades out behind it.
        let front = sstep(2.0 * thick, -0.2 * len, d);
        let tailBase = saturate(1.0 + d / len);
        let tail = tailBase * tailBase * front;
        let x = across - centre;
        let profile = exp(-(x * x) / (thick * thick)) + 0.25 * exp(-(x * x) / (16.0 * thick * thick));
        let w = bright * tail * profile;
        if (w <= 0.0) { continue; }

        let ci = hash2(h, 7u) % count;
        lab += w * cols[ci].xyz;
        total += w;
    }
    var c = vec3f(0.0);
    if (total > 1e-6) { c = oklab_to_srgb(lab / total); }
    composite(gid, c, saturate(total));
}
