//#include "layer.wgsl"

// Halftone dots (FutureEffects.md §3): a grid of round dots, each sized by a
// field read at its own centre (so every dot stays a clean circle), coloured
// by the same field. The fields, each a whole number of cycles per loop
// (fract first, so phase 1 gives exactly phase 0's values):
//   noise   soft noise, sampled round a circle in two more dimensions, once
//           round per cycle;
//   ripple  rings spreading out from a point, one ring per cycle;
//   wave    straight waves crossing the frame, one wave per cycle.
// Dot area, not radius, follows the field, as in print.
struct HalftoneParams {
    pattern: u32,              // 0 noise, 1 ripple, 2 wave
    spacing: f32,              // between dots, frame heights
    dotSize: f32,              // the largest dot, as a share of the spacing
    angle: f32,                // degrees: the grid's turn
    scale: f32,                // noise features, rings or waves across the height
    contrast: f32,             // 0..1: from all dots alike to the smallest vanishing
    x: f32,                    // ripple centre: 0..1 across from the left
    y: f32,                    // 0..1 up from the bottom
    direction: f32,            // wave: degrees, the way the waves travel
    colors: array<vec4f, 4>,   // Oklab, by the field: small dots to large
    colorsCount: u32,
    loopCycles: f32,           // whole cycles per loop
}
@group(0) @binding(3) var<uniform> m: HalftoneParams;

fn halftone_rotate(p: vec2f, t: f32) -> vec2f {
    let c = cos_turns(t);
    let s = sin_turns(t);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

// The field, 0..1, at a point of the frame.
fn halftone_field(p: vec2f, cyc: f32) -> f32 {
    let sc = max(m.scale, 0.1);
    switch m.pattern {
        case 1u: {
            let r = length(p - setting_pos(m.x, m.y, u.size));
            return 0.5 + 0.5 * cos_turns(r * sc - cyc);
        }
        case 2u: {
            let t = m.direction / 360.0;
            let along = dot(p, vec2f(cos_turns(t), sin_turns(t)));
            return 0.5 + 0.5 * sin_turns(along * sc - cyc);
        }
        default: {
            let circle = wander_circle(0.45, cyc);
            let n = 0.75 * noise4(vec4f(p * sc, circle), u.seed)
                  + 0.25 * noise4(vec4f(p * sc * 2.3 + vec2f(-4.1, 2.9), circle * 2.3), u.seed + 3u);
            return saturate(0.5 + 1.8 * n);
        }
    }
}

@compute @workgroup_size(16, 16)
fn layer_halftone(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let cyc = fract(m.loopCycles * u.phase);
    let sp = max(m.spacing, 0.004);
    let turn = m.angle / 360.0;

    // The grid, turned, in dots.
    let q = halftone_rotate(p, turn) / sp;
    let cell = floor(q) + 0.5;
    let local = length(q - cell);
    let centre = halftone_rotate(cell * sp, -turn);
    let f = halftone_field(centre, cyc);

    let area = mix(1.0 - saturate(m.contrast), 1.0, f);
    let radius = 0.5 * clamp(m.dotSize, 0.05, 1.0) * sqrt(area);
    let aa = 0.75 / (u.size.y * sp);                       // a pixel and a half across the edge, in dots
    let cover = sstep(radius + aa, radius - aa, local) * saturate(radius / aa);

    var cols = m.colors;
    let c = oklab_to_srgb(palette_oklab(cols, max(m.colorsCount, 1u), f));
    composite(gid, c, cover);
}
