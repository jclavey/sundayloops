import Foundation
import Testing
import LoopCore
@testable import LoopRender

// Brightness and flash checks on rendered frames, for the AI assistant's
// tools and Randomise.

@Suite struct ComfortTests {
    /// `cells` series of `frames` values, each cell from `value(frame, cell)`.
    func series(frames: Int, cells: Int, _ value: (Int, Int) -> Float) -> [Float] {
        var v = [Float](repeating: 0, count: frames * cells)
        for f in 0..<frames { for c in 0..<cells { v[f * cells + c] = value(f, c) } }
        return v
    }

    /// A square wave between `lo` and `hi`, `hz` full cycles a second, at 60 fps.
    func square(_ f: Int, hz: Double, lo: Float, hi: Float, fps: Int = 60) -> Float {
        let t = Double(f) / Double(fps)
        return (t * hz).truncatingRemainder(dividingBy: 1) < 0.5 ? lo : hi
    }

    func area(_ v: [Float], frames: Int, cells: Int) -> Double {
        ComfortCheck.flashArea(v, frames: frames, cells: cells, fps: 60, swing: 0.1, darkerBelow: 0.8)
    }

    @Test func fastFlashingFails() {
        let v = series(frames: 600, cells: 10) { f, _ in square(f, hz: 5, lo: 0, hi: 0.5) }
        #expect(area(v, frames: 600, cells: 10) == 1)
    }

    @Test func threeFlashesASecondIsAllowed() {
        // 3 Hz: six transitions in every second, the most allowed.
        let v = series(frames: 600, cells: 10) { f, _ in square(f, hz: 3, lo: 0, hi: 0.5) }
        #expect(area(v, frames: 600, cells: 10) == 0)
        let fast = series(frames: 600, cells: 10) { f, _ in square(f, hz: 4, lo: 0, hi: 0.5) }
        #expect(area(fast, frames: 600, cells: 10) == 1)
    }

    @Test func smallSwingsAndBrightOnlySwingsDontCount() {
        let small = series(frames: 600, cells: 10) { f, _ in square(f, hz: 8, lo: 0.2, hi: 0.28) }
        #expect(area(small, frames: 600, cells: 10) == 0)
        // Between 0.85 and 1: the darker side isn't below 0.8.
        let bright = series(frames: 600, cells: 10) { f, _ in square(f, hz: 8, lo: 0.85, hi: 1) }
        #expect(area(bright, frames: 600, cells: 10) == 0)
        // A slow drift with small noise on top isn't a flash.
        let drift = series(frames: 600, cells: 10) { f, c in
            0.4 + 0.3 * Float(sin(Double(f) / 600 * 2 * .pi)) + (f % 2 == 0 ? 0.04 : 0)
        }
        #expect(area(drift, frames: 600, cells: 10) == 0)
    }

    @Test func areaIsTheFractionFlashingAtOnce() {
        // 3 of 20 cells flash in the first second, 2 others in the fifth.
        let v = series(frames: 600, cells: 20) { f, c in
            if c < 3 && f < 60 { return square(f, hz: 6, lo: 0, hi: 0.6) }
            if (3..<5).contains(c) && (240..<300).contains(f) { return square(f, hz: 6, lo: 0, hi: 0.6) }
            return 0.1
        }
        #expect(area(v, frames: 600, cells: 20) == 0.15)
    }

    @Test func flashingAcrossTheJoinCounts() {
        // Half a second of flashing at each end: a full second through the join.
        let v = series(frames: 600, cells: 4) { f, _ in
            f < 30 || f >= 570 ? square(f, hz: 8, lo: 0, hi: 0.6) : 0.1
        }
        #expect(area(v, frames: 600, cells: 4) == 1)
    }

    @Test func redFlashesUseWCAGsRedMeasure() {
        #expect(ComfortCheck.redValue(SIMD3(0.5, 0.02, 0.02)) > 20)
        #expect(ComfortCheck.redValue(SIMD3(0.5, 0.3, 0.3)) == 0, "not saturated")
        let v = series(frames: 600, cells: 4) { f, _ in
            square(f, hz: 5, lo: 0, hi: ComfortCheck.redValue(SIMD3(0.3, 0, 0)))
        }
        #expect(ComfortCheck.flashArea(v, frames: 600, cells: 4, fps: 60, swing: 20, darkerBelow: nil) == 1)
    }

    func solid(_ hex: String) -> Project {
        Project(name: "T", layers: [Layer(name: "BG", content: LayerContent(.solid, ["colors": .colors([RGB(hex: hex)!])]))])
    }

    @Test func brightFramesFail() {
        let white = ComfortCheck.run(renderer: renderer, project: solid("#FFFFFF"), plan: plan(solid("#FFFFFF"), 2))
        #expect(!white.brightnessPasses && white.flashPasses, "\(white)")
        #expect(white.problems.count == 1 && white.problems[0].contains("too bright"))
        let grey = ComfortCheck.run(renderer: renderer, project: solid("#808080"), plan: plan(solid("#808080"), 2))
        #expect(grey.passes, "\(grey)")
        #expect(abs(grey.brightestMean - 0.216) < 0.005, "\(grey)")
    }

    @Test func theGPUsCellsMatchTheCPUsMeasures() {
        for hex in ["#FF0000", "#C01010", "#808080", "#3374B0"] {
            let p = solid(hex)
            let cells = renderer.comfortCells(p, plan: plan(p, 1), width: 16, height: 8, block: 4)
            let c = RGB(hex: hex)!
            let lin = SIMD3<Float>(Float(Oklab.srgbToLinear(c.r)), Float(Oklab.srgbToLinear(c.g)), Float(Oklab.srgbToLinear(c.b)))
            let lum = 0.2126 * lin.x + 0.7152 * lin.y + 0.0722 * lin.z
            #expect(cells.count == 60 * 8)
            #expect(abs(cells[0].x - lum) < 2e-3, "\(hex): \(cells[0].x) vs \(lum)")
            #expect(abs(cells[0].y - ComfortCheck.redValue(lin)) < 0.5, "\(hex): \(cells[0].y)")
        }
    }

    @Test func everyLayerTypeAtItsDefaultsIsComfortable() {
        for t in LayerTypes.all {
            let p = project(LayerContent(t), seed: 5)
            // 3 seconds at 24 fps: enough for the one-second flash windows.
            let r = ComfortCheck.run(renderer: renderer, project: p, plan: p.loopPlan(timing: LoopTiming(duration: 3, fps: 24)))
            #expect(r.passes, "\(t.id): \(r)")
        }
    }
}
