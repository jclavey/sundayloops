import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// Loop, continuity and behaviour tests for the particle core
// (`Shaders/Particles.h`), through its first two types: snow (flow, with
// lifetimes to hide the repeat), embers (lifetimes with drift), dust and
// bokeh (both lifetimes) and the starfield (flow with lifetimes); and for
// lens flare / light leak, which is listed with the particles but has its
// own kernel (wander).

/// Mean absolute difference between `a` and `b` shifted by (dx, dy) pixels,
/// over the part of the frame both cover.
func shiftedDiff(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>], dx: Int, dy: Int, width: Int = 192, height: Int = 108) -> Double {
    var s = 0.0, n = 0
    for y in max(0, -dy)..<min(height, height - dy) {
        for x in max(0, -dx)..<min(width, width - dx) {
            s += Double(abs(b[(y + dy) * width + x + dx].x - a[y * width + x].x)); n += 1
        }
    }
    return s / Double(n)
}

// MARK: - Snow (flow)

struct SnowCase: CustomTestStringConvertible, Sendable {
    var cycles: Int, angle: Double, density: Double, depth: Double, sway: Double, seed: UInt32
    var testDescription: String { "\(cycles) cycles angle \(angle) density \(density) depth \(depth) sway \(sway) seed \(seed)" }
}

@Suite struct SnowTests {
    static let cases = [
        SnowCase(cycles: 1, angle: 270, density: 120, depth: 0.7, sway: 0.02, seed: 1),
        SnowCase(cycles: 3, angle: 200, density: 400, depth: 1, sway: 0.08, seed: 31_337),
        SnowCase(cycles: 2, angle: 45, density: 5, depth: 0, sway: 0, seed: .max),
    ]

    @Test(arguments: cases, continuousTimings)
    func loopsAndIsContinuous(c: SnowCase, timing: (Double, Int)) {
        let s = LayerContent(.snow, [
            "speed": .number(continuousSpeed(.snow, cycles: c.cycles, duration: timing.0)),
            "angle": .number(c.angle), "density": .number(c.density), "depth": .number(c.depth),
            "sway": .number(c.sway), "size": .number(0.02),
        ])
        let p = project(s, seed: c.seed)
        #expect(p.loopPlan(timing: LoopTiming(duration: timing.0, fps: timing.1)).cycles(for: p.layers[1].id) == c.cycles)
        expectLoops(s, seed: c.seed, timing: timing)
    }

    @Test func fallsTheWayOfItsDirection() {
        // All at one depth, no sway: frames half a second apart match best
        // shifted the way the flakes travel. 0.2 frame heights/s for 0.5s is
        // about 11 pixels at 108 high.
        let s = LayerContent(.snow, ["speed": .number(0.2), "depth": .number(0), "sway": .number(0),
                                     "size": .number(0.02), "density": .number(200)])
        let p = onBlack(s, seed: 4, blend: .normal)
        let pl = plan(p, 20)
        let a = renderer.renderPixels(p, phase: 0.3, plan: pl, width: 192, height: 108)
        let b = renderer.renderPixels(p, phase: 0.3 + 0.5 / 20, plan: pl, width: 192, height: 108)
        let down = shiftedDiff(a, b, dx: 0, dy: 11), up = shiftedDiff(a, b, dx: 0, dy: -11)
        #expect(down < up * 0.5, "down \(down) up \(up)")
    }

    @Test func repeatsOfTheTileDontShow() {
        // Sideways at one cycle per loop: the tile is one frame height, so the
        // 16:9 frame holds the tile and part of its repeat. Lifetimes put
        // different flakes in the repeat, so columns a tile apart don't match.
        let s = LayerContent(.snow, ["speed": .number(continuousSpeed(.snow, cycles: 1, duration: 10)),
                                     "angle": .number(0), "depth": .number(0), "sway": .number(0),
                                     "size": .number(0.02), "density": .number(200)])
        let p = onBlack(s, seed: 5, blend: .normal)
        let px = renderer.renderPixels(p, phase: 0.4, plan: plan(p, 10), width: 192, height: 108)
        let tile = shiftedDiff(px, px, dx: 108, dy: 0)
        let other = shiftedDiff(px, px, dx: 61, dy: 0)
        #expect(tile > other * 0.7, "a tile apart \(tile), elsewhere \(other)")
    }

    @Test func densityAddsFlakes() {
        func light(_ d: Double) -> Float { brightness(pixels(onBlack(LayerContent(.snow, ["density": .number(d)]), blend: .normal))) }
        #expect(light(300) > light(60) * 3)
    }

    @Test func depthMakesFarFlakesSmallerAndDimmer() {
        func light(_ d: Double) -> Float { brightness(pixels(onBlack(LayerContent(.snow, ["depth": .number(d)]), blend: .normal))) }
        #expect(light(1) < light(0) * 0.7)
    }

    @Test func seedChangesTheFlakes() {
        func px(_ seed: UInt32) -> [SIMD4<Float>] { pixels(onBlack(LayerContent(.snow), seed: seed, blend: .normal)) }
        #expect(LoopCheck.meanAbsDiff(px(1), px(2)) > 0.002)
    }
}

// MARK: - Embers (lifetimes)

struct EmbersCase: CustomTestStringConvertible, Sendable {
    var speed: Double, lifetime: Double, density: Double, twinkle: Double, sway: Double, angle: Double, seed: UInt32
    var testDescription: String {
        "speed \(speed) lifetime \(lifetime) density \(density) twinkle \(twinkle) sway \(sway) angle \(angle) seed \(seed)"
    }
}

@Suite struct EmbersTests {
    static let cases = [
        EmbersCase(speed: 0.08, lifetime: 3, density: 40, twinkle: 0.5, sway: 0.015, angle: 90, seed: 1),
        EmbersCase(speed: 0.3, lifetime: 1, density: 150, twinkle: 1, sway: 0.05, angle: 300, seed: 4_242),
        // Longer than the shortest loop: one lifetime per loop.
        EmbersCase(speed: 0, lifetime: 8, density: 10, twinkle: 0, sway: 0, angle: 0, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: EmbersCase, timing: (Double, Int)) {
        let e = LayerContent(.embers, [
            "speed": .number(c.speed), "lifetime": .number(c.lifetime), "density": .number(c.density),
            "twinkle": .number(c.twinkle), "sway": .number(c.sway), "angle": .number(c.angle),
            "size": .number(0.01),
        ])
        expectLoops(e, seed: c.seed, timing: timing)
    }

    @Test func livesWithoutSpeed() {
        // Lifetimes keep running, so the layer moves at speed 0 and doesn't
        // affect the loop length.
        let e = LayerContent(.embers, ["speed": .number(0)])
        #expect(e.motion == .lifetimes)
        let p = project(e)
        #expect(p.loopPlan(fps: 30).cycles.isEmpty)
        expectLoops(e, seed: 2, timing: (10, 30))
    }

    @Test func risesTheWayOfItsDirection() {
        // 0.3 frame heights/s for a quarter second is 8 pixels at 108 high.
        let e = LayerContent(.embers, ["speed": .number(0.3), "lifetime": .number(6), "depth": .number(0),
                                       "sway": .number(0), "twinkle": .number(0), "size": .number(0.01),
                                       "density": .number(150)])
        let p = onBlack(e, seed: 4)
        let pl = plan(p, 20)
        let a = renderer.renderPixels(p, phase: 0.3, plan: pl, width: 192, height: 108)
        let b = renderer.renderPixels(p, phase: 0.3 + 0.25 / 20, plan: pl, width: 192, height: 108)
        let up = shiftedDiff(a, b, dx: 0, dy: -8), down = shiftedDiff(a, b, dx: 0, dy: 8)
        #expect(up < down * 0.6, "up \(up) down \(down)")
    }

    @Test func livesAreStaggered() {
        // Particles are born and die at different times, so the field's
        // overall brightness stays steady rather than pulsing.
        let p = onBlack(LayerContent(.embers, ["density": .number(150), "twinkle": .number(0)]), seed: 7)
        let levels = (0..<8).map { brightness(pixels(p, phase: Double($0) / 8)) }
        let m = levels.reduce(0, +) / Float(levels.count)
        #expect(levels.allSatisfy { abs($0 - m) < m * 0.2 }, "\(levels)")
    }

    @Test func densityAddsSparks() {
        func light(_ d: Double) -> Float { brightness(pixels(onBlack(LayerContent(.embers, ["density": .number(d)])))) }
        #expect(light(120) > light(20) * 3)
    }
}

// MARK: - Dust (lifetimes)

struct DustCase: CustomTestStringConvertible, Sendable {
    var speed: Double, lifetime: Double, density: Double, blur: Double, twinkle: Double, seed: UInt32
    var testDescription: String { "speed \(speed) lifetime \(lifetime) density \(density) blur \(blur) twinkle \(twinkle) seed \(seed)" }
}

@Suite struct DustTests {
    static let cases = [
        DustCase(speed: 0.02, lifetime: 6, density: 250, blur: 0.5, twinkle: 0.6, seed: 1),
        DustCase(speed: 0.1, lifetime: 2, density: 800, blur: 1, twinkle: 1, seed: 4_242),
        // Longer than every loop but the longest.
        DustCase(speed: 0, lifetime: 15, density: 20, blur: 0, twinkle: 0, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: DustCase, timing: (Double, Int)) {
        let d = LayerContent(.dust, [
            "speed": .number(c.speed), "lifetime": .number(c.lifetime), "density": .number(c.density),
            "blur": .number(c.blur), "twinkle": .number(c.twinkle), "size": .number(0.008),
        ])
        expectLoops(d, seed: c.seed, timing: timing)
    }

    @Test func driftsTheWayOfItsDirection() {
        // 0.1 frame heights/s for a second is 11 pixels at 108 high; to the right.
        let d = LayerContent(.dust, ["speed": .number(0.1), "angle": .number(0), "lifetime": .number(10),
                                     "depth": .number(0), "sway": .number(0), "twinkle": .number(0),
                                     "size": .number(0.008), "blur": .number(0), "density": .number(800)])
        let p = onBlack(d, seed: 4)
        let pl = plan(p, 20)
        let a = renderer.renderPixels(p, phase: 0.3, plan: pl, width: 192, height: 108)
        let b = renderer.renderPixels(p, phase: 0.3 + 1.0 / 20, plan: pl, width: 192, height: 108)
        let right = shiftedDiff(a, b, dx: 11, dy: 0), left = shiftedDiff(a, b, dx: -11, dy: 0)
        #expect(right < left * 0.6, "right \(right) left \(left)")
    }

    @Test func blurSpreadsNearMotes() {
        // Blurred motes are wider: fewer pixels near black, the same light overall, roughly.
        func px(_ blur: Double) -> [SIMD4<Float>] {
            pixels(onBlack(LayerContent(.dust, ["blur": .number(blur), "depth": .number(0), "twinkle": .number(0),
                                                "size": .number(0.006)]), seed: 3))
        }
        func lit(_ v: [SIMD4<Float>]) -> Int { v.filter { $0.x > 0.02 }.count }
        let sharp = px(0), soft = px(1)
        #expect(lit(soft) > lit(sharp) * 3 / 2, "lit \(lit(sharp)) vs \(lit(soft))")
    }

    @Test func shimmerChangesBrightnessOverTime() {
        // With no drift, sway or lifetimes worth noticing, frames differ more with shimmer.
        func change(_ twinkle: Double) -> Double {
            let p = onBlack(LayerContent(.dust, ["twinkle": .number(twinkle), "speed": .number(0), "sway": .number(0),
                                                 "lifetime": .number(15)]), seed: 2)
            return LoopCheck.meanAbsDiff(pixels(p, phase: 0.3), pixels(p, phase: 0.35))
        }
        #expect(change(1) > change(0) * 2)
    }
}

// MARK: - Bokeh (lifetimes)

struct BokehCase: CustomTestStringConvertible, Sendable {
    var shape: String, speed: Double, lifetime: Double, size: Double, softness: Double, seed: UInt32
    var testDescription: String { "\(shape) speed \(speed) lifetime \(lifetime) size \(size) softness \(softness) seed \(seed)" }
}

@Suite struct BokehTests {
    static let cases = [
        BokehCase(shape: "circle", speed: 0.015, lifetime: 8, size: 0.06, softness: 0.3, seed: 1),
        BokehCase(shape: "hexagon", speed: 0.08, lifetime: 3, size: 0.15, softness: 1, seed: 31_337),
        // Small, sharp and longer-lived than every loop. Not the smallest size:
        // hard-edged discs under 2 pixels across in the check's 192 × 108
        // render step unevenly through pixels, which the continuity check
        // reads as noise (the join was in the loop's normal range).
        BokehCase(shape: "circle", speed: 0, lifetime: 20, size: 0.03, softness: 0.05, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: BokehCase, timing: (Double, Int)) {
        let b = LayerContent(.bokeh, [
            "shape": .choice(c.shape), "speed": .number(c.speed), "lifetime": .number(c.lifetime),
            "size": .number(c.size), "softness": .number(c.softness), "density": .number(30),
        ])
        expectLoops(b, seed: c.seed, timing: timing)
    }

    /// Large, still, steady discs, all at one depth.
    func px(_ s: [String: ParamValue]) -> [SIMD4<Float>] {
        var settings: [String: ParamValue] = ["depth": .number(0), "twinkle": .number(0), "speed": .number(0),
                                              "size": .number(0.12), "density": .number(10)]
        for (k, v) in s { settings[k] = v }
        return pixels(onBlack(LayerContent(.bokeh, settings), seed: 5), phase: 0.5)
    }

    @Test func hexagonDiffersFromCircle() {
        let circle = px(["shape": .choice("circle")]), hex = px(["shape": .choice("hexagon")])
        #expect(LoopCheck.meanAbsDiff(circle, hex) > 0.002)
        // Same places and colours: only the outlines differ, so most pixels match.
        #expect(zip(circle, hex).filter { $0 == $1 }.count > circle.count / 2)
    }

    @Test func edgeBrightensTheRim() {
        // Brightest pixels: with a strong edge the brightest are on the rims,
        // so the brightest value rises relative to the average.
        func peakOverMean(_ edge: Double) -> Float {
            let v = px(["edge": .number(edge), "softness": .number(0.1)]).map(\.x)
            let lit = v.filter { $0 > 0.02 }
            return v.max()! / (lit.reduce(0, +) / Float(lit.count))
        }
        #expect(peakOverMean(1) > peakOverMean(0) * 1.2)
    }

    @Test func softnessSoftensTheEdge() {
        func roughness(_ softness: Double) -> Float {
            let v = px(["softness": .number(softness), "edge": .number(0)])
            var s: Float = 0
            for i in 1..<v.count where i % 192 != 0 { s += abs(v[i].x - v[i - 1].x) }
            return s
        }
        #expect(roughness(0.05) > roughness(1) * 1.3)
    }

    @Test func discsFadeInAndOut() {
        // A disc's brightness changes over its life even without shimmer or drift.
        let p = onBlack(LayerContent(.bokeh, ["twinkle": .number(0), "speed": .number(0), "sway": .number(0),
                                              "lifetime": .number(3)]), seed: 8)
        #expect(LoopCheck.meanAbsDiff(pixels(p, phase: 0.2), pixels(p, phase: 0.25)) > 1e-3)
    }
}

// MARK: - Starfield (flow)

struct StarsCase: CustomTestStringConvertible, Sendable {
    var cycles: Int, angle: Double, density: Double, glint: Double, twinkle: Double, seed: UInt32
    var testDescription: String { "\(cycles) cycles angle \(angle) density \(density) glint \(glint) twinkle \(twinkle) seed \(seed)" }
}

@Suite struct StarsTests {
    static let cases = [
        StarsCase(cycles: 1, angle: 180, density: 300, glint: 0.4, twinkle: 0.5, seed: 1),
        StarsCase(cycles: 3, angle: 30, density: 1000, glint: 1, twinkle: 1, seed: 31_337),
        StarsCase(cycles: 2, angle: 270, density: 20, glint: 0, twinkle: 0, seed: .max),
    ]

    @Test(arguments: cases, continuousTimings)
    func loopsAndIsContinuous(c: StarsCase, timing: (Double, Int)) {
        let st = LayerContent(.stars, [
            "speed": .number(continuousSpeed(.stars, cycles: c.cycles, duration: timing.0)),
            "angle": .number(c.angle), "density": .number(c.density), "glint": .number(c.glint),
            "twinkle": .number(c.twinkle), "size": .number(0.006),
        ])
        let p = project(st, seed: c.seed)
        #expect(p.loopPlan(timing: LoopTiming(duration: timing.0, fps: timing.1)).cycles(for: p.layers[1].id) == c.cycles)
        expectLoops(st, seed: c.seed, timing: timing)
    }

    @Test func stillStarsStillTwinkle() {
        // At speed 0 the field doesn't travel and doesn't set the length,
        // but twinkling and lifetimes keep it alive, and it still loops.
        let st = LayerContent(.stars, ["speed": .number(0), "size": .number(0.006), "twinkle": .number(1)])
        #expect(project(st).loopPlan(fps: 30).cycles.isEmpty)
        expectLoops(st, seed: 3, timing: (10, 30), moves: true)
    }

    @Test func glintAddsArms() {
        func lit(_ glint: Double) -> Int {
            pixels(onBlack(LayerContent(.stars, ["glint": .number(glint), "size": .number(0.006), "twinkle": .number(0)]),
                           seed: 2)).filter { $0.x > 0.02 }.count
        }
        #expect(lit(1) > lit(0) * 6 / 5)
    }

    @Test func twinkleChangesBrightnessOverTime() {
        func change(_ twinkle: Double) -> Double {
            let p = onBlack(LayerContent(.stars, ["twinkle": .number(twinkle), "speed": .number(0), "size": .number(0.006)]),
                            seed: 2)
            return LoopCheck.meanAbsDiff(pixels(p, phase: 0.3), pixels(p, phase: 0.33))
        }
        #expect(change(1) > change(0) * 2)
    }
}

// MARK: - Lens flare / light leak (wander)

struct FlareCase: CustomTestStringConvertible, Sendable {
    var look: String, speed: Double, drift: Double, seed: UInt32
    var testDescription: String { "\(look) speed \(speed) drift \(drift) seed \(seed)" }
}

@Suite struct FlareTests {
    static let cases = [
        FlareCase(look: "flare", speed: 0.04, drift: 0.12, seed: 1),
        FlareCase(look: "flare", speed: 0.3, drift: 0.5, seed: 4_242),
        FlareCase(look: "leak", speed: 0.04, drift: 0.12, seed: 1),
        FlareCase(look: "leak", speed: 0.3, drift: 0.5, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: FlareCase, timing: (Double, Int)) {
        let f = LayerContent(.flare, ["look": .choice(c.look), "speed": .number(c.speed), "drift": .number(c.drift),
                                      "count": .number(4)])
        expectLoops(f, seed: c.seed, timing: timing)
    }

    @Test(arguments: ["flare", "leak"])
    func stillWithoutSpeed(look: String) {
        expectLoops(LayerContent(.flare, ["look": .choice(look), "speed": .number(0)]), seed: 2, timing: (10, 30), moves: false)
    }

    /// Brightest pixel, as (x, y) in a 192 × 108 frame.
    func brightest(_ px: [SIMD4<Float>]) -> (Int, Int) {
        let i = px.indices.max { px[$0].x + px[$0].y + px[$0].z < px[$1].x + px[$1].y + px[$1].z }!
        return (i % 192, i / 192)
    }

    @Test func sourceSitsAtItsOrigin() {
        // Source 0.5 frame heights right of the middle (x 0.5 + 0.5 × 9/16)
        // and 0.25 up: pixel (96 + 54, 54 - 27), give or take the drift.
        let f = LayerContent(.flare, ["x": .number(0.78125), "y": .number(0.75), "drift": .number(0),
                                      "ghosts": .number(0)])
        let (x, y) = brightest(pixels(onBlack(f), phase: 0.4))
        #expect(abs(x - 150) <= 2 && abs(y - 27) <= 2, "brightest at \(x), \(y)")
    }

    @Test func ghostsLieOnTheLineThroughTheMiddle() {
        // Source top left, 0.6 frame heights left of the middle and 0.3 up
        // (x 0.5 - 0.6 × 9/16, y 0.8): the light the ghosts add lies along
        // the line from the source through the middle, within a ghost's
        // radius (0.11) of it.
        func px(_ ghosts: Double) -> [SIMD4<Float>] {
            pixels(onBlack(LayerContent(.flare, ["x": .number(0.1625), "y": .number(0.8), "drift": .number(0),
                                                 "ghosts": .number(ghosts), "streak": .number(0)]), seed: 3))
        }
        let with = px(10), without = px(0)
        var near: Float = 0, all: Float = 0
        for y in 0..<108 {
            for x in 0..<192 {
                let added = max(0, with[y * 192 + x].x - without[y * 192 + x].x)
                let fx = (Float(x) + 0.5 - 96) / 108, fy = -(Float(y) + 0.5 - 54) / 108
                let offLine = abs(0.3 * fx + 0.6 * fy) / (0.6 * 0.6 + 0.3 * 0.3).squareRoot()
                all += added
                if offLine < 0.13 { near += added }
            }
        }
        #expect(all > 5)
        #expect(near > all * 0.9, "\(near) of \(all) near the line")
    }

    @Test func leakComesFromTheSides() {
        let px = pixels(onBlack(LayerContent(.flare, ["look": .choice("leak"), "drift": .number(0)]), seed: 5))
        func colMean(_ xs: Range<Int>) -> Float {
            var s: Float = 0
            for y in 0..<108 { for x in xs { s += px[y * 192 + x].x } }
            return s / Float(108 * xs.count)
        }
        #expect(colMean(0..<20) > colMean(86..<106) * 2)
        #expect(colMean(172..<192) > colMean(86..<106) * 2)
    }

    @Test(arguments: ["flare", "leak"])
    func intensityZeroLeavesTheBackground(look: String) {
        let px = pixels(onBlack(LayerContent(.flare, ["look": .choice(look), "intensity": .number(0)])))
        #expect(px.allSatisfy { $0.x < 1e-4 && $0.y < 1e-4 && $0.z < 1e-4 })
    }
}

// MARK: - All particle types

@Suite struct ParticleTypeTests {
    static let types: [LayerType] = [.snow, .embers, .dust, .bokeh, .stars, .flare]

    @Test(arguments: types.map(\.id))
    func defaultsLoopInEveryBlendMode(id: String) throws {
        let type = try #require(LayerTypes.find(id))
        for mode in BlendMode.allCases {
            var p = project(LayerContent(type), seed: 6)
            p.layers[1].blendMode = mode
            let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: 20, fps: 30))
            #expect(r.passes, "\(mode): \(r)")
        }
    }

    @Test(arguments: types.map(\.id))
    func sameInputsGiveSameFrame(id: String) throws {
        let p = project(LayerContent(try #require(LayerTypes.find(id))), seed: 9)
        #expect(pixels(p, phase: 0.61) == pixels(p, phase: 0.61))
    }

    @Test(arguments: types.map(\.id))
    func defaultsLoopAtOtherFrameRatesAndSeeds(id: String) throws {
        let type = try #require(LayerTypes.find(id))
        for (seed, fps) in [(UInt32(11), 24), (12, 25), (13, 50), (14, 60)] {
            let r = LoopCheck.run(renderer: renderer, project: project(LayerContent(type), seed: seed),
                                  plan: project(LayerContent(type), seed: seed).loopPlan(fps: fps))
            #expect(r.passes, "seed \(seed) at \(fps) fps: \(r)")
        }
    }
}
