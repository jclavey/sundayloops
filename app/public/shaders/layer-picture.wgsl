//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Picture.swift
struct PictureParams {
    fit: u32,                  // 0 placed, 1 fill frame
    x: f32,                    // centre, 0..1 across from the left
    y: f32,                    // centre, 0..1 up from the bottom
    size: f32,                 // height, frame heights
    rotation: f32,             // degrees, anticlockwise
    flipHorizontal: u32,       // mirrored left to right, in the image's own frame
    flipVertical: u32,         // mirrored top to bottom
    treatment: u32,            // 0 original, 1 one colour
    color: array<vec4f, 1>,    // Oklab
    movement: u32,             // 0 bob, 1 drift, 2 pulse, 3 rock, 4 breathe
    amount: f32,               // 0..1
    loopCycles: f32,           // whole movement cycles per loop, signed
}
@group(0) @binding(3) var<uniform> m: PictureParams;
@group(0) @binding(4) var imageSampler: sampler;
@group(0) @binding(5) var image: texture_2d<f32>;
@group(0) @binding(6) var mipBlend: texture_2d<f32>;   // for sample_clamp_to_zero (common.wgsl)

// The image keeps its transparency: textures are premultiplied, so the
// colour is divided by alpha before compositing, and the layer's blend mode
// and opacity act only where the image is. Placed, outside the image is
// transparent (sample_clamp_to_zero), so filtering smooths its edges;
// filling the frame, edges clamp.
@compute @workgroup_size(16, 16)
fn layer_picture(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let aspect = u.size.x / u.size.y;
    let texSize = vec2f(textureDimensions(image, 0));
    let imageAspect = texSize.x / texSize.y;

    // One cycle of movement, in turns; the fraction is taken first, so phase
    // 1 is exactly phase 0. Every movement starts at its fastest.
    let moving = m.loopCycles != 0.0;
    let amount = select(0.0, saturate(m.amount), moving);
    let a = fract(m.loopCycles * u.phase);
    let wave = sin_turns(a);
    let shift = 0.05 * amount;                                   // bob and drift, frame heights
    var offset = vec2f(0.0);
    if (m.movement == 0u) { offset = vec2f(0.0, shift * wave); }
    else if (m.movement == 1u) { offset = shift * vec2f(cos_turns(a), wave); }
    // Pulse only grows, so filling the frame never shows a gap.
    let grow = select(1.0, 1.0 + 0.08 * amount * (0.5 + 0.5 * wave), m.movement == 2u);
    let maxTilt = select(0.0, 6.0 * amount / 360.0, m.movement == 3u);   // turns
    let tilt = maxTilt * wave;
    // Breathe fades the picture down and back up, never past full.
    let glow = select(1.0, 1.0 - 0.7 * amount * (0.5 + 0.5 * wave), m.movement == 4u);

    var centre = vec2f(0.0);
    var height: f32;
    var angle: f32;   // turns
    if (m.fit == 1u) {
        // Covers the frame even at the furthest shift and tilt.
        let maxShift = select(0.0, shift, m.movement <= 1u);
        let ex = 0.5 * aspect * cos_turns(maxTilt) + 0.5 * sin_turns(maxTilt) + maxShift;
        let ey = 0.5 * aspect * sin_turns(maxTilt) + 0.5 * cos_turns(maxTilt) + maxShift;
        height = max(2.0 * ex / imageAspect, 2.0 * ey);
        angle = tilt;
    } else {
        height = max(m.size, 1e-3);
        centre = setting_pos(m.x, m.y, u.size);
        angle = m.rotation / 360.0 + tilt;
    }
    height *= grow;

    // Into the image's own frame: unrotate, then scale to 0..1.
    let d = p - centre - offset;
    let ca = cos_turns(angle);
    let sa = sin_turns(angle);
    var q = vec2f(ca * d.x + sa * d.y, -sa * d.x + ca * d.y) / height;
    // Flipped in its own frame, so Rotation still turns it the way it says.
    if (m.flipHorizontal != 0u) { q.x = -q.x; }
    if (m.flipVertical != 0u) { q.y = -q.y; }
    let uv = vec2f(q.x / imageAspect + 0.5, 0.5 - q.y);

    let lod = log2(max(texSize.y / (height * u.size.y), 1.0));
    var s: vec4f;
    if (m.fit == 1u) { s = textureSampleLevel(image, imageSampler, uv, lod); }
    else { s = sample_clamp_to_zero(image, imageSampler, mipBlend, uv, lod); }
    if (s.a <= 0.0) { composite(gid, vec3f(0.0), 0.0); return; }
    // Unpremultiplied by the image's own alpha; breathing then fades the coverage.
    var c = s.rgb / s.a;
    if (m.treatment == 1u) { c = oklab_to_srgb(m.color[0].xyz); }
    composite(gid, c, s.a * glow);
}
