// Port of Shaders/Layer.h and the LayerUniforms half of ShaderTypes.h.
//
// Bindings, the same for every layer kernel:
//   0 the composite so far (read), 1 the composite out (write),
//   2 LayerUniforms, 3 the type's own settings struct (filled by name by the
//   loader, which reads the struct's layout from this WGSL source).
// WORKING_FORMAT is replaced by the loader (rgba16float, or rgba32float for checks).

//#include "common.wgsl"

struct LayerUniforms {
    size: vec2f,
    phase: f32,
    duration: f32,
    opacity: f32,
    blendMode: u32,
    seed: u32,
    isBackground: u32,
}

@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var dst: texture_storage_2d<WORKING_FORMAT, write>;
@group(0) @binding(2) var<uniform> u: LayerUniforms;

fn composite(gid: vec2u, color: vec3f, alpha: f32) {
    var below = vec3f(0.0);
    if (u.isBackground == 0u) { below = textureLoad(src, gid, 0).rgb; }
    let c = mix(below, blend(below, color, u.blendMode), saturate(alpha * u.opacity));
    textureStore(dst, gid, vec4f(c, 1.0));
}

fn outside(gid: vec2u) -> bool { return gid.x >= u32(u.size.x) || gid.y >= u32(u.size.y); }
