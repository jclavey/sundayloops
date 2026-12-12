//#include "layer.wgsl"

// Lines (FutureEffects.md §3): thin glowing lines, each a crisp core in a
// soft halo (the same light as Rings), in one of three arrangements:
//   waves     parallel lines, each a travelling wave a little behind the one
//             below it; the waves move on one wavelength per cycle;
//   contours  the level lines of a noise field, which is sampled round a
//             circle in two more dimensions, once round per cycle;
//   grid      a floor stretching to a horizon, moving towards the viewer by
//             one line per cycle, or a flat grid moving down by one line per
//             cycle; lights can run along the lines.
// Each a whole number of cycles per loop (fract first, so phase 1 gives
// exactly phase 0's values). Compute shaders have no derivatives, so
// distances to lines are worked out from each arrangement's own geometry.
struct LinesParams {
    arrangement: u32,          // 0 waves, 1 contours, 2 grid
    count: f32,                // waves: lines; contours: levels; grid: lines across the height (at the bottom, for a floor)
    angle: f32,                // degrees, anticlockwise: waves run this way; a flat grid turns by it
    amplitude: f32,            // waves: frame heights
    wavelength: f32,           // waves: frame heights
    twist: f32,                // waves: each line's wave this many turns on from the one below
    spread: f32,               // waves: the band of lines, frame heights
    scale: f32,                // contours: noise features across the height
    gridView: u32,             // grid: 0 floor, 1 flat
    horizon: f32,              // floor: 0..1 up from the bottom
    pulses: f32,               // grid: the share of lines with lights running along them, 0..1
    width: f32,                // line width, frame heights (at the bottom, for a floor)
    glow: f32,                 // 0..1
    glowSize: f32,             // frame heights
    colors: array<vec4f, 4>,   // Oklab: waves bottom to top; contours low to high; grid near to far
    colorsCount: u32,
    loopCycles: f32,           // whole cycles per loop, signed
}
@group(0) @binding(3) var<uniform> m: LinesParams;

const LINES_MAX: u32 = 40u;

// The point turned by -t turns (so the picture turns by +t).
fn lines_rotate(p: vec2f, t: f32) -> vec2f {
    let c = cos_turns(t);
    let s = sin_turns(t);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

// A line's core and halo at distance d from it (frame heights), as Rings has them.
fn lines_light(d: f32, half: f32, aa: f32, gs: f32) -> vec2f {
    let core = 1.0 - sstep(half - aa, half + aa, d);
    let x = d / gs;
    let halo = saturate(m.glow) * (0.6 * exp(-x * x) + 0.25 / (1.0 + 4.0 * x * x));
    return vec2f(core, halo);
}

fn lines_colour(t: f32) -> vec3f {
    var cols = m.colors;
    return palette_oklab(cols, max(m.colorsCount, 1u), t);
}

// What every line adds to a pixel: the strongest core, halos combined as
// screen does (so many tails never pass 1), and their colours weighted by light.
struct LinesSum { core: f32, halo: f32, pulse: f32, colour: vec3f, weight: f32 }

fn lines_add(s: LinesSum, l: vec2f, pulse: f32, t: f32) -> LinesSum {
    var o = s;
    o.core = max(o.core, l.x);
    o.halo = 1.0 - (1.0 - o.halo) * (1.0 - saturate(l.y));
    o.pulse = max(o.pulse, pulse);
    let w = l.x + l.y + pulse;
    o.colour += lines_colour(t) * w;
    o.weight += w;
    return o;
}

fn lines_waves(p: vec2f, cyc: f32, half: f32, aa: f32, gs: f32) -> LinesSum {
    var s = LinesSum(0.0, 0.0, 0.0, vec3f(0.0), 0.0);
    let q = lines_rotate(p, m.angle / 360.0);
    let n = clamp(u32(round(m.count)), 1u, LINES_MAX);
    let lam = max(m.wavelength, 0.05);
    let a = m.amplitude;
    let near = a + half + 6.0 * gs;
    for (var i = 0u; i < n; i++) {
        let fi = f32(i);
        var t = 0.5;
        if (n > 1u) { t = fi / f32(n - 1u); }
        let base = (t - 0.5) * m.spread;
        if (abs(q.y - base) > near) { continue; }
        // In turns; 2th moves two whole cycles per cycle, so it loops too.
        let th = q.x / lam + fi * m.twist - cyc;
        let th2 = 2.0 * th + 0.37 * fi + 0.2;
        let y = base + a * (0.75 * sin_turns(th) + 0.25 * sin_turns(th2));
        let slope = a * 2.0 * PI / lam * (0.75 * cos_turns(th) + 0.5 * cos_turns(th2));
        let d = abs(q.y - y) / sqrt(1.0 + slope * slope);
        s = lines_add(s, lines_light(d, half, aa, gs), 0.0, t);
    }
    return s;
}

fn lines_field(p: vec2f, circle: vec2f) -> f32 {
    let sc = max(m.scale, 0.1);
    let n = 0.75 * noise4(vec4f(p * sc, circle), u.seed)
          + 0.25 * noise4(vec4f(p * sc * 2.1 + vec2f(5.3, -2.7), circle * 2.1), u.seed + 7u);
    return 0.5 + 0.9 * n;
}

fn lines_contours(p: vec2f, cyc: f32, half: f32, aa: f32, gs: f32) -> LinesSum {
    var s = LinesSum(0.0, 0.0, 0.0, vec3f(0.0), 0.0);
    let circle = wander_circle(0.5, cyc);
    let e = 1.0 / u.size.y;
    let f = lines_field(p, circle);
    let k = max(m.count, 1.0);
    let g = vec2f(lines_field(p + vec2f(e, 0.0), circle) - f, lines_field(p + vec2f(0.0, e), circle) - f) * (k / e);
    let gl = max(length(g), 1e-3);
    let v = f * k;
    let lv = round(v);
    let off = abs(v - lv);
    // The nearest level line, and the next one the other side.
    let other = select(lv + 1.0, lv - 1.0, v < lv);
    s = lines_add(s, lines_light(off / gl, half, aa, gs), 0.0, saturate(lv / k));
    s = lines_add(s, lines_light((1.0 - off) / gl, half, aa, gs), 0.0, saturate(other / k));
    return s;
}

// A light running along a line: a short bright head at u = 0 and a tail
// behind it (u > 0) that ends at `tail`, so wrapping round shows no jump.
fn lines_pulse(u0: f32, head: f32, tail: f32) -> f32 {
    if (u0 < 0.0) { return exp(-(u0 / head) * (u0 / head)); }
    let r = saturate(1.0 - u0 / tail);
    return r * r;
}

fn lines_grid(p: vec2f, cyc: f32, half: f32, aa: f32, gs: f32) -> LinesSum {
    var s = LinesSum(0.0, 0.0, 0.0, vec3f(0.0), 0.0);
    let cell = 1.0 / max(m.count, 1.0);
    let px = 1.0 / u.size.y;
    let pulses = saturate(m.pulses);
    let cyc2 = fract(2.0 * cyc);              // two lights per line per cycle

    if (m.gridView == 1u) {
        // Flat: turned by the angle, moving down one line per cycle.
        let q = lines_rotate(p, m.angle / 360.0);
        let vx = q.x / cell;
        let vy = q.y / cell + cyc;
        let t = saturate(p.y + 0.5);
        let fx = abs(vx - round(vx)) * cell;
        let fy = abs(vy - round(vy)) * cell;
        // Lights down the upright lines, from above the frame to below it.
        let h = hash3(u.seed, bitcast<u32>(i32(round(vx))), 77u);
        var pulse = 0.0;
        if (hunit(h) < pulses) {
            let yp = 1.05 - fract(hunit(hash2(h, 5u)) + cyc2) * 2.6;
            pulse = lines_pulse(q.y - yp, 0.015, 0.45) * exp(-(fx / (2.0 * gs)) * (fx / (2.0 * gs)));
        }
        s = lines_add(s, lines_light(fx, half, aa, gs), pulse, t);
        s = lines_add(s, lines_light(cell - fx, half, aa, gs), 0.0, t);
        s = lines_add(s, lines_light(fy, half, aa, gs), 0.0, t);
        s = lines_add(s, lines_light(cell - fy, half, aa, gs), 0.0, t);
        return s;
    }

    // Floor: the camera half a frame height above it, looking at the horizon.
    let hy = clamp(m.horizon, 0.05, 0.95) - 0.5;
    let dyb = hy + 0.5;                         // horizon to the bottom edge
    let cam = 0.5;
    // The horizon: a line across the whole frame, in the far colour.
    s = lines_add(s, lines_light(abs(p.y - hy), half, aa, 1.5 * gs), 0.0, 1.0);
    let dy = hy - p.y;
    if (dy <= 0.0) { return s; }
    let z = cam / dy;
    let k = dy / dyb;                           // 1 at the bottom, 0 at the horizon
    let vx = p.x * z / cell;                    // across, in lines
    let vz = z / cell + cyc;                    // depth, in lines, coming towards the viewer
    let sx = cell * dy / cam;                   // how far apart the lengthwise lines are here, on screen
    let sz = cell * dy * dy / cam;              // ... and the crosswise ones
    let fx = abs(vx - round(vx)) * sx;
    let fz = abs(vz - round(vz)) * sz;
    // Thinner and tighter with distance, but never under a pixel: lines too
    // close together fade out instead, so the distance doesn't shimmer.
    let hk = max(half * k, 0.5 * px);
    let cover = saturate(half * k / hk);
    let gk = max(gs * k, 1.5 * px);
    let farFade = sstep(0.0, 0.05, dy);
    let fadeX = sstep(3.0 * px, 10.0 * px, sx) * farFade * cover;
    let fadeZ = sstep(3.0 * px, 10.0 * px, sz) * farFade * cover;
    let t = 1.0 - saturate(k);
    var pulse = 0.0;
    let h = hash3(u.seed, bitcast<u32>(i32(round(vx))), 77u);
    if (hunit(h) < pulses) {
        // Down the screen (towards the viewer), the tail back towards the horizon.
        let kp = -0.05 + fract(hunit(hash2(h, 5u)) + cyc2) * 1.45;
        pulse = lines_pulse(kp - k, 0.012, 0.35) * exp(-(fx / (2.0 * gk)) * (fx / (2.0 * gk))) * farFade;
    }
    s = lines_add(s, lines_light(fx, hk, aa, gk) * fadeX, pulse, t);
    s = lines_add(s, lines_light(sx - fx, hk, aa, gk) * fadeX, 0.0, t);
    s = lines_add(s, lines_light(fz, hk, aa, gk) * fadeZ, 0.0, t);
    s = lines_add(s, lines_light(sz - fz, hk, aa, gk) * fadeZ, 0.0, t);
    return s;
}

@compute @workgroup_size(16, 16)
fn layer_lines(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let cyc = fract(m.loopCycles * u.phase);
    let aa = 0.75 / u.size.y;
    let half = max(0.5 * m.width, aa);
    let gs = max(m.glowSize, 1e-4);

    var s: LinesSum;
    switch m.arrangement {
        case 1u: { s = lines_contours(p, cyc, half, aa, gs); }
        case 2u: { s = lines_grid(p, cyc, half, aa, gs); }
        default: { s = lines_waves(p, cyc, half, aa, gs); }
    }
    let core = saturate(s.core + s.pulse);
    let w = saturate(core + s.halo * (1.0 - core));
    var colour = lines_colour(0.5);
    if (s.weight > 1e-5) { colour = s.colour / s.weight; }
    let c = oklab_to_srgb(mix(colour, vec3f(1.0, 0.0, 0.0), 0.3 * saturate(s.core) + 0.4 * saturate(s.pulse)));
    composite(gid, c, w);
}
