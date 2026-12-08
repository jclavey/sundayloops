// Port of Shaders/Particles.h. See that file for how particles loop.
//
// WGSL has no templates or overloads, so the shape isn't a parameter. The
// core calls `particle_shade(q, lab)`, colour (Oklab, xyz) and coverage (w).
// Most types include particle-default-shade.wgsl and define only
// `particle_coverage(q)`; sprites defines `particle_shade` itself.

//#include "common.wgsl"

const PARTICLE_MAX_PLANES: u32 = 4u;
const PARTICLE_MAX_SLOTS: f32 = 4.0;

struct ParticleField {
    density: f32,
    size: f32,
    sizeVariety: f32,
    depth: f32,
    planes: u32,
    angle: f32,
    loopCycles: f32,
    cycle: f32,
    life: f32,
    fade: f32,
    drift: f32,
    sway: f32,
    swayRate: f32,
    twinkle: f32,
    twinkleRate: f32,
    reach: f32,
}

struct Particle {
    d: vec2f,
    dir: vec2f,
    radius: f32,
    z: f32,
    age: f32,
    hash: u32,
}

fn particle_mod(a: i32, n: i32) -> i32 { let m = a % n; return select(m, m + n, m < 0); }

fn particle_cycles(rate: f32, duration: f32) -> f32 { return max(1.0, round(rate * duration)); }

/// Colour (display-encoded) in xyz, coverage in w.
fn particles(p: vec2f, f: ParticleField, colors: array<vec4f, 4>, colorCount: u32,
             seed: u32, phase: f32, duration: f32) -> vec4f {
    var cols = colors;
    let dir = vec2f(cos_turns(f.angle / 360.0), sin_turns(f.angle / 360.0));
    let perp = vec2f(-dir.y, dir.x);
    let along = dot(p, dir);
    let across = dot(p, perp);

    let ph = fract(phase);
    let planes = clamp(f.planes, 1u, PARTICLE_MAX_PLANES);
    let count = max(colorCount, 1u);
    let density = max(f.density, 0.01) / f32(planes);
    let flow = f.loopCycles != 0.0;
    let lives = f.life > 0.0;
    let tile = abs(f.loopCycles) * f.cycle;
    let travel = sign(f.loopCycles) * tile * ph;
    let fade = clamp(f.fade, 1e-3, 0.5);
    let drift = select(0.0, max(f.drift, 0.0), lives);

    var lab = vec3f(0.0);
    var total = 0.0;
    var clear = 1.0;
    for (var k = 0u; k < planes; k++) {
        let z = select(f32(k) / f32(planes - 1u), 1.0, planes == 1u);
        let s = mix(1.0, mix(0.35, 1.0, z), saturate(f.depth));
        let dim = mix(1.0, mix(0.45, 1.0, z), saturate(f.depth));
        let ps = hash2(seed, 0x9E37u + k);

        let maxRadius = f.size * s * (1.0 + 0.8 * saturate(f.sizeVariety));
        let reach = maxRadius * max(f.reach, 1.0) + f.sway * s + 0.5 * drift * s * 1.25 * f.life;
        let cell = max(inverseSqrt(density), select(reach, reach / s, flow));
        var cellAlong = cell;
        var wrap = 0;
        if (flow) {
            wrap = max(1, i32(floor(tile / cell + 1e-3)));
            cellAlong = tile / f32(wrap);
        }
        // Counts that should come out whole (30 cells across a tile of 3 at
        // a cell of 0.1, one slot at a density of 100) can land a bit either
        // side on different GPUs: NVIDIA's maths put 2 slots where Metal had
        // 1, moving half the stars. Within 0.001 of a whole number counts as it.
        let slots = min(ceil(density * cellAlong * cell - 1e-3), PARTICLE_MAX_SLOTS);
        let presence = density * cellAlong * cell / slots;

        let u = select(along, along / s - travel, flow);
        let v = select(across, across * s, flow);
        let ci = i32(floor(u / cellAlong));
        let cj = i32(floor(v / cell));
        let reachCells = select(1, min(3, i32(ceil(reach / (cellAlong * s)))), flow);

        for (var di = -reachCells; di <= reachCells; di++) {
            let i = ci + di;
            let im = select(i, particle_mod(i, wrap), flow);
            let repeatIndex = select(0, (i - im) / max(wrap, 1), flow);
            var gu = 0.0;
            if (di < 0) { gu = u - f32(i + 1) * cellAlong; } else if (di > 0) { gu = f32(i) * cellAlong - u; }
            gu *= select(1.0, s, flow);
            if (gu >= reach) { continue; }
            for (var dj = -1; dj <= 1; dj++) {
                let j = cj + dj;
                var gv = 0.0;
                if (dj < 0) { gv = v - f32(j + 1) * cell; } else if (dj > 0) { gv = f32(j) * cell - v; }
                gv /= select(1.0, s, flow);
                if (gu * gu + gv * gv >= reach * reach) { continue; }
                for (var slot = 0u; slot < u32(slots); slot++) {
                    let hb = hash4(ps, bitcast<u32>(im), bitcast<u32>(j), slot);
                    if (hunit(hb) >= presence) { continue; }

                    var age = 0.5;
                    var envelope = 1.0;
                    var lifeSeconds = 0.0;
                    var h = hb;
                    if (lives) {
                        let variety = 0.75 + 0.5 * hunit(hash2(hb, 1u));
                        let n = max(1.0, round(duration / (f.life * variety)));
                        lifeSeconds = duration / n;
                        let t = n * ph;
                        let into = fract(t) + hunit(hash2(hb, 2u));
                        let gl = i32(floor(t)) + i32(floor(into));
                        let ni = i32(n);
                        age = fract(into);
                        let lifeIndex = gl % ni;
                        let rounds = gl / ni;
                        let lap = select(0, repeatIndex + i32(sign(f.loopCycles)) * rounds, flow);
                        h = hash3(hb, u32(lifeIndex), bitcast<u32>(lap));
                        envelope = sstep(0.0, fade, age) * sstep(1.0, 1.0 - fade, age);
                    }

                    let cu = (f32(i) + hunit(hash2(h, 3u))) * cellAlong;
                    let cv = (f32(j) + hunit(hash2(h, 4u))) * cell;
                    var pAlong = select(cu, (cu + travel) * s, flow);
                    var pAcross = select(cv, cv / s, flow);
                    pAlong += drift * s * min(lifeSeconds, 1.25 * f.life) * (age - 0.5);
                    if (f.sway > 0.0) {
                        let c = particle_cycles(f.swayRate * (0.7 + 0.6 * hunit(hash2(h, 5u))), duration);
                        pAcross += f.sway * s * sin_turns(c * ph + hunit(hash2(h, 6u)));
                    }

                    var q: Particle;
                    q.dir = dir;
                    q.d = dir * (along - pAlong) + perp * (across - pAcross);
                    q.radius = f.size * s * (1.0 + 0.8 * saturate(f.sizeVariety) * (2.0 * hunit(hash2(h, 7u)) - 1.0));
                    q.z = z;
                    q.age = age;
                    q.hash = h;
                    let r = q.radius * max(f.reach, 1.0);
                    if (dot(q.d, q.d) >= r * r) { continue; }

                    var bright = dim * envelope;
                    if (f.twinkle > 0.0) {
                        let c = particle_cycles(f.twinkleRate * (0.7 + 0.6 * hunit(hash2(h, 8u))), duration);
                        let wave = 0.5 + 0.5 * sin_turns(c * ph + hunit(hash2(h, 9u)));
                        bright *= 1.0 - saturate(f.twinkle) * wave;
                    }
                    let shade = particle_shade(q, cols[hash2(h, 10u) % count].xyz);
                    let w = saturate(shade.w) * bright;
                    if (w <= 0.0) { continue; }

                    lab += w * shade.xyz;
                    total += w;
                    clear *= 1.0 - w;
                }
            }
        }
    }
    var c = vec3f(0.0);
    if (total > 1e-6) { c = oklab_to_srgb(lab / total); }
    return vec4f(c, 1.0 - clear);
}
