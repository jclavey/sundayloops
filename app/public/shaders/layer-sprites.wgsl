//#include "layer.wgsl"
//#include "particles.wgsl"

// Settings: declarations.json (sprites); first ported from LoopCore/LayerTypes/Sprites.swift
struct SpritesParams {
    coloring: u32,             // 0 own colours, 1 tinted
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    flipHorizontal: u32,       // every sprite mirrored left to right, in its own frame
    flipVertical: u32,         // and top to bottom
    density: f32,
    size: f32,                 // half the longest side, frame heights
    sizeVariety: f32,
    turn: f32,                 // 0..1: random starting angle, up to all the way round
    spin: f32,                 // turns a minute
    depth: f32,
    angle: f32,                // direction of travel, degrees
    sway: f32,
    twinkle: f32,              // shimmer
    lifetime: f32,             // seconds
    movement: u32,             // 0 drift (lifetimes: each drifts through its own spot), 1 travel (the field slides)
    speed: f32,                // frame heights per second; drift only (travel moves by loopCycles)
    loopCycles: f32,           // whole frame heights per loop, signed; 0 on drift
}
@group(0) @binding(3) var<uniform> m: SpritesParams;
// Images are named after their setting; the renderer loads and mipmaps them,
// and binds one shared sampler (linear, mipmapped, clamp to edge) at 4.
@group(0) @binding(4) var imageSampler: sampler;
@group(0) @binding(5) var sprite: texture_2d<f32>;
@group(0) @binding(6) var mipBlend: texture_2d<f32>;   // for sample_clamp_to_zero (common.wgsl)

// Sampled with clamp_to_zero, as Metal does (sample_clamp_to_zero in common.wgsl).

// Sprites have their own colours: the image's, or the image times the layer's
// colour picked for this particle. Coverage is the image's alpha. This
// replaces the default shading, so particle-default-shade.wgsl isn't included.
fn particle_shade(q: Particle, lab: vec3f) -> vec4f {
    // Angles in turns (see sin_turns): a random start, plus a whole number of
    // spins per loop, each sprite its own way round.
    var a = (2.0 * hunit(hash2(q.hash, 13u)) - 1.0) * 0.5 * saturate(m.turn);
    let spin = max(m.spin, 0.0);
    if (spin > 0.0) {
        let rate = spin * (0.6 + 0.8 * hunit(hash2(q.hash, 14u)));
        let turns = max(1.0, round(rate * u.duration / 60.0));
        let way = select(-1.0, 1.0, (hash2(q.hash, 15u) & 1u) != 0u);
        a += way * fract(turns * fract(u.phase));
    }
    let ca = cos_turns(a);
    let sa = sin_turns(a);
    var local = vec2f(ca * q.d.x + sa * q.d.y, -sa * q.d.x + ca * q.d.y) / (2.0 * q.radius);   // -0.5..0.5
    if (m.flipHorizontal != 0u) { local.x = -local.x; }
    if (m.flipVertical != 0u) { local.y = -local.y; }

    let texSize = vec2f(textureDimensions(sprite, 0));
    let aspect = texSize.x / texSize.y;
    var uv: vec2f;
    if (aspect >= 1.0) { uv = vec2f(local.x + 0.5, 0.5 - local.y * aspect); }
    else { uv = vec2f(local.x / aspect + 0.5, 0.5 - local.y); }
    let lod = log2(max(max(texSize.x, texSize.y) / (2.0 * q.radius * u.size.y), 1.0));
    let c = sample_clamp_to_zero(sprite, imageSampler, mipBlend, uv, lod);
    if (c.a <= 0.0) { return vec4f(lab, 0.0); }
    var rgb = c.rgb / c.a;
    if (m.coloring == 1u) { rgb *= oklab_to_srgb(lab); }
    return vec4f(srgb_to_oklab(rgb), c.a);
}

@compute @workgroup_size(16, 16)
fn layer_sprites(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    var f: ParticleField;
    f.density = m.density;
    f.size = m.size;
    f.sizeVariety = m.sizeVariety;
    f.depth = m.depth;
    f.planes = 3u;
    f.angle = m.angle;
    // Travel: the whole field slides a whole number of frame heights per loop.
    // Drift: each sprite drifts a short way over its life, fades, and comes
    // back somewhere new, as dust and bokeh do, so any loop length fits.
    let drift = m.movement == 0u;
    f.loopCycles = select(m.loopCycles, 0.0, drift);
    f.cycle = select(1.0, 0.0, drift);
    f.life = max(m.lifetime, 0.1);
    f.fade = 0.2;
    f.drift = select(0.0, m.speed, drift);
    f.sway = m.sway;
    f.swayRate = 0.15;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.3;
    f.reach = 1.42;            // a turned square's corners reach √2 radii
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
