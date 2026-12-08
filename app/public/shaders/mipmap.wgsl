// Image textures as LoopRender's ImageTextures makes them on the Mac (Core
// Graphics premultiplies; Metal's generateMipmaps makes the levels), since
// WebGPU has neither. Measured against Metal on the AMD 5300M (milestone S
// phase 1), level by level:
//
// - premultiply: Core Graphics rounds to nearest, round(c × a / 255),
//   exactly. Browsers premultiply differently (by a code here and there,
//   which unpremultiplying in a kernel magnifies at low alpha), so images
//   are uploaded unpremultiplied and premultiplied here.
// - Levels: when the image's full size is even both ways, Metal takes one
//   bilinear sample at the middle of each new texel (mip_centre; the 2×2
//   average while sizes stay even), even at the odd sizes further down.
//   Otherwise it averages exactly the area each new texel covers (mip_area,
//   with fractional weights where it straddles a texel). Each matches Metal
//   within a code, at all but about 1% of codes (0.5% for mip_centre);
//   the other rule differs by up to 120. The 1×1 and 2×1 levels of an
//   odd-sized image can differ by more (Metal seems to change method there),
//   but they're only used for images drawn a pixel or two across.

@group(0) @binding(0) var above: texture_2d<f32>;
@group(0) @binding(1) var below: texture_storage_2d<rgba8unorm, write>;

// Set when the browser premultiplied the image already (WebView2's ImageBitmap
// does, whatever it's asked): then this pass only copies.
override alreadyPremultiplied: bool = false;

@compute @workgroup_size(8, 8)
fn premultiply(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(below);
    if (id.x >= size.x || id.y >= size.y) { return; }
    let c = round(textureLoad(above, id.xy, 0) * 255.0);
    if (alreadyPremultiplied) { textureStore(below, id.xy, c / 255.0); return; }
    textureStore(below, id.xy, vec4f(round(c.rgb * c.a / 255.0), c.a) / 255.0);
}

fn span(i: u32, aboveSize: u32, belowSize: u32) -> vec2f {   // [start, end) in the level above
    let r = f32(aboveSize) / f32(belowSize);
    return vec2f(f32(i) * r, f32(i + 1u) * r);
}

@compute @workgroup_size(8, 8)
fn mip_area(@builtin(global_invocation_id) id: vec3u) {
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
            sum += round(textureLoad(above, vec2u(x, y), 0) * 255.0) * (wx * wy);
        }
    }
    // In codes, halves rounded down, as at even sizes.
    textureStore(below, id.xy, ceil(sum / ((sx.y - sx.x) * (sy.y - sy.x)) - 0.5) / 255.0);
}

fn texel(p: i32, q: i32, src: vec2u) -> vec4f {   // in codes, clamped to the edge
    return round(textureLoad(above, vec2u(clamp(vec2i(p, q), vec2i(0), vec2i(src) - 1)), 0) * 255.0);
}

// One axis of the bilinear sample at the middle of new texel i: the texel
// before and the weight of the one after, in 1/256ths.
fn centre_tap(i: u32, aboveSize: u32, belowSize: u32) -> vec2f {
    let p = (f32(i) + 0.5) * f32(aboveSize) / f32(belowSize) - 0.5;
    return vec2f(floor(p), round((p - floor(p)) * 256.0) / 256.0);
}

@compute @workgroup_size(8, 8)
fn mip_centre(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(below);
    if (id.x >= size.x || id.y >= size.y) { return; }
    let src = textureDimensions(above, 0);
    // Metal's levels from an even-sized image: a bilinear sample at the middle
    // of each new texel (the 2×2 average while sizes stay even), with the
    // weights in 1/256ths and halves rounded down, except that 127.5 rounds up.
    // Measured on the AMD and Intel GPUs (the same there): exact at every 2×2
    // sum, and all but 0.5% of codes at odd sizes, those within one.
    let tx = centre_tap(id.x, src.x, size.x);
    let ty = centre_tap(id.y, src.y, size.y);
    let x = i32(tx.x);
    let y = i32(ty.x);
    let top = mix(texel(x, y, src), texel(x + 1, y, src), tx.y);
    let bottom = mix(texel(x, y + 1, src), texel(x + 1, y + 1, src), tx.y);
    let v = mix(top, bottom, ty.y);
    textureStore(below, id.xy, select(ceil(v - 0.5), vec4f(128.0), v == vec4f(127.5)) / 255.0);
}
