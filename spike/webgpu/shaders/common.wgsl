// Port of Shaders/Common.h. WGSL has no #include: the spike's loader joins
// files at `//#include "file"` lines, each file once.

const PI: f32 = 3.14159265358979;

// ---------------------------------------------------------------------------
// Integer hashing. Matches `LoopHash` in LoopCore exactly.

fn hmix(x0: u32) -> u32 {
    var x = x0;
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return x;
}
fn hash2(a: u32, b: u32) -> u32 { return hmix(hmix(a) ^ b); }
fn hash3(a: u32, b: u32, c: u32) -> u32 { return hmix(hash2(a, b) ^ c); }
fn hash4(a: u32, b: u32, c: u32, d: u32) -> u32 { return hmix(hash3(a, b, c) ^ d); }
fn hunit(h: u32) -> f32 { return f32(h >> 8u) * (1.0 / 16777216.0); }

// ---------------------------------------------------------------------------
// Metal's smoothstep allows edge0 > edge1 (used for fade-outs); WGSL leaves
// it undefined, so this is the formula written out.
fn sstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = clamp((x - e0) / (e1 - e0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// ---------------------------------------------------------------------------
// Colour.

fn linear_to_srgb(x: vec3f) -> vec3f {
    let lo = x * 12.92;
    let hi = 1.055 * pow(max(x, vec3f(0.0)), vec3f(1.0 / 2.4)) - 0.055;
    return select(hi, lo, x <= vec3f(0.0031308));
}

fn oklab_to_srgb(lab: vec3f) -> vec3f {
    var l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z;
    var m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z;
    var s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z;
    l = l * l * l; m = m * m * m; s = s * s * s;
    let lin = vec3f(
         4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
    return linear_to_srgb(saturate(lin));
}

fn srgb_to_linear(x: vec3f) -> vec3f {
    let lo = x / 12.92;
    let hi = pow(max((x + 0.055) / 1.055, vec3f(0.0)), vec3f(2.4));
    return select(hi, lo, x <= vec3f(0.04045));
}

// ---------------------------------------------------------------------------
// Blending, in display-encoded colour.

const BLEND_NORMAL: u32 = 0u;
const BLEND_SCREEN: u32 = 1u;
const BLEND_ADD: u32 = 2u;
const BLEND_SOFT_LIGHT: u32 = 3u;
const BLEND_MULTIPLY: u32 = 4u;
const BLEND_LIGHTEN: u32 = 5u;

fn soft_light(b: vec3f, s: vec3f) -> vec3f {
    let d = select(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, b <= vec3f(0.25));
    return select(b + (2.0 * s - 1.0) * (d - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), s <= vec3f(0.5));
}

fn blend(dst: vec3f, src: vec3f, mode: u32) -> vec3f {
    switch mode {
        case 1u: { return 1.0 - (1.0 - dst) * (1.0 - src); }
        case 2u: { return dst + src; }
        case 3u: { return soft_light(saturate(dst), saturate(src)); }
        case 4u: { return dst * src; }
        case 5u: { return max(dst, src); }
        default: { return src; }
    }
}

/// Position relative to frame height, origin at the centre, y up.
fn frame_pos(gid: vec2u, size: vec2f) -> vec2f {
    let p = (vec2f(gid) + 0.5 - size * 0.5) / size.y;
    return vec2f(p.x, -p.y);
}

fn setting_pos(x: f32, y: f32, size: vec2f) -> vec2f {
    return vec2f((x - 0.5) * size.x / size.y, y - 0.5);
}

/// Evenly spaced palette lookup, t in 0..1. Colour settings hold at most 4.
fn palette_oklab(colors: array<vec4f, 4>, count: u32, t0: f32) -> vec3f {
    var cs = colors;
    let t = saturate(t0) * f32(count - 1u);
    let i = min(u32(t), count - 2u);
    return mix(cs[i].xyz, cs[i + 1u].xyz, t - f32(i));
}

// WGSL only promises sin and cos to 2^-11 for arguments in [-pi, pi] (Metal's
// precise:: versions are accurate everywhere), so angles go in as turns and
// are reduced first.
fn sin_turns(t: f32) -> f32 { return sin(2.0 * PI * (fract(t + 0.5) - 0.5)); }
fn cos_turns(t: f32) -> f32 { return cos(2.0 * PI * (fract(t + 0.5) - 0.5)); }

fn srgb_to_oklab(c: vec3f) -> vec3f {
    let lin = srgb_to_linear(saturate(c));
    let l = pow(max(0.4122214708 * lin.r + 0.5363325363 * lin.g + 0.0514459929 * lin.b, 0.0), 1.0 / 3.0);
    let m = pow(max(0.2119034982 * lin.r + 0.6806995451 * lin.g + 0.1073969566 * lin.b, 0.0), 1.0 / 3.0);
    let s = pow(max(0.0883024619 * lin.r + 0.2817188376 * lin.g + 0.6299787005 * lin.b, 0.0), 1.0 / 3.0);
    return vec3f(
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s);
}
