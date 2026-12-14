//#include "layer.wgsl"

// Facets (FutureEffects.md §3): the frame cut into flat-coloured cells, as
// stained glass (Voronoi cells), low-poly triangles or long prism shards
// (Voronoi cells stretched along the angle), with optional dark leading
// between them.
//
// Movement, a whole number of cycles per loop (fract first, so phase 1 gives
// exactly phase 0's values):
//   light  a soft light goes once round behind the glass per cycle, lighting
//          the cells it passes;
//   shift  each cell's colour runs through the palette and back once per
//          cycle, each cell from its own starting point.
struct FacetsParams {
    pattern: u32,              // 0 glass, 1 triangles, 2 shards
    size: f32,                 // cell size, frame heights
    angle: f32,                // degrees: turns the pattern (shards run this way)
    leading: f32,              // dark lines between cells, frame heights (0 none)
    shading: f32,              // 0..1: how much the cells' brightness varies
    brightness: f32,           // 0..1 overall
    colors: array<vec4f, 4>,   // Oklab
    colorsCount: u32,
    movement: u32,             // 0 light, 1 shift
    lightSize: f32,            // frame heights
    loopCycles: f32,           // whole cycles per loop
}
@group(0) @binding(3) var<uniform> m: FacetsParams;

const FACETS_STRETCH: f32 = 3.5;

fn facets_rotate(p: vec2f, t: f32) -> vec2f {
    let c = cos_turns(t);
    let s = sin_turns(t);
    return vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
}

fn facets_cell_id(c: vec2f) -> vec2u { return vec2u(bitcast<u32>(i32(c.x)), bitcast<u32>(i32(c.y))); }

// A cell's point, inside its square, from the seed.
fn facets_point(c: vec2f) -> vec2f {
    let id = facets_cell_id(c);
    let h = hash3(u.seed, id.x, id.y);
    return vec2f(0.1 + 0.8 * hunit(h), 0.1 + 0.8 * hunit(hash2(h, 1u)));
}

// One cell: its hash, its centre (in pattern space) and the distance from the
// point to its edge (pattern units).
struct FacetsCell { h: u32, centre: vec2f, edge: f32 }

// Voronoi cells with the exact distance to their borders (Inigo Quilez's two
// passes). Pattern space is the frame squeezed by `stretch`, so each border's
// distance is measured back in the frame's proportions (in cells).
fn facets_voronoi(q: vec2f, stretch: vec2f) -> FacetsCell {
    let b = floor(q);
    let f = q - b;
    var mg = vec2f(0.0);
    var mr = vec2f(0.0);
    var md = 8.0;
    for (var j = -1; j <= 1; j++) {
        for (var i = -1; i <= 1; i++) {
            let g = vec2f(f32(i), f32(j));
            let r = g + facets_point(b + g) - f;
            let d = dot(r, r);
            if (d < md) { md = d; mr = r; mg = g; }
        }
    }
    var edge = 8.0;
    for (var j = -2; j <= 2; j++) {
        for (var i = -2; i <= 2; i++) {
            let g = mg + vec2f(f32(i), f32(j));
            let r = g + facets_point(b + g) - f;
            let dr = r - mr;
            if (dot(dr, dr) > 1e-6) {
                let nrm = normalize(dr);
                edge = min(edge, dot(0.5 * (mr + r), nrm) / length(nrm * stretch));
            }
        }
    }
    let id = facets_cell_id(b + mg);
    return FacetsCell(hash3(u.seed ^ 0x5bd1e995u, id.x, id.y), q + mr, edge);
}

// Signed distance to a triangle (Inigo Quilez's); negative inside.
fn facets_sd_triangle(p: vec2f, p0: vec2f, p1: vec2f, p2: vec2f) -> f32 {
    let e0 = p1 - p0;
    let e1 = p2 - p1;
    let e2 = p0 - p2;
    let v0 = p - p0;
    let v1 = p - p1;
    let v2 = p - p2;
    let q0 = v0 - e0 * saturate(dot(v0, e0) / dot(e0, e0));
    let q1 = v1 - e1 * saturate(dot(v1, e1) / dot(e1, e1));
    let q2 = v2 - e2 * saturate(dot(v2, e2) / dot(e2, e2));
    let s = sign(e0.x * e2.y - e0.y * e2.x);
    let d = min(min(vec2f(dot(q0, q0), s * (v0.x * e0.y - v0.y * e0.x)),
                    vec2f(dot(q1, q1), s * (v1.x * e1.y - v1.y * e1.x))),
                    vec2f(dot(q2, q2), s * (v2.x * e2.y - v2.y * e2.x)));
    return -sqrt(d.x) * sign(d.y);
}

// A corner of the triangle mesh: the lattice point moved by up to 0.3 each way.
fn facets_vertex(c: vec2f) -> vec2f {
    let id = facets_cell_id(c);
    let h = hash3(u.seed ^ 0x27d4eb2fu, id.x, id.y);
    return c + 0.6 * vec2f(hunit(h) - 0.5, hunit(hash2(h, 3u)) - 0.5);
}

// Low-poly triangles: each square of the moved lattice cut along one of its
// diagonals (chosen from the seed). The cell is the triangle the point is
// most inside, from the 3 × 3 squares round it.
fn facets_triangles(q: vec2f) -> FacetsCell {
    let b = floor(q);
    var best = FacetsCell(0u, q, -8.0);
    var bestSd = 8.0;
    for (var j = -1; j <= 1; j++) {
        for (var i = -1; i <= 1; i++) {
            let c = b + vec2f(f32(i), f32(j));
            let a00 = facets_vertex(c);
            let a10 = facets_vertex(c + vec2f(1.0, 0.0));
            let a01 = facets_vertex(c + vec2f(0.0, 1.0));
            let a11 = facets_vertex(c + vec2f(1.0, 1.0));
            let id = facets_cell_id(c);
            let h = hash3(u.seed ^ 0x165667b1u, id.x, id.y);
            var t0 = array<vec2f, 3>(a00, a10, a11);
            var t1 = array<vec2f, 3>(a00, a11, a01);
            if ((h & 1u) == 1u) {
                t0 = array<vec2f, 3>(a00, a10, a01);
                t1 = array<vec2f, 3>(a10, a11, a01);
            }
            let d0 = facets_sd_triangle(q, t0[0], t0[1], t0[2]);
            if (d0 < bestSd) { bestSd = d0; best = FacetsCell(hash2(h, 10u), (t0[0] + t0[1] + t0[2]) / 3.0, -d0); }
            let d1 = facets_sd_triangle(q, t1[0], t1[1], t1[2]);
            if (d1 < bestSd) { bestSd = d1; best = FacetsCell(hash2(h, 11u), (t1[0] + t1[1] + t1[2]) / 3.0, -d1); }
        }
    }
    return best;
}

@compute @workgroup_size(16, 16)
fn layer_facets(@builtin(global_invocation_id) id: vec3u) {
    let gid = id.xy;
    if (outside(gid)) { return; }
    let p = frame_pos(gid, u.size);
    let cyc = fract(m.loopCycles * u.phase);
    let size = max(m.size, 0.01);
    let turn = m.angle / 360.0;

    // Pattern space: turned, in cells; shards stretched along their length.
    var stretch = vec2f(1.0);
    if (m.pattern == 2u) { stretch = vec2f(1.0 / FACETS_STRETCH, 1.0); }
    let q = facets_rotate(p, turn) / size * stretch;
    var cell: FacetsCell;
    if (m.pattern == 1u) { cell = facets_triangles(q); } else { cell = facets_voronoi(q, stretch); }
    // The cell's centre back in the frame, for the light.
    let centre = facets_rotate(cell.centre / stretch * size, -turn);

    var cols = m.colors;
    let nc = max(m.colorsCount, 1u);
    let h0 = hunit(cell.h);
    var lum = 1.0;
    var t = h0;
    if (m.movement == 1u) {
        // Through the palette and back, so the end meets the start.
        let w = fract(h0 + cyc);
        t = 1.0 - abs(2.0 * w - 1.0);
    } else {
        // A light going round an ellipse behind the glass.
        let aspect = u.size.x / u.size.y;
        let lp = vec2f(0.32 * aspect * cos_turns(cyc), 0.22 * sin_turns(cyc));
        let ls = max(m.lightSize, 0.05);
        let dl = centre - lp;
        lum = 0.5 + 0.5 * exp(-dot(dl, dl) / (ls * ls));
    }
    // Each cell its own brightness; glass a little brighter towards its middle.
    let sh = saturate(m.shading);
    lum *= 1.0 - 0.6 * sh * hunit(hash2(cell.h, 21u));
    if (m.pattern != 1u) { lum *= 1.0 - 0.35 * sh * saturate(1.0 - 2.0 * cell.edge); }
    lum *= saturate(m.brightness) * 1.4;

    let lab = palette_oklab(cols, nc, t);
    var c = oklab_to_srgb(vec3f(lab.x * saturate(lum), lab.yz * saturate(lum)));

    // Leading: dark lines along the cells' edges, anti-aliased.
    if (m.leading > 0.0) {
        let d = cell.edge * size;                        // frame heights
        let aa = 0.75 / u.size.y;
        let halfLead = 0.5 * m.leading;
        let lead = sstep(halfLead + aa, halfLead - aa, d);
        c = mix(c, vec3f(0.01), lead);
    }
    composite(gid, c, 1.0);
}
