//#include "layer.wgsl"
//#include "particles.wgsl"

// Settings: LoopCore/LayerTypes/Sprites.swift
struct SpritesParams {
    coloring: u32,             // 0 own colours, 1 tinted
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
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
    loopCycles: f32,           // whole frame heights per loop, signed
}
@group(0) @binding(3) var<uniform> m: SpritesParams;
// Images are named after their setting; the renderer loads and mipmaps them,
// and binds one shared sampler (linear, mipmapped, clamp to edge) at 4.
@group(0) @binding(4) var imageSampler: sampler;
@group(0) @binding(5) var sprite: texture_2d<f32>;

// Metal samples sprites with clamp_to_zero: outside the image is transparent,
// so bilinear filtering fades the edge texels to nothing across half a texel.
// WebGPU has no border colour. Clamping to the edge and scaling by the part of
// the filter inside the image is the same thing, exactly, but per mip level
// (each has its own whole-texel size), so the two levels trilinear filtering
// blends are sampled separately.
// Away from the border the hardware's own trilinear sample is used, since its
// filtering precision is what Metal's has too.
fn inside_level(uv: vec2f, level: u32) -> f32 {
    let inside = saturate(min(uv, 1.0 - uv) * vec2f(textureDimensions(sprite, level)) + 0.5);
    return inside.x * inside.y;
}

fn sample_clamp_to_zero(uv: vec2f, lod: f32) -> vec4f {
    let top = textureNumLevels(sprite) - 1u;
    let l = clamp(lod, 0.0, f32(top));
    let l0 = u32(floor(l));
    let l1 = min(l0 + 1u, top);
    let in0 = inside_level(uv, l0);
    let in1 = inside_level(uv, l1);
    if (in0 >= 1.0 && in1 >= 1.0) { return textureSampleLevel(sprite, imageSampler, uv, l); }
    return mix(textureSampleLevel(sprite, imageSampler, uv, f32(l0)) * in0,
               textureSampleLevel(sprite, imageSampler, uv, f32(l1)) * in1, l - f32(l0));
}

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
    let local = vec2f(ca * q.d.x + sa * q.d.y, -sa * q.d.x + ca * q.d.y) / (2.0 * q.radius);   // -0.5..0.5

    let texSize = vec2f(textureDimensions(sprite, 0));
    let aspect = texSize.x / texSize.y;
    var uv: vec2f;
    if (aspect >= 1.0) { uv = vec2f(local.x + 0.5, 0.5 - local.y * aspect); }
    else { uv = vec2f(local.x / aspect + 0.5, 0.5 - local.y); }
    let lod = log2(max(max(texSize.x, texSize.y) / (2.0 * q.radius * u.size.y), 1.0));
    let c = sample_clamp_to_zero(uv, lod);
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
    f.loopCycles = m.loopCycles;
    f.cycle = 1.0;
    f.life = max(m.lifetime, 0.1);
    f.fade = 0.2;
    f.drift = 0.0;
    f.sway = m.sway;
    f.swayRate = 0.15;
    f.twinkle = m.twinkle;
    f.twinkleRate = 0.3;
    f.reach = 1.42;            // a turned square's corners reach √2 radii
    let c = particles(frame_pos(gid, u.size), f, m.colors, m.colorsCount, u.seed, u.phase, u.duration);
    composite(gid, c.rgb, c.a);
}
