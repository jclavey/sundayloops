import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// MARK: - Sprites (particles drawn from an image; flow with lifetimes)

struct SpritesCase: CustomTestStringConvertible, Sendable {
    var cycles: Int, angle: Double, turn: Double, spin: Double, sway: Double, twinkle: Double, coloring: String, seed: UInt32
    var testDescription: String {
        "\(cycles) cycles angle \(angle) turn \(turn) spin \(spin) sway \(sway) twinkle \(twinkle) \(coloring) seed \(seed)"
    }
}

/// Large sprites, few of them, so each is many pixels across at test size.
private func sprites(_ settings: [String: ParamValue]) -> LayerContent {
    var all: [String: ParamValue] = ["sprite": .choice("sprite-rg.png"), "size": .number(0.08), "density": .number(10),
                                     "sizeVariety": .number(0), "depth": .number(0), "sway": .number(0), "turn": .number(0),
                                     "speed": .number(0)]
    for (k, v) in settings { all[k] = v }
    return LayerContent(.sprites, all)
}

private func isRed(_ p: SIMD4<Float>) -> Bool { p.x > 0.5 && p.y < 0.2 }
private func isGreen(_ p: SIMD4<Float>) -> Bool { p.y > 0.5 && p.x < 0.2 }

/// Red-then-green pairs over green-then-red pairs, a few pixels apart along
/// rows: high when sprites are upright (red on their left), about 1 when
/// they're turned every way.
private func uprightness(_ px: [SIMD4<Float>], width: Int = 192, height: Int = 108) -> Double {
    var rg = 0, gr = 0
    for y in 0..<height {
        for x in 0..<(width - 4) {
            let a = px[y * width + x], b = px[y * width + x + 4]
            if isRed(a) && isGreen(b) { rg += 1 }
            if isGreen(a) && isRed(b) { gr += 1 }
        }
    }
    return Double(rg + 1) / Double(gr + 1)
}

@Suite struct SpritesTests {
    static let cases = [
        SpritesCase(cycles: 1, angle: 270, turn: 0.2, spin: 0, sway: 0.015, twinkle: 0, coloring: "own", seed: 1),
        SpritesCase(cycles: 3, angle: 200, turn: 1, spin: 4, sway: 0.04, twinkle: 0.5, coloring: "tint", seed: 31_337),
        SpritesCase(cycles: 0, angle: 90, turn: 0, spin: 2, sway: 0, twinkle: 0, coloring: "own", seed: .max),
        SpritesCase(cycles: 2, angle: 45, turn: 0.5, spin: 10, sway: 0, twinkle: 1, coloring: "own", seed: 9),
    ]

    @Test(arguments: cases, continuousTimings)
    func loopsAndIsContinuous(c: SpritesCase, timing: (Double, Int)) {
        _ = imageRenderer()
        let s = LayerContent(.sprites, [
            "sprite": .choice("sprite-rg.png"),
            "speed": .number(c.cycles == 0 ? 0 : continuousSpeed(.sprites, cycles: c.cycles, duration: timing.0)),
            "angle": .number(c.angle), "turn": .number(c.turn), "spin": .number(c.spin), "sway": .number(c.sway),
            "twinkle": .number(c.twinkle), "coloring": .choice(c.coloring), "size": .number(0.04), "density": .number(40),
        ])
        let p = project(s, seed: c.seed)
        #expect(p.loopPlan(timing: LoopTiming(duration: timing.0, fps: timing.1)).cycles(for: p.layers[1].id) == c.cycles)
        // At speed 0 they still live, sway and spin, so they always move.
        expectLoops(s, seed: c.seed, timing: timing)
    }

    @Test func keepTheirOwnColours() {
        _ = imageRenderer()
        let px = pixels(onBlack(sprites([:]), seed: 3, blend: .normal))
        #expect(px.filter(isRed).count > 100)
        #expect(px.filter(isGreen).count > 100)
        // Nothing of the default tint colours (light golds, with plenty of
        // blue) shows; red and green have none. (Where the halves meet,
        // filtering makes yellow, so that isn't a sign of the tint.)
        #expect(px.allSatisfy { $0.z < 0.02 })
    }

    @Test func tintMultipliesTheImage() {
        _ = imageRenderer()
        // A white sprite takes the tint exactly: only blue.
        let blue = pixels(onBlack(sprites(["sprite": .choice("sprite-white.png"), "coloring": .choice("tint"),
                                           "colors": .colors([RGB(0, 0, 1)])]), seed: 3, blend: .normal))
        #expect(blue.contains { $0.z > 0.9 })
        #expect(blue.allSatisfy { $0.x < 0.01 && $0.y < 0.01 })
        // Tinting by white changes nothing.
        let own = pixels(onBlack(sprites([:]), seed: 3, blend: .normal))
        let white = pixels(onBlack(sprites(["coloring": .choice("tint"), "colors": .colors([RGB(1, 1, 1)])]), seed: 3, blend: .normal))
        #expect(LoopCheck.meanAbsDiff(own, white) < 1e-4)
    }

    @Test func turnAndSpinRotateThem() {
        _ = imageRenderer()
        let upright = uprightness(pixels(onBlack(sprites([:]), seed: 3, blend: .normal)))
        #expect(upright > 10, "upright \(upright)")
        let turned = uprightness(pixels(onBlack(sprites(["turn": .number(1), "density": .number(30)]), seed: 3, blend: .normal)))
        #expect(turned > 0.3 && turned < 3, "turned \(turned)")
        // Spinning from upright: a quarter of the way through a 20s loop at
        // 3 turns a minute, sprites have turned roughly a quarter to a half
        // turn (0.6–1.4× the rate, whole turns per loop), so few are upright.
        let spun = uprightness(pixels(onBlack(sprites(["spin": .number(3)]), seed: 3, blend: .normal), phase: 0.3))
        #expect(spun < upright / 3, "spun \(spun) upright \(upright)")
    }

    @Test func fallTheWayOfTheirDirection() {
        _ = imageRenderer()
        // 0.2 frame heights/s for 0.5s is about 11 pixels at 108 high.
        let s = sprites(["speed": .number(0.2), "angle": .number(270), "density": .number(30), "size": .number(0.04)])
        let p = onBlack(s, seed: 4, blend: .normal)
        let pl = plan(p, 20)
        let a = renderer.renderPixels(p, phase: 0.3, plan: pl, width: 192, height: 108)
        let b = renderer.renderPixels(p, phase: 0.3 + 0.5 / 20, plan: pl, width: 192, height: 108)
        let down = shiftedDiff(a, b, dx: 0, dy: 11), up = shiftedDiff(a, b, dx: 0, dy: -11)
        #expect(down < up * 0.5, "down \(down) up \(up)")
    }

    @Test func kernelBindsTheSpriteByName() {
        #expect(renderer.layerParamProblems()["sprites"] == nil)
    }
}
