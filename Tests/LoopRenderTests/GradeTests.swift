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

    @Test func vignetteFadesTowardsItsColour() {
        // Black is the default and the same as before; a colour shows in the
        // corners and leaves the middle; the palette's darkest when following it.
        let plain = pixels(flat { $0.vignette = 1 })
        #expect(plain == pixels(flat { $0.vignette = 1; $0.vignetteColor = .color(RGB(0, 0, 0)) }))
        let red = pixels(flat("#000000") { $0.vignette = 1; $0.vignetteColor = .color(RGB(1, 0, 0)) })
        #expect(corner(red).x > 0.3 && corner(red).y < 0.01 && corner(red).z < 0.01, "\(corner(red))")
        #expect(centre(red).x < 0.01, "\(centre(red))")
        var p = flat("#000000") { $0.vignette = 1; $0.vignetteColor = .palette }
        p.palette = [RGB(hex: "#80F0F0")!, RGB(hex: "#004000")!, RGB(hex: "#FFFFFF")!]  // darkest is green, not first
        let g = corner(pixels(p))
        #expect(g.y > g.x + 0.05 && g.y > g.z + 0.05, "\(g)")
        // Text-safe dimming darkens the vignette colour too.
        let dimmed = pixels(flat("#000000") { $0.vignette = 1; $0.vignetteColor = .color(RGB(1, 0, 0)); $0.textSafe = .centre; $0.textSafeAmount = 1 })
        #expect(corner(dimmed).x <= corner(red).x + 1e-4)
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

@Suite struct TextSafeRenderTests {
    func flat(_ area: TextSafeArea, _ amount: Double = 1) -> Project {
        var p = Project(name: "T", layers: [Layer(name: "BG", content: LayerContent(.solid, ["colors": .colors([RGB(hex: "#808080")!])]))])
        p.grade.textSafe = area
        p.grade.textSafeAmount = amount
        return p
    }
    func at(_ px: [SIMD4<Float>], _ x: Int, _ y: Int) -> Float { px[y * 192 + x].x }

    @Test func centreDimsTheMiddleOnly() {
        let plain = pixels(flat(.off)), dim = pixels(flat(.centre))
        #expect(at(dim, 96, 54) < at(plain, 96, 54) * 0.75)
        #expect(abs(at(dim, 3, 3) - at(plain, 3, 3)) < 0.002)
        #expect(abs(at(dim, 96, 3) - at(plain, 96, 3)) < 0.002)
    }

    @Test func lowerThirdDimsABandAcrossTheBottom() {
        let plain = pixels(flat(.off)), dim = pixels(flat(.lowerThird))
        let y = 54 + Int(0.27 * 108) // 0.27 frame heights below the centre
        #expect(at(dim, 10, y) < at(plain, 10, y) * 0.75)
        #expect(at(dim, 180, y) < at(plain, 180, y) * 0.75)
        #expect(abs(at(dim, 96, 20) - at(plain, 96, 20)) < 0.002)
        // Half the amount dims less.
        #expect(at(pixels(flat(.lowerThird, 0.5)), 10, y) > at(dim, 10, y))
        // Off, or no amount, changes nothing.
        #expect(pixels(flat(.lowerThird, 0)) == plain)
    }
}

@Suite struct SafeRandomiseTests {
    /// Short loops at 24 fps, so the brightness and flash checks are quick.
    func short(_ p: Project) -> Project {
        var p = p
        p.loop.lockedDuration = 6
        p.export.fps = 24
        return p
    }

    @Test func variationsKeepToTheLimits() {
        for preset in Presets.builtIn.prefix(3) {
            let p = short(preset.project)
            for s in RandomStrength.allCases {
                let found = SafeRandomiser.variations(of: p, count: 3, strength: s, seed: 5, renderer: renderer)
                #expect(found.count == 3, "\(preset.id) \(s)")
                for v in found {
                    #expect(Limits.newProblems(from: p, to: v.project).isEmpty)
                    #expect(v.comfort.passes, "\(preset.id) \(s): \(v.comfort)")
                    #expect(v.project == Randomiser.variation(of: p, seed: v.seed, strength: s))
                }
            }
        }
    }

    @Test func variationsThatWouldBeTooBrightAreDropped() {
        // Just under the limit, so many variations of the blobs go over it.
        var p = Project(name: "B", layers: [Layer(name: "BG", content: LayerContent(.solid, ["colors": .colors([RGB(hex: "#8E8E8E")!])]))])
        p.layers.append(Layer(.blobs, seed: 2))
        p.layers[1].opacity = 0.3
        p = short(p)
        let before = ComfortCheck.run(renderer: renderer, project: p, plan: p.loopPlan())
        #expect(before.brightnessPasses, "\(before)")
        var tried = 0
        var tooBright = 0
        for seed in UInt32(1)...12 {
            let v = Randomiser.variation(of: p, seed: seed, strength: .bold)
            tried += 1
            if !ComfortCheck.run(renderer: renderer, project: v, plan: v.loopPlan()).brightnessPasses { tooBright += 1 }
        }
        #expect(tooBright > 0, "the test needs some variations to be too bright")
        let found = SafeRandomiser.variations(of: p, count: 6, strength: .bold, seed: 1, renderer: renderer)
        #expect(!found.isEmpty)
        for v in found { #expect(v.comfort.brightnessPasses, "\(v.comfort)") }
    }

    @Test func anAlreadyTooBrightProjectMayNotGetBrighter() {
        var p = Project(name: "B", layers: [Layer(name: "BG", content: LayerContent(.solid, ["colors": .colors([RGB(hex: "#A0A0A0")!])]))])
        p.layers.append(Layer(.blobs, seed: 2))
        p = short(p)
        let before = ComfortCheck.run(renderer: renderer, project: p, plan: p.loopPlan())
        #expect(!before.brightnessPasses)
        for v in SafeRandomiser.variations(of: p, count: 4, strength: .bold, seed: 1, renderer: renderer) {
            #expect(v.comfort.brightestMean <= before.brightestMean + 0.005)
        }
    }

    @Test func randomisedPresetsStillLoop() {
        let p = Presets.builtIn[0].project
        let v = Randomiser.variation(of: p, seed: 3, strength: .bold)
        for (duration, fps) in [(7.0, 30), (20.0, 60)] {
            let r = LoopCheck.run(renderer: renderer, project: v, timing: LoopTiming(duration: duration, fps: fps))
            #expect(r.passes, "\(duration)s at \(fps): \(r)")
        }
    }
}

@Suite struct PresetRenderTests {
    @Test(arguments: Presets.builtIn.map(\.id))
    func presetLoopsAndIsComfortable(_ id: String) throws {
        let p = try #require(Presets.find(id)).project
        let c = ComfortCheck.run(renderer: renderer, project: p, plan: p.loopPlan())
        #expect(c.passes, "\(c)")
        let r = LoopCheck.run(renderer: renderer, project: p, plan: p.loopPlan())
        #expect(r.passes, "\(r)")
        #expect(!r.isStill)
    }
}
