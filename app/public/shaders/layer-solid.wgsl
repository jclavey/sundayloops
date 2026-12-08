//#include "layer.wgsl"

// Settings: LoopCore/LayerTypes/Solid.swift
struct SolidParams {
    colors: array<vec4f, 1>,   // Oklab
}
@group(0) @binding(3) var<uniform> m: SolidParams;

@compute @workgroup_size(16, 16)
fn layer_solid(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    composite(gid, oklab_to_srgb(m.colors[0].xyz), 1.0);
}
