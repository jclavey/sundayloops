// One mipmap level from the one above, as Metal's generateMipmaps does
// (WebGPU has no mipmap generation). Area-weighted: each texel averages
// exactly the part of the level above it covers, with fractional weights
// where an odd size makes it straddle a texel. At even sizes that's the 2x2
// average. Measured to reproduce Metal's levels within 1 (of 255) on the AMD
// 5300M; a 2x2 box or a bilinear sample at the centre differ by up to 50-120.

@group(0) @binding(0) var above: texture_2d<f32>;
@group(0) @binding(1) var below: texture_storage_2d<rgba8unorm, write>;

fn span(i: u32, aboveSize: u32, belowSize: u32) -> vec2f {   // [start, end) in the level above
    let r = f32(aboveSize) / f32(belowSize);
    return vec2f(f32(i) * r, f32(i + 1u) * r);
}

@compute @workgroup_size(8, 8)
fn mip(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(below);
    if (id.x >= size.x || id.y >= size.y) { return; }
    let src = textureDimensions(above, 0);
    let sx = span(id.x, src.x, size.x);
    let sy = span(id.y, src.y, size.y);
    var sum = vec4f(0.0);
    for (var y = u32(floor(sy.x)); f32(y) < sy.y && y < src.y; y++) {
        let wy = min(sy.y, f32(y + 1u)) - max(sy.x, f32(y));
        for (var x = u32(floor(sx.x)); f32(x) < sx.y && x < src.x; x++) {
            let wx = min(sx.y, f32(x + 1u)) - max(sx.x, f32(x));
            sum += textureLoad(above, vec2u(x, y), 0) * (wx * wy);
        }
    }
    textureStore(below, id.xy, sum / ((sx.y - sx.x) * (sy.y - sy.x)));
}
