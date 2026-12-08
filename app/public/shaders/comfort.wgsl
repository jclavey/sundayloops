// Comfort check (checks/comfort.ts; comfort_cells in Shaders/Output.metal):
// per cell of `block` x `block` pixels, the mean relative luminance (linear
// Rec. 709) and WCAG's red flash measure, (R - G - B) x 320 for saturated red
// (R / (R + G + B) >= 0.8), else 0. Each frame writes its cells from `base`.

//#include "common.wgsl"

struct ComfortParams {
    block: u32,
    base: u32,      // index of this frame's first cell
    pad0: u32,
    pad1: u32,
}

@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var<storage, read_write> cells: array<vec2f>;
@group(0) @binding(2) var<uniform> params: ComfortParams;

@compute @workgroup_size(8, 8)
fn comfort_cells(@builtin(global_invocation_id) gid: vec3u) {
    let size = textureDimensions(src);
    let block = params.block;
    let cw = size.x / block;
    let ch = size.y / block;
    if (gid.x >= cw || gid.y >= ch) { return; }
    var l = 0.0;
    var r = 0.0;
    for (var y = 0u; y < block; y++) {
        for (var x = 0u; x < block; x++) {
            let lin = srgb_to_linear(saturate(textureLoad(src, gid.xy * block + vec2u(x, y), 0).rgb));
            l += dot(lin, vec3f(0.2126, 0.7152, 0.0722));
            let total = lin.r + lin.g + lin.b;
            if (total > 0.0 && lin.r >= 0.8 * total) { r += max(0.0, lin.r - lin.g - lin.b) * 320.0; }
        }
    }
    let k = 1.0 / f32(block * block);
    cells[params.base + gid.y * cw + gid.x] = vec2f(l * k, r * k);
}
