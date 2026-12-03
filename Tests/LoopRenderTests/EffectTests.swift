import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// Loop, continuity and behaviour tests for the effects: blurry blobs, light
// streaks, aurora / silk waves, light rays and soft fog. (Morphing colour's
// are in LoopRenderTests.swift.)

let wanderTimings: [(Double, Int)] = [(5.5, 24), (20.0, 60), (60.0, 25)]
let continuousTimings: [(Double, Int)] = [(10.0, 24), (17.3, 60), (60.0, 30)]

/// A project with only a black background and the layer, at full opacity.
func onBlack(_ content: LayerContent, seed: UInt32 = 1, blend: BlendMode = .screen) -> Project {
    let bg = LayerContent(.solid, ["colors": .colors([RGB(0, 0, 0)])])
    return Project(name: "T", layers: [
        Layer(name: "BG", content: bg),
        Layer(name: "FX", opacity: 1, blendMode: blend, seed: seed, content: content),
    ])
}

func pixels(_ p: Project, phase: Double = 0.3, width: Int = 192, height: Int = 108) -> [SIMD4<Float>] {
    renderer.renderPixels(p, phase: phase, plan: plan(p, 20), width: width, height: height)
}

/// Mean brightness of rows `rows` (0 is the top).
func rowMean(_ px: [SIMD4<Float>], width: Int, rows: Range<Int>) -> Float {
    var s: Float = 0
    for y in rows { for x in 0..<width { let v = px[y * width + x]; s += (v.x + v.y + v.z) / 3 } }
    return s / Float(rows.count * width)
}

func brightness(_ px: [SIMD4<Float>]) -> Float { let m = mean(px); return (m.x + m.y + m.z) / 3 }

/// Every check for one layer: closes, no jump at the join, and moves (or not).
func expectLoops(_ content: LayerContent, seed: UInt32, timing: (Double, Int), moves: Bool = true,
                 sourceLocation: SourceLocation = #_sourceLocation) {
    let r = LoopCheck.run(renderer: renderer, project: project(content, seed: seed),
                          timing: LoopTiming(duration: timing.0, fps: timing.1))
    #expect(r.loopPasses, "\(r)", sourceLocation: sourceLocation)
    #expect(r.continuityPasses, "\(r)", sourceLocation: sourceLocation)
    #expect(r.isStill == !moves, "\(r)", sourceLocation: sourceLocation)
}

/// Speed that fits exactly `cycles` into the loop, for a continuous type.
func continuousSpeed(_ type: LayerType, cycles: Int, duration: Double) -> Double {
    guard case .continuous(_, let perCycle, _) = type.motion else { fatalError("\(type.id) isn't continuous") }
    return Double(cycles) * perCycle / duration
}

// MARK: - Blurry blobs (wander)

struct BlobsCase: CustomTestStringConvertible, Sendable {
    var speed: Double, count: Double, size: Double, softness: Double, seed: UInt32
    var testDescription: String { "speed \(speed) count \(count) size \(size) softness \(softness) seed \(seed)" }
}

@Suite struct BlobsTests {
    static let cases = [
        BlobsCase(speed: 0.05, count: 6, size: 0.25, softness: 0.9, seed: 1),
        BlobsCase(speed: 0.3, count: 12, size: 0.6, softness: 0.1, seed: 4_242),
        BlobsCase(speed: 0.02, count: 1, size: 0.05, softness: 0.5, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: BlobsCase, timing: (Double, Int)) {
        let b = LayerContent(.blobs, ["speed": .number(c.speed), "count": .number(c.count),
                                      "size": .number(c.size), "softness": .number(c.softness)])
        expectLoops(b, seed: c.seed, timing: timing)
    }

    @Test func stillWithoutSpeed() {
        expectLoops(LayerContent(.blobs, ["speed": .number(0)]), seed: 2, timing: (10, 30), moves: false)
    }

    @Test func seedAndCountChangeTheLayout() {
        func px(_ seed: UInt32, _ count: Double = 6) -> [SIMD4<Float>] {
            pixels(onBlack(LayerContent(.blobs, ["count": .number(count)]), seed: seed))
        }
        #expect(LoopCheck.meanAbsDiff(px(1), px(2)) > 0.005)
        #expect(LoopCheck.meanAbsDiff(px(1), px(1, 3)) > 0.005)
        #expect(px(5) == px(5))
    }

    @Test func moreAndBiggerBlobsCoverMore() {
        func cover(_ s: [String: ParamValue]) -> Float { brightness(pixels(onBlack(LayerContent(.blobs, s)), phase: 0)) }
        #expect(cover(["count": .number(12)]) > cover(["count": .number(2)]))
        #expect(cover(["size": .number(0.5)]) > cover(["size": .number(0.1)]))
    }

    @Test func softnessSoftensTheEdge() {
        // Firm blobs have steeper edges: bigger steps between neighbouring pixels.
        func roughness(_ softness: Double) -> Float {
            let px = pixels(onBlack(LayerContent(.blobs, ["softness": .number(softness), "size": .number(0.3)]), seed: 3))
            var s: Float = 0
            for i in 1..<px.count where i % 192 != 0 { s += abs(px[i].x - px[i - 1].x) }
            return s
        }
        #expect(roughness(0.1) > roughness(1) * 1.3)
    }
}

// MARK: - Light streaks (continuous)

struct StreaksCase: CustomTestStringConvertible, Sendable {
    var cycles: Int, angle: Double, length: Double, thickness: Double, density: Double, seed: UInt32
    var testDescription: String {
        "\(cycles) cycles angle \(angle) length \(length) thickness \(thickness) density \(density) seed \(seed)"
    }
}

@Suite struct StreaksTests {
    static let cases = [
        StreaksCase(cycles: 1, angle: 20, length: 0.5, thickness: 0.008, density: 10, seed: 1),
        StreaksCase(cycles: 2, angle: 270, length: 1.5, thickness: 0.02, density: 4, seed: 31_337),
        StreaksCase(cycles: 3, angle: 135, length: 0.1, thickness: 0.006, density: 40, seed: .max),
    ]

    @Test(arguments: cases, continuousTimings)
    func loopsAndIsContinuous(c: StreaksCase, timing: (Double, Int)) {
        let s = LayerContent(.streaks, [
            "speed": .number(continuousSpeed(.streaks, cycles: c.cycles, duration: timing.0)),
            "angle": .number(c.angle), "length": .number(c.length),
            "thickness": .number(c.thickness), "density": .number(c.density),
        ])
        let p = project(s, seed: c.seed)
        #expect(p.loopPlan(timing: LoopTiming(duration: timing.0, fps: timing.1)).cycles(for: p.layers[1].id) == c.cycles)
        expectLoops(s, seed: c.seed, timing: timing)
    }

    @Test func densityAddsStreaks() {
        func light(_ density: Double) -> Float {
            brightness(pixels(onBlack(LayerContent(.streaks, ["density": .number(density), "thickness": .number(0.01)]))))
        }
        #expect(light(30) > light(5) * 2)
    }

    @Test func streaksRunAlongTheirAngle() {
        // Horizontal streaks: brightness varies much more down the frame than across it.
        let p = onBlack(LayerContent(.streaks, ["angle": .number(0), "length": .number(1.5), "thickness": .number(0.01)]))
        let px = pixels(p, width: 192, height: 108)
        func colMean(_ x: Int) -> Float { (0..<108).map { px[$0 * 192 + x].x }.reduce(0, +) / 108 }
        func rowM(_ y: Int) -> Float { rowMean(px, width: 192, rows: y..<(y + 1)) }
        func spread(_ v: [Float]) -> Float { v.max()! - v.min()! }
        #expect(spread((0..<108).map(rowM)) > 2 * spread(stride(from: 0, to: 192, by: 1).map(colMean)))
    }

    @Test func seedChangesTheLanes() {
        let a = pixels(onBlack(LayerContent(.streaks), seed: 1)), b = pixels(onBlack(LayerContent(.streaks), seed: 2))
        #expect(LoopCheck.meanAbsDiff(a, b) > 0.001)
    }
}

// MARK: - Aurora / silk waves (wander)

struct AuroraCase: CustomTestStringConvertible, Sendable {
    var look: String, speed: Double, bands: Double, height: Double, waves: Double, seed: UInt32
    var testDescription: String { "\(look) speed \(speed) bands \(bands) height \(height) waves \(waves) seed \(seed)" }
}

@Suite struct AuroraTests {
    static let cases = [
        AuroraCase(look: "silk", speed: 0.04, bands: 3, height: 0.15, waves: 0.8, seed: 1),
        AuroraCase(look: "aurora", speed: 0.3, bands: 6, height: 0.4, waves: 3, seed: 777),
        AuroraCase(look: "silk", speed: 0.02, bands: 1, height: 0, waves: 0.2, seed: .max),
        AuroraCase(look: "aurora", speed: 0.1, bands: 2, height: 0.1, waves: 1.5, seed: 12),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: AuroraCase, timing: (Double, Int)) {
        let a = LayerContent(.aurora, ["look": .choice(c.look), "speed": .number(c.speed), "bands": .number(c.bands),
                                       "height": .number(c.height), "waves": .number(c.waves)])
        expectLoops(a, seed: c.seed, timing: timing)
    }

    @Test func stillWithoutSpeed() {
        expectLoops(LayerContent(.aurora, ["speed": .number(0)]), seed: 2, timing: (10, 30), moves: false)
    }

    @Test(arguments: ["silk", "aurora"])
    func positionMovesTheBands(look: String) {
        func px(_ pos: Double) -> [SIMD4<Float>] {
            pixels(onBlack(LayerContent(.aurora, ["look": .choice(look), "position": .number(pos), "height": .number(0.05)])))
        }
        let up = px(0.3), down = px(-0.3)
        #expect(rowMean(up, width: 192, rows: 0..<54) > rowMean(up, width: 192, rows: 54..<108))
        #expect(rowMean(down, width: 192, rows: 54..<108) > rowMean(down, width: 192, rows: 0..<54))
    }

    @Test func looksDifferAndSeedMatters() {
        let silk = pixels(onBlack(LayerContent(.aurora, ["look": .choice("silk")])))
        let aurora = pixels(onBlack(LayerContent(.aurora, ["look": .choice("aurora")])))
        #expect(LoopCheck.meanAbsDiff(silk, aurora) > 0.005)
        #expect(LoopCheck.meanAbsDiff(silk, pixels(onBlack(LayerContent(.aurora), seed: 9))) > 0.005)
    }

    @Test func sameWithAnyThreadgroupColumn() {
        // The curves are shared per threadgroup column. A frame whose width
        // isn't a multiple of 16 still has to be continuous across columns.
        let px = pixels(onBlack(LayerContent(.aurora, ["thickness": .number(0.1)])), width: 203, height: 97)
        var worst: Float = 0
        for y in 0..<97 {
            for x in 1..<203 {
                worst = max(worst, abs(px[y * 203 + x].x - px[y * 203 + x - 1].x))
            }
        }
        #expect(worst < 0.2, "largest step between neighbouring pixels: \(worst)")
    }
}

// MARK: - Light rays (wander)

struct RaysCase: CustomTestStringConvertible, Sendable {
    var speed: Double, originX: Double, originY: Double, spread: Double, count: Double, seed: UInt32
    var testDescription: String {
        "speed \(speed) origin \(originX),\(originY) spread \(spread) count \(count) seed \(seed)"
    }
}

@Suite struct RaysTests {
    static let cases = [
        RaysCase(speed: 0.05, originX: 0.5, originY: 0.7, spread: 70, count: 12, seed: 1),
        RaysCase(speed: 0.3, originX: 0, originY: 0, spread: 360, count: 40, seed: 55),
        RaysCase(speed: 0.02, originX: -1.5, originY: -1, spread: 10, count: 3, seed: .max),
    ]

    @Test(arguments: cases, wanderTimings)
    func loopsAndIsContinuous(c: RaysCase, timing: (Double, Int)) {
        // The third case's narrow fan from off-frame needs aiming into the frame.
        let r = LayerContent(.rays, ["speed": .number(c.speed), "originX": .number(c.originX),
                                     "originY": .number(c.originY), "spread": .number(c.spread),
                                     "count": .number(c.count), "angle": .number(c.originX < -1 ? 30 : 240)])
        expectLoops(r, seed: c.seed, timing: timing)
    }

    @Test func stillWithoutSpeed() {
        expectLoops(LayerContent(.rays, ["speed": .number(0)]), seed: 2, timing: (10, 30), moves: false)
    }

    @Test func shinesOnlyWithinTheFan() {
        // From the middle, pointing down, 60° wide: the top half stays dark
        // apart from the glow at the source.
        let p = onBlack(LayerContent(.rays, ["originX": .number(0), "originY": .number(0), "angle": .number(270),
                                             "spread": .number(60), "reach": .number(3)]))
        let px = pixels(p)
        #expect(rowMean(px, width: 192, rows: 0..<40) < 0.002)
        #expect(rowMean(px, width: 192, rows: 70..<108) > 0.02)
    }

    @Test func intensityZeroLeavesTheBackground() {
        #expect(brightness(pixels(onBlack(LayerContent(.rays, ["intensity": .number(0)])))) == 0)
    }
}

// MARK: - Soft fog (continuous)

struct FogCase: CustomTestStringConvertible, Sendable {
    var cycles: Int, scale: Double, height: Double, density: Double, seed: UInt32
    var testDescription: String { "\(cycles) cycles scale \(scale) height \(height) density \(density) seed \(seed)" }
}

@Suite struct FogTests {
    static let cases = [
        FogCase(cycles: 1, scale: 1.5, height: 0.6, density: 0.6, seed: 1),
        FogCase(cycles: -2, scale: 4, height: 1.5, density: 1, seed: 8_080),
        FogCase(cycles: 1, scale: 0.5, height: 0.2, density: 0.3, seed: .max),
        FogCase(cycles: 0, scale: 1.2, height: 0.8, density: 0.8, seed: 3),
    ]

    @Test(arguments: cases, continuousTimings)
    func loopsAndIsContinuous(c: FogCase, timing: (Double, Int)) {
        let f = LayerContent(.fog, [
            "speed": .number(continuousSpeed(.fog, cycles: c.cycles, duration: timing.0)),
            "scale": .number(c.scale), "height": .number(c.height), "density": .number(c.density),
        ])
        let p = project(f, seed: c.seed)
        #expect(p.loopPlan(timing: LoopTiming(duration: timing.0, fps: timing.1)).cycles(for: p.layers[1].id) == abs(c.cycles))
        expectLoops(f, seed: c.seed, timing: timing, moves: c.cycles != 0)
    }

    @Test func liesLow() {
        let px = pixels(onBlack(LayerContent(.fog, ["height": .number(0.5), "density": .number(1)])))
        #expect(rowMean(px, width: 192, rows: 0..<40) < 0.001)
        #expect(rowMean(px, width: 192, rows: 80..<108) > 0.05)
    }

    @Test func densityZeroLeavesTheBackground() {
        #expect(brightness(pixels(onBlack(LayerContent(.fog, ["density": .number(0)])))) == 0)
    }

    @Test func driftsTheWayOfItsSpeed() {
        // Over a small step, fog moving right matches the earlier frame
        // shifted right, and better than shifted left.
        func shiftError(_ speed: Double, by dx: Int) -> Double {
            let p = onBlack(LayerContent(.fog, ["speed": .number(speed), "height": .number(1.5), "density": .number(1)]))
            let pl = p.loopPlan(timing: LoopTiming(duration: 40, fps: 60))
            let w = 192, h = 108
            let a = renderer.renderPixels(p, phase: 0.2, plan: pl, width: w, height: h)
            let b = renderer.renderPixels(p, phase: 0.2 + 0.5 / 40, plan: pl, width: w, height: h)   // half a second
            var s = 0.0, n = 0
            for y in 0..<h { for x in 20..<(w - 20) { s += Double(abs(b[y * w + x].x - a[y * w + x - dx].x)); n += 1 } }
            return s / Double(n)
        }
        // 0.2 frame heights/s for half a second is about 11 pixels at 108 high.
        #expect(shiftError(0.2, by: 11) < shiftError(0.2, by: -11))
        #expect(shiftError(-0.2, by: -11) < shiftError(-0.2, by: 11))
    }
}

// MARK: - All effects

@Suite struct EffectTypeTests {
    static let effects: [LayerType] = [.blobs, .streaks, .aurora, .rays, .fog]

    @Test(arguments: effects.map(\.id))
    func defaultsLoopInEveryBlendMode(id: String) throws {
        let type = try #require(LayerTypes.find(id))
        for mode in BlendMode.allCases {
            var p = project(LayerContent(type), seed: 6)
            p.layers[1].blendMode = mode
            let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: 20, fps: 30))
            #expect(r.passes, "\(mode): \(r)")
        }
    }

    @Test(arguments: effects.map(\.id))
    func sameInputsGiveSameFrame(id: String) throws {
        let p = project(LayerContent(try #require(LayerTypes.find(id))), seed: 9)
        #expect(pixels(p, phase: 0.61) == pixels(p, phase: 0.61))
    }
}
