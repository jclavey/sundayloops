import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// MARK: - Picture (an image over the background, continuous movement)

struct PictureCase: CustomTestStringConvertible, Sendable {
    var file: String
    var fit: String
    var movement: String
    var cycles: Int
    var amount: Double
    var rotation: Double
    var seed: UInt32
    var testDescription: String { "\(file) \(fit) \(movement) \(cycles) cycles amount \(amount) rotation \(rotation) seed \(seed)" }
}

/// A dark gradient with the picture on top at full opacity, normal blend.
private func pictureProject(_ settings: [String: ParamValue], seed: UInt32 = 5, opacity: Double = 1) -> Project {
    var bg = LayerContent(.gradient)
    bg.set("colors", [RGB(hex: "#101820")!, RGB(hex: "#303840")!])
    var p = Project(name: "T", layers: [Layer(name: "Background", content: bg)])
    p.addLayer(Layer(name: "Picture", opacity: opacity, blendMode: .normal, seed: seed, content: LayerContent(.picture, settings)))
    return p
}

private func pixel(_ px: [SIMD4<Float>], _ width: Int, _ height: Int, x: Double, y: Double) -> SIMD3<Float> {
    // x across from the left, y up from the bottom, 0..1.
    let i = min(Int(y.flipped * Double(height)), height - 1) * width + min(Int(x * Double(width)), width - 1)
    return SIMD3(px[i].x, px[i].y, px[i].z)
}

private extension Double { var flipped: Double { 1 - self } }

@Suite struct PictureTests {
    static let cases = [
        PictureCase(file: "logo.png", fit: "placed", movement: "bob", cycles: 1, amount: 0.4, rotation: 0, seed: 9),
        PictureCase(file: "logo.png", fit: "placed", movement: "drift", cycles: -3, amount: 1, rotation: 30, seed: 1),
        PictureCase(file: "detail.png", fit: "placed", movement: "pulse", cycles: 2, amount: 1, rotation: -15, seed: 77),
        PictureCase(file: "logo.png", fit: "placed", movement: "rock", cycles: 5, amount: 0.7, rotation: 0, seed: 123456),
        PictureCase(file: "detail.png", fit: "fill", movement: "drift", cycles: 1, amount: 0.5, rotation: 0, seed: 3),
        PictureCase(file: "logo.png", fit: "fill", movement: "rock", cycles: -2, amount: 1, rotation: 0, seed: 4),
        PictureCase(file: "logo.png", fit: "placed", movement: "bob", cycles: 0, amount: 1, rotation: 10, seed: 5),
        PictureCase(file: "logo.png", fit: "placed", movement: "breathe", cycles: 3, amount: 0.8, rotation: 20, seed: 6),
        PictureCase(file: "detail.png", fit: "fill", movement: "breathe", cycles: -1, amount: 1, rotation: 0, seed: 7),
    ]

    @Test(arguments: cases, [(10.0, 24), (17.3, 60), (60.0, 30)])
    func loopsAndIsContinuous(c: PictureCase, timing: (Double, Int)) {
        let t = LoopTiming(duration: timing.0, fps: timing.1)
        let p = pictureProject([
            "image": .choice(c.file), "fit": .choice(c.fit), "movement": .choice(c.movement),
            "amount": .number(c.amount), "rotation": .number(c.rotation), "size": .number(0.6),
            // Cycles per minute that fit exactly `cycles` into the loop.
            "speed": .number(Double(c.cycles) * 60 / t.duration),
        ], seed: c.seed)
        #expect(p.loopPlan(timing: t).cycles(for: p.layers[1].id) == abs(c.cycles))
        let r = LoopCheck.run(renderer: imageRenderer(), project: p, timing: t)
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(r.isStill == (c.cycles == 0), "\(r)")
    }

    @Test func keepsTransparency() {
        let r = imageRenderer()
        let base = pictureProject([:])
        let without = r.renderPixels(Project(name: "T", layers: [base.layers[0]]), phase: 0, plan: plan(base, 10), width: 192, height: 108)
        // The logo is 2:1, 0.6 frame heights tall, in the middle: the disc
        // fills its left half, the half-transparent square its right half.
        let p = pictureProject(["image": .choice("logo.png"), "size": .number(0.6)])
        let px = r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        // Corners: just the background.
        for (x, y) in [(0.02, 0.02), (0.98, 0.98), (0.1, 0.5)] {
            #expect(simd_length(pixel(px, 192, 108, x: x, y: y) - pixel(without, 192, 108, x: x, y: y)) < 1e-5, "\(x), \(y)")
        }
        // The disc's middle: white.
        let disc = pixel(px, 192, 108, x: 0.5 - 0.3 / 1.7778, y: 0.5)
        #expect(simd_length(disc - SIMD3(1, 1, 1)) < 0.01, "\(disc)")
        // The square's middle: half red over the background.
        let sq = pixel(px, 192, 108, x: 0.5 + 0.3 / 1.7778, y: 0.5)
        let under = pixel(without, 192, 108, x: 0.5 + 0.3 / 1.7778, y: 0.5)
        let expected = 0.5 * under + 0.5 * SIMD3<Float>(1, 0, 0)
        #expect(simd_length(sq - expected) < 0.02, "\(sq) expected \(expected)")
    }

    @Test func placedWhereAsked() {
        let r = imageRenderer()
        let p = pictureProject(["image": .choice("red.png"), "x": .number(0.2), "y": .number(0.75), "size": .number(0.2)])
        let px = r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        let at = pixel(px, 192, 108, x: 0.2, y: 0.75)
        #expect(at.x > 0.99 && at.y < 0.01, "\(at)")
        let middle = pixel(px, 192, 108, x: 0.5, y: 0.5)
        #expect(middle.x < 0.3, "\(middle)")
        // Rotated 45°, the square's corner reaches further up than its edge did.
        let q = pictureProject(["image": .choice("red.png"), "x": .number(0.2), "y": .number(0.75), "size": .number(0.2),
                                "rotation": .number(45)])
        let qx = r.renderPixels(q, phase: 0, plan: plan(q, 10), width: 192, height: 108)
        let above = pixel(qx, 192, 108, x: 0.2, y: 0.75 + 0.125)
        #expect(above.x > 0.9, "\(above)")
        #expect(pixel(px, 192, 108, x: 0.2, y: 0.75 + 0.125).x < 0.3)
    }

    @Test(arguments: ["drift", "rock", "bob", "pulse"], ["edged-wide.png", "edged-tall.png"])
    func fillFrameAlwaysCovers(movement: String, file: String) {
        // Filling the frame, the image covers it even at the furthest shift
        // or tilt. The images have a transparent edge, which clamping repeats,
        // so any shortfall shows the dark background. Only the frame's
        // outermost pixels may touch the edge, at the furthest point.
        let r = imageRenderer()
        let p = pictureProject(["image": .choice(file), "fit": .choice("fill"), "movement": .choice(movement),
                                "amount": .number(1), "speed": .number(6)])
        let pl = plan(p, 10)
        let (w, h) = (160, 90)
        for k in 0..<32 {
            let px = r.renderPixels(p, phase: Double(k) / 32, plan: pl, width: w, height: h)
            var uncovered = 0
            for y in 2..<(h - 2) { for x in 2..<(w - 2) where px[y * w + x].z < 0.6 { uncovered += 1 } }
            #expect(uncovered == 0, "\(movement) \(file) phase \(k)/32: \(uncovered) pixels uncovered")
        }
    }

    @Test func oneColourKeepsTheShape() {
        let r = imageRenderer()
        let gold = RGB(hex: "#CEA753")!
        let p = pictureProject(["image": .choice("logo.png"), "size": .number(0.6), "treatment": .choice("color"),
                                "color": .colors([gold])])
        let px = r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        let disc = pixel(px, 192, 108, x: 0.5 - 0.3 / 1.7778, y: 0.5)
        #expect(abs(Double(disc.x) - gold.r) < 0.01 && abs(Double(disc.y) - gold.g) < 0.01 && abs(Double(disc.z) - gold.b) < 0.01, "\(disc)")
        let corner = pixel(px, 192, 108, x: 0.02, y: 0.02)
        #expect(corner.x < 0.15, "\(corner)")
    }

    @Test func movementMoves() {
        // Each movement changes the picture between quarter cycles, by
        // roughly the right kind of change.
        let r = imageRenderer()
        for movement in ["bob", "drift", "pulse", "rock", "breathe"] {
            let p = pictureProject(["image": .choice("logo.png"), "movement": .choice(movement), "amount": .number(1),
                                    "speed": .number(6), "size": .number(0.5)])
            let pl = plan(p, 10)
            let a = r.renderPixels(p, phase: 0, plan: pl, width: 192, height: 108)
            let b = r.renderPixels(p, phase: 0.25, plan: pl, width: 192, height: 108)   // a quarter cycle
            #expect(LoopCheck.meanAbsDiff(a, b) > 0.002, "\(movement)")
        }
    }

    @Test func breatheFadesInPlace() {
        // Breathe fades the picture's coverage, never moves it: at its
        // faintest (amount 1: 30%), every pixel is 30% of the way from the
        // background to the picture at full strength.
        let r = imageRenderer()
        var p = pictureProject(["image": .choice("logo.png"), "movement": .choice("breathe"), "amount": .number(1),
                                "speed": .number(6), "size": .number(0.5)])
        let pl = plan(p, 10)
        let faint = r.renderPixels(p, phase: 0.25, plan: pl, width: 192, height: 108)   // sine at its peak
        let full = r.renderPixels(p, phase: 0.75, plan: pl, width: 192, height: 108)    // and its trough
        p.layers[1].isVisible = false
        let below = r.renderPixels(p, phase: 0.25, plan: pl, width: 192, height: 108)
        var worst: Float = 0
        for i in faint.indices {
            let want = below[i] + 0.3 * (full[i] - below[i])
            worst = max(worst, simd_reduce_max(simd_abs(faint[i] - want)))
        }
        #expect(worst < 2e-3, "\(worst)")
        #expect(LoopCheck.meanAbsDiff(faint, full) > 0.01)
    }

    @Test(arguments: ["pulse", "rock", "breathe"])
    func slowSmallMovementIsNotReportedAsStill(movement: String) {
        // A small star pulsing once in a 20s loop moves too little in half a
        // second, or from frame to frame, to measure: it must be reported as
        // very slow, not still.
        let r = imageRenderer()
        let p = pictureProject(["image": .choice("logo.png"), "movement": .choice(movement), "amount": .number(0.4),
                                "speed": .number(3), "size": .number(0.2), "y": .number(0.85)])
        let pl = p.loopPlan(timing: LoopTiming(duration: 20, fps: 30))
        #expect(pl.cycles(for: p.layers[1].id) == 1)
        let m = MotionMeasure.run(renderer: r, project: MotionMeasure.solo(p, layer: 1), plan: pl)
        #expect(!m.isStill, "\(movement): \(m.summary)")
        #expect(!m.summary.hasPrefix("still"), "\(movement): \(m.summary)")
        let c = LoopCheck.run(renderer: r, project: MotionMeasure.solo(p, layer: 1), plan: pl)
        #expect(c.passes && !c.isStillOverLoop, "\(movement): \(c)")
    }

    @Test func transparentImagesAsABackgroundShowBlack() {
        // The image background ignores alpha: transparent parts show black,
        // as they did when textures were flattened onto black.
        let r = imageRenderer()
        let p = project(LayerContent(.image, ["image": .choice("logo.png"), "darken": .number(0), "speed": .number(0)]))
        let px = r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        let corner = pixel(px, 192, 108, x: 0.01, y: 0.01)
        #expect(simd_length(corner) < 0.01, "\(corner)")
    }

    @Test func kernelBindsTheImageByName() {
        #expect(renderer.layerParamProblems()["picture"] == nil)
    }
}
