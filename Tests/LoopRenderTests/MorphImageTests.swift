import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// MARK: - Morphing colour with an image source (the image, warped; wander)

struct MorphImageCase: CustomTestStringConvertible, Sendable {
    var file: String
    var speed: Double
    var warp: Double
    var scale: Double
    var seed: UInt32
    var testDescription: String { "\(file) speed \(speed) warp \(warp) scale \(scale) seed \(seed)" }
}

/// A dark gradient with the warped image on top at full opacity, normal blend.
private func morphImageProject(_ settings: [String: ParamValue], seed: UInt32 = 5) -> Project {
    var bg = LayerContent(.gradient)
    bg.set("colors", [RGB(hex: "#101820")!, RGB(hex: "#303840")!])
    var p = Project(name: "T", layers: [Layer(name: "Background", content: bg)])
    var all: [String: ParamValue] = ["source": .choice("image")]
    all.merge(settings) { $1 }
    p.addLayer(Layer(name: "Morph", opacity: 1, blendMode: .normal, seed: seed, content: LayerContent(.morph, all)))
    return p
}

@Suite struct MorphImageTests {
    static let cases = [
        MorphImageCase(file: "detail.png", speed: 0.05, warp: 0.8, scale: 1.6, seed: 1),
        MorphImageCase(file: "detail.png", speed: 0.3, warp: 2, scale: 6, seed: 12_345),
        MorphImageCase(file: "portrait.png", speed: 0.02, warp: 2, scale: 0.3, seed: .max),
        MorphImageCase(file: "logo.png", speed: 0.1, warp: 1.2, scale: 2.5, seed: 77),
    ]

    @Test(arguments: cases, [(5.5, 24), (20.0, 60), (60.0, 25)])
    func loopsAndIsContinuous(c: MorphImageCase, timing: (Double, Int)) {
        let p = morphImageProject(["image": .choice(c.file), "speed": .number(c.speed), "warp": .number(c.warp),
                                   "scale": .number(c.scale)], seed: c.seed)
        let r = LoopCheck.run(renderer: imageRenderer(), project: p, timing: LoopTiming(duration: timing.0, fps: timing.1))
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(!r.isStill, "should move: \(r)")
    }

    @Test func stillWithoutSpeedOrWarp() {
        let r = imageRenderer()
        let t = LoopTiming(duration: 10, fps: 30)
        for settings: [String: ParamValue] in [["speed": .number(0)], ["warp": .number(0)]] {
            var all = settings
            all["image"] = .choice("detail.png")
            let res = LoopCheck.run(renderer: r, project: morphImageProject(all), timing: t)
            #expect(res.passes && res.isStill, "\(settings): \(res)")
        }
    }

    @Test(arguments: ["edged-wide.png", "edged-tall.png"], [0.3, 1.6, 6.0])
    func alwaysCoversTheFrame(file: String, scale: Double) {
        // At the most warp, the image still covers the frame: its transparent
        // edge, which clamping repeats, would show the dark background. Only
        // the frame's outermost pixels may touch the edge.
        let r = imageRenderer()
        let p = morphImageProject(["image": .choice(file), "warp": .number(2), "scale": .number(scale), "speed": .number(0.3)])
        let pl = plan(p, 10)
        let (w, h) = (160, 90)
        for k in 0..<16 {
            let px = r.renderPixels(p, phase: Double(k) / 16, plan: pl, width: w, height: h)
            var uncovered = 0
            for y in 2..<(h - 2) { for x in 2..<(w - 2) where px[y * w + x].z < 0.6 { uncovered += 1 } }
            #expect(uncovered == 0, "\(file) scale \(scale) phase \(k)/16: \(uncovered) pixels uncovered")
        }
    }

    @Test func warpDistortsTheImage() {
        // No warp: the image as the image background shows it, unmoved.
        // With warp: different, by more as warp grows.
        let r = imageRenderer()
        let flat = morphImageProject(["image": .choice("detail.png"), "warp": .number(0)])
        let bg = project(LayerContent(.image, ["image": .choice("detail.png"), "speed": .number(0), "darken": .number(0)]))
        let a = r.renderPixels(flat, phase: 0.3, plan: plan(flat, 10), width: 192, height: 108)
        let b = r.renderPixels(bg, phase: 0.3, plan: plan(bg, 10), width: 192, height: 108)
        #expect(LoopCheck.meanAbsDiff(a, b) < 1e-3)

        func change(_ warp: Double) -> Double {
            let p = morphImageProject(["image": .choice("detail.png"), "warp": .number(warp)])
            return LoopCheck.meanAbsDiff(a, r.renderPixels(p, phase: 0.3, plan: plan(p, 10), width: 192, height: 108))
        }
        let small = change(0.3), large = change(2)
        #expect(small > 0.005 && large > small, "\(small) \(large)")
    }

    @Test func keepsTransparency() {
        // The logo is 2:1, so it covers the 16:9 frame left to right; its
        // transparent top and bottom show the background.
        let r = imageRenderer()
        let p = morphImageProject(["image": .choice("logo.png"), "warp": .number(0.2)])
        let px = r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        let below = r.renderPixels(Project(name: "T", layers: [p.layers[0]]), phase: 0, plan: plan(p, 10), width: 192, height: 108)
        let corner = 1 * 192 + 1
        #expect(simd_length(px[corner] - below[corner]) < 1e-4, "\(px[corner])")
        // The middle of the disc, a quarter of the way across the image, is white.
        let disc = px[54 * 192 + 96 - 55]
        #expect(disc.x > 0.95 && disc.y > 0.95 && disc.z > 0.95, "\(disc)")
    }

    @Test func colourSourceIgnoresTheImage() {
        let r = imageRenderer()
        var m = LayerContent(.morph)
        let p1 = project(m, seed: 4)
        m["image"] = .choice("detail.png")
        let p2 = project(m, seed: 4)
        #expect(r.renderPixels(p1, phase: 0.4, plan: plan(p1, 20), width: 64, height: 36)
                == r.renderPixels(p2, phase: 0.4, plan: plan(p2, 20), width: 64, height: 36))
    }

    @Test func kernelBindsTheImageByName() {
        #expect(renderer.layerParamProblems()["morph"] == nil)
    }
}
