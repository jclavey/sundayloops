//#include "layer.wgsl"

// Shapes (FutureEffects.md §3): neon outlines. A circle, triangle, square,
// diamond, hexagon or cross drawn as a crisp line (anti-aliased from its
// distance field, about a pixel wide at the edge) in a soft glow, alone or as
// nested copies stepping inwards, the outermost optionally filled.
//
// Movement, each a whole number of cycles per loop (fract first, so phase 1
// gives exactly phase 0's values):
//   turn     one cycle is the shape's symmetry step (a sixth of a turn for a
//            hexagon), so slow turns still loop; colours stay put in the frame,
//            so the gradient doesn't break the symmetry;
//   breathe  each copy swells and shrinks a little, a beat after the one outside it;
//   trace    a light runs once round each outline per cycle, with a fading tail;
//   flow     the colours run once round the outline per cycle.
struct ShapesParams {
    shape: u32,                // 0 circle, 1 triangle, 2 square, 3 diamond, 4 hexagon, 5 cross
    x: f32,                    // centre: 0..1 across from the left
    y: f32,                    // 0..1 up from the bottom
    size: f32,                 // outer radius (to the corners), frame heights
    rotation: f32,             // degrees, anticlockwise
    copies: u32,               // nested copies, 1...8
    spacing: f32,              // between copies, frame heights
    width: f32,                // line width, frame heights
    glow: f32,                 // 0..1
    glowSize: f32,             // frame heights
    fill: f32,                 // 0..1, inside the outermost copy
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    colorMode: u32,            // 0 around the outline, 1 a copy each
    movement: u32,             // 0 turn, 1 breathe, 2 trace, 3 flow
    loopCycles: f32,           // whole cycles per loop, signed (positive anticlockwise)
}
@group(0) @binding(3) var<uniform> m: ShapesParams;

const SHAPES_MAX_COPIES: u32 = 8u;

// The point turned by -t turns (so the shape turns by +t).
fn shapes_rotate(p: vec2f, t: f32) -> vec2f {
    let c = cos_turns(t);
    let s = sin_turns(t);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

// A regular n-gon with circumradius r and a corner straight up (Inigo Quilez's).
fn shapes_polygon(p: vec2f, r: f32, n: f32) -> f32 {
    let an = PI / n;
    let acs = vec2f(cos(an), sin(an));
    // Angle from straight up, reduced into one sector.
    let a = atan2(p.x, p.y);
    let bn = a - 2.0 * an * floor(a / (2.0 * an)) - an;
    var q = length(p) * vec2f(cos(bn), abs(sin(bn)));
    q -= r * acs;
    q.y += clamp(-q.y, 0.0, r * acs.y);
    return length(q) * sign(q.x);
}

// Signed distance to a Latin cross whose top, bottom and arms reach r from the
// centre of its upright: exact, from its 12-sided outline (Inigo Quilez's
// polygon distance). A union of two boxes was wrong inside, where they overlap,
// which showed in the glow as creases and a dark T.
fn shapes_cross(p: vec2f, r: f32) -> f32 {
    let w = 0.2 * r;
    let a = 0.62 * r;
    let lo = 0.1 * r;
    let hi = 0.5 * r;
    var v = array<vec2f, 12>(
        vec2f(w, -r), vec2f(w, lo), vec2f(a, lo), vec2f(a, hi), vec2f(w, hi), vec2f(w, r),
        vec2f(-w, r), vec2f(-w, hi), vec2f(-a, hi), vec2f(-a, lo), vec2f(-w, lo), vec2f(-w, -r));
    var d = dot(p - v[0], p - v[0]);
    var s = 1.0;
    var j = 11u;
    for (var i = 0u; i < 12u; i++) {
        let e = v[j] - v[i];
        let q = p - v[i];
        let b = q - e * clamp(dot(q, e) / dot(e, e), 0.0, 1.0);
        d = min(d, dot(b, b));
        let c1 = p.y >= v[i].y;
        let c2 = p.y < v[j].y;
        let c3 = e.x * q.y > e.y * q.x;
        if ((c1 && c2 && c3) || (!c1 && !c2 && !c3)) { s = -s; }
        j = i;
    }
    return s * sqrt(d);
}

// Signed distance to the shape of radius r (negative inside), frame heights.
fn shapes_sdf(p: vec2f, r: f32) -> f32 {
    switch (m.shape) {
        case 0u: { return length(p) - r; }
        case 1u: { return shapes_polygon(p, r, 3.0); }
        case 2u: { return shapes_polygon(shapes_rotate(p, 0.125), r, 4.0); }
        case 3u: { return shapes_polygon(p, r, 4.0); }
        case 4u: { return shapes_polygon(p, r, 6.0); }
        default: { return shapes_cross(p, r); }
    }
}

// The turn that brings the shape back to how it looked.
fn shapes_symmetry() -> f32 {
    switch (m.shape) {
        case 1u: { return 3.0; }
        case 2u, 3u: { return 4.0; }
        case 4u: { return 6.0; }
        default: { return 1.0; }
    }
}

@compute @workgroup_size(16, 16)
fn layer_shapes(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let centre = setting_pos(m.x, m.y, u.size);
    let p = frame_pos(gid, u.size) - centre;
    let count = max(m.colorsCount, 1u);
    var cols = m.colors;
    let cyc = fract(m.loopCycles * u.phase);          // 0..1, and exactly 0 at phase 0 and 1
    let dir = select(1.0, -1.0, m.loopCycles < 0.0);
    let angle = m.rotation / 360.0;

    var turn = angle;
    if (m.movement == 0u) { turn += cyc / shapes_symmetry(); }
    let q = shapes_rotate(p, turn);

    // Where round the outline this pixel is, in turns from the right, in the frame.
    let around = fract(atan2(p.y, p.x) / (2.0 * PI) + 1.0);

    let aa = 0.75 / u.size.y;                         // about a pixel, in frame heights
    let half = max(0.5 * m.width, aa);
    let gs = max(m.glowSize, 1e-4);
    let n = clamp(m.copies, 1u, SHAPES_MAX_COPIES);

    var lab = vec3f(0.0);
    var total = 0.0;
    var clear = 1.0;
    for (var k = 0u; k < n; k++) {
        var r = m.size - f32(k) * m.spacing;
        if (m.movement == 1u) { r *= 1.0 + 0.08 * sin_turns(cyc - 0.12 * f32(k)); }
        if (r < m.width) { break; }
        let sd = shapes_sdf(q, r);
        let d = abs(sd);
        let core = 1.0 - sstep(half - aa, half + aa, d);
        let x = d / gs;
        let halo = saturate(m.glow) * (0.6 * exp(-x * x) + 0.25 / (1.0 + 4.0 * x * x));

        var light = 1.0;
        if (m.movement == 2u) {
            // How far behind the light this point is, in turns, the way it travels.
            let head = fract(cyc + 0.15 * f32(k));
            let behind = fract(dir * (head - around));
            // A fading tail, and the head brightening over the last 4% before it, so the
            // light has no hard edge (which showed as a sharp cut through its glow).
            light = 0.2 + 0.8 * mix(exp(-6.0 * behind), 1.0, sstep(0.96, 1.0, behind));
        }

        var colour: vec3f;
        if (m.colorMode == 1u) {
            colour = cols[k % count].xyz;
        } else {
            var t = fract(around - angle);
            if (m.movement == 3u) { t = fract(t - cyc); }
            // There and back round the outline, so the colours meet themselves.
            colour = palette_oklab(cols, count, 1.0 - abs(2.0 * t - 1.0));
        }

        let w = saturate(core + halo * (1.0 - core)) * light;
        // The line's core is whiter than its glow.
        let c = mix(colour, vec3f(1.0, 0.0, 0.0), 0.3 * core);
        lab += w * c;
        total += w;
        clear *= 1.0 - w;

        if (k == 0u && m.fill > 0.0) {
            let inside = (1.0 - sstep(-aa, aa, sd)) * (1.0 - core);
            let f = 0.35 * saturate(m.fill) * inside;
            lab += f * colour;
            total += f;
            clear *= 1.0 - f;
        }
    }
    var c = vec3f(0.0);
    if (total > 1e-6) { c = oklab_to_srgb(lab / total); }
    composite(gid, c, 1.0 - clear);
}
