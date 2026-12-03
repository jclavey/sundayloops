import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// Loop, continuity and behaviour tests for the particle core
// (`Shaders/Particles.h`), through its first two types: snow (flow, with
// lifetimes to hide the repeat) and embers (lifetimes with drift).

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

// MARK: - All particle types

@Suite struct ParticleTypeTests {
    static let types: [LayerType] = [.snow, .embers]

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
