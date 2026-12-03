import Foundation
import simd
import Testing
import LoopCore
@testable import LoopRender

// The final grade and palette-following layers, as rendered.

@Suite struct GradeTests {
    /// A flat mid-grey solid, graded.
    func flat(_ hex: String = "#808080", _ edit: (inout Grade) -> Void = { _ in }) -> Project {
        var p = Project(name: "G", layers: [Layer(name: "BG", content: LayerContent(.solid, ["colors": .colors([RGB(hex: hex)!])]))])
        edit(&p.grade)
        return p
    }

    func centre(_ px: [SIMD4<Float>]) -> SIMD3<Float> { let v = px[54 * 192 + 96]; return SIMD3(v.x, v.y, v.z) }
    func corner(_ px: [SIMD4<Float>]) -> SIMD3<Float> { let v = px[2 * 192 + 2]; return SIMD3(v.x, v.y, v.z) }
    func linear(_ x: Float) -> Float { Float(Oklab.srgbToLinear(Double(x))) }

    @Test func neutralGradeChangesNothing() {
        var g = Grade()
        g.tint = RGB(1, 0, 0) // a tint colour with no amount
        let a = pixels(flat("#405060")), b = pixels(flat("#405060") { $0 = g })
        #expect(a == b)
    }

    @Test func brightnessIsInStopsOfLight() {
        let base = linear(centre(pixels(flat())).x)
        let down = linear(centre(pixels(flat { $0.brightness = -1 })).x)
        let up = linear(centre(pixels(flat { $0.brightness = 0.5 })).x)
        #expect(abs(down / base - 0.5) < 0.02)
        #expect(abs(up / base - 1.414) < 0.03)
        // Black stays black.
        #expect(centre(pixels(flat("#000000") { $0.brightness = 1 })).x < 1e-3)
    }

    @Test func contrastPivotsOnMidGrey() {
        // #767676 is about 0.18 linear: contrast leaves it, and spreads the rest.
        let mid = centre(pixels(flat("#767676") { $0.contrast = 0.5 })).x
        #expect(abs(mid - Float(0x76) / 255) < 0.01)
        #expect(centre(pixels(flat("#303030") { $0.contrast = 0.5 })).x < centre(pixels(flat("#303030"))).x)
        #expect(centre(pixels(flat("#C0C0C0") { $0.contrast = 0.5 })).x > centre(pixels(flat("#C0C0C0"))).x)
    }

    @Test func saturationAndTint() {
        let grey = centre(pixels(flat("#A3824C") { $0.saturation = -1 }))
        #expect(abs(grey.x - grey.y) < 0.01 && abs(grey.y - grey.z) < 0.01, "greyscale: \(grey)")
        let tinted = centre(pixels(flat("#808080") { $0.tint = RGB(hex: "#3374B0")!; $0.tintAmount = 1 }))
        #expect(tinted.z > tinted.x + 0.1, "blue wash: \(tinted)")
    }

    @Test func vignetteDarkensTheCornersNotTheMiddle() {
        let plain = pixels(flat()), v = pixels(flat { $0.vignette = 1 })
        #expect(abs(centre(v).x - centre(plain).x) < 0.005)
        #expect(corner(v).x < corner(plain).x * 0.6)
    }

    @Test func aGradedProjectStillLoops() {
        var c = LayerContent(.morph)
        c.set("speed", 0.1)
        var p = project(c, seed: 4)
        p.grade.brightness = 0.4; p.grade.contrast = 0.3; p.grade.saturation = 0.5
        p.grade.tintAmount = 0.3; p.grade.vignette = 0.6
        for (duration, fps) in [(5.5, 24), (20.0, 60)] {
            let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: duration, fps: fps))
            #expect(r.passes, "\(duration)s at \(fps): \(r)")
            #expect(!r.isStill)
        }
    }

    @Test func changingThePaletteRecoloursOnlyLayersThatFollowIt() {
        let gold = ["#08111F", "#1C2B44", "#355979", "#A3824C", "#F7E3B1"].map { RGB(hex: $0)! }
        let red = ["#140404", "#4A0C08", "#A01E10", "#E8601C", "#FFC060"].map { RGB(hex: $0)! }
        func render(_ palette: [RGB], linked: Bool) -> [SIMD4<Float>] {
            let bg = linked ? LayerContent.linked(.solid) : LayerContent(.solid)
            return pixels(Project(name: "P", layers: [Layer(name: "BG", content: bg)], palette: palette))
        }
        #expect(render(gold, linked: true) != render(red, linked: true))
        #expect(render(gold, linked: false) == render(red, linked: false))
        // Following the palette renders exactly as having its colours.
        let own = LayerContent(.solid, ["colors": .colors([gold[0]])])
        #expect(render(gold, linked: true) == pixels(Project(name: "P", layers: [Layer(name: "BG", content: own)])))
    }
}
