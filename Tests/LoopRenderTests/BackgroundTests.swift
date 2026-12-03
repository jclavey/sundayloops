import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import UniformTypeIdentifiers
import LoopCore
@testable import LoopRender

/// Test images in one assets folder, shared by every image test.
enum TestImages {
    static let folder: URL = {
        let d = FileManager.default.temporaryDirectory.appending(path: "LoopRenderTests-assets-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        write(d, "detail.png", width: 640, height: 400) { ctx, w, h in
            // Diagonal colour ramp with a grid, so panning and blur both show.
            for y in stride(from: 0, to: h, by: 4) {
                ctx.setFillColor(CGColor(srgbRed: Double(y) / Double(h), green: 0.3, blue: 1 - Double(y) / Double(h), alpha: 1))
                ctx.fill(CGRect(x: 0, y: y, width: w, height: 4))
            }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for x in stride(from: 0, to: w, by: 40) { ctx.fill(CGRect(x: x, y: 0, width: 3, height: h)) }
            for y in stride(from: 0, to: h, by: 40) { ctx.fill(CGRect(x: 0, y: y, width: w, height: 3)) }
        }
        write(d, "portrait.png", width: 300, height: 900) { ctx, w, h in
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.setFillColor(CGColor(gray: 0.9, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 50, y: 300, width: 200, height: 200))
            redBorder(ctx, w, h)
        }
        write(d, "wide.png", width: 1000, height: 400) { ctx, w, h in
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            redBorder(ctx, w, h)
        }
        write(d, "red.png", width: 64, height: 64) { ctx, w, h in
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        // Transparent, with an opaque white disc on the left and a
        // half-transparent red square on the right.
        write(d, "logo.png", width: 400, height: 200, alpha: true) { ctx, w, h in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 20, y: 20, width: 160, height: 160))
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
            ctx.fill(CGRect(x: 220, y: 20, width: 160, height: 160))
        }
        // Opaque blue with a transparent 2-pixel edge: if an image filling
        // the frame fell short, its clamped edge would show the layers below.
        for (name, w, h) in [("edged-wide.png", 1000, 400), ("edged-tall.png", 300, 900)] {
            write(d, name, width: w, height: h, alpha: true) { ctx, w, h in
                ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
                ctx.fill(CGRect(x: 2, y: 2, width: w - 4, height: h - 4))
            }
        }
        // Sprites: a disc on transparent, red on its left half and green on
        // its right (own colours and which way up), and a white disc (tints).
        write(d, "sprite-rg.png", width: 64, height: 64, alpha: true) { ctx, w, h in
            ctx.addEllipse(in: CGRect(x: 0, y: 0, width: w, height: h)); ctx.clip()
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
            ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        }
        write(d, "sprite-white.png", width: 64, height: 64, alpha: true) { ctx, w, h in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return d
    }()

    /// A 2-pixel red frame: if panning ever showed past the image's edge,
    /// clamped sampling would repeat it and red would spread.
    private static func redBorder(_ ctx: CGContext, _ w: Int, _ h: Int) {
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.setLineWidth(4)
        ctx.stroke(CGRect(x: 0, y: 0, width: w, height: h))
    }

    private static func write(_ dir: URL, _ name: String, width: Int, height: Int, alpha: Bool = false,
                              draw: (CGContext, Int, Int) -> Void) {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
        draw(ctx, width, height)
        let dest = CGImageDestinationCreateWithURL(dir.appending(path: name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
    }
}

/// The shared renderer, pointed at the test images.
func imageRenderer() -> Renderer {
    renderer.assetFolder = TestImages.folder
    return renderer
}

func mean(_ px: [SIMD4<Float>]) -> SIMD3<Float> {
    var s = SIMD3<Float>(0, 0, 0)
    for p in px { s += SIMD3(p.x, p.y, p.z) }
    return s / Float(px.count)
}

// MARK: - Solid colour

@Suite struct SolidTests {
    @Test(arguments: [(10.0, 24), (20.0, 60)])
    func loopsAndIsStill(timing: (Double, Int)) {
        let p = project(LayerContent(.solid))
        let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: timing.0, fps: timing.1))
        #expect(r.passes, "\(r)")
        #expect(r.isStill)
    }

    @Test func fillsWithItsColour() {
        let c = RGB(hex: "#CEA753")!
        let p = project(LayerContent(.solid, ["colors": .colors([c])]))
        let px = renderer.renderPixels(p, phase: 0.5, plan: plan(p, 10), width: 32, height: 18)
        for v in [px[0], px[px.count / 2], px[px.count - 1]] {
            #expect(abs(Double(v.x) - c.r) < 1e-3 && abs(Double(v.y) - c.g) < 1e-3 && abs(Double(v.z) - c.b) < 1e-3, "\(v)")
        }
    }

    @Test func tintsWhatsBelowAsAnOverlay() {
        // White background, half-grey multiply on top: about half-grey.
        var bg = LayerContent(.solid)
        bg.set("colors", [RGB(1, 1, 1)])
        var p = Project(name: "T", layers: [Layer(name: "BG", content: bg)])
        p.addLayer(Layer(name: "Tint", opacity: 1, blendMode: .multiply, content: LayerContent(.solid, ["colors": .colors([RGB(0.5, 0.5, 0.5)])])))
        let m = mean(renderer.renderPixels(p, phase: 0, plan: plan(p, 10), width: 16, height: 9))
        #expect(abs(m.x - 0.5) < 1e-3, "\(m)")
    }
}

// MARK: - Mesh gradient (wander)

struct MeshCase: CustomTestStringConvertible, Sendable {
    var speed: Double
    var drift: Double
    var points: Double
    var seed: UInt32
    var testDescription: String { "speed \(speed) drift \(drift) points \(points) seed \(seed)" }
}

@Suite struct MeshTests {
    static let cases = [
        MeshCase(speed: 0.05, drift: 0.25, points: 7, seed: 1),
        MeshCase(speed: 0.3, drift: 0.5, points: 12, seed: 98_765),
        MeshCase(speed: 0.02, drift: 0.1, points: 3, seed: .max),
    ]

    @Test(arguments: cases, [(5.5, 24), (20.0, 60), (60.0, 25)])
    func loopsAndIsContinuous(c: MeshCase, timing: (Double, Int)) {
        var m = LayerContent(.mesh)
        m.set("speed", c.speed)
        m.set("drift", c.drift)
        m.set("points", c.points)
        let r = LoopCheck.run(renderer: renderer, project: project(m, seed: c.seed), timing: LoopTiming(duration: timing.0, fps: timing.1))
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(!r.isStill, "should move: \(r)")
    }

    @Test func stillWithoutSpeedOrDrift() {
        for settings: [String: ParamValue] in [["speed": .number(0)], ["drift": .number(0)]] {
            let p = project(LayerContent(.mesh, settings))
            let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: 10, fps: 30))
            #expect(r.passes && r.isStill, "\(settings): \(r)")
        }
    }

    @Test func seedAndPointsChangeTheLayout() {
        func px(_ seed: UInt32, _ points: Double = 7) -> [SIMD4<Float>] {
            let p = project(LayerContent(.mesh, ["points": .number(points)]), seed: seed)
            return renderer.renderPixels(p, phase: 0.3, plan: plan(p, 20), width: 64, height: 36)
        }
        #expect(LoopCheck.meanAbsDiff(px(1), px(2)) > 0.005)
        #expect(LoopCheck.meanAbsDiff(px(1), px(1, 4)) > 0.005)
        #expect(px(5) == px(5))
    }

    @Test func usesEveryColour() {
        // Five distinct colours, twelve points: each colour leads somewhere.
        let colors = [RGB(1, 0, 0), RGB(0, 1, 0), RGB(0, 0, 1), RGB(1, 1, 0), RGB(1, 0, 1)]
        let p = project(LayerContent(.mesh, ["colors": .colors(colors), "points": .number(12), "softness": .number(0.3)]), seed: 4)
        let px = renderer.renderPixels(p, phase: 0, plan: plan(p, 20), width: 192, height: 108)
        for c in colors {
            let target = SIMD3(Float(c.r), Float(c.g), Float(c.b))
            let best = px.map { simd_length_squared(SIMD3($0.x, $0.y, $0.z) - target) }.min()!
            #expect(best < 0.15, "\(c) nearest \(best)")
        }
    }

    @Test func apparentSpeedDoesNotDependOnDuration() {
        let p = project(LayerContent(.mesh), seed: 3)
        func step(_ d: Double) -> Double {
            let t = LoopTiming(duration: d, fps: 60)
            let pl = p.loopPlan(timing: t)
            var total = 0.0
            for k in 0..<8 {
                let ph = Double(k) / 8
                let a = renderer.renderPixels(p, phase: ph, plan: pl, width: 96, height: 54)
                let b = renderer.renderPixels(p, phase: ph + 1 / Double(t.frameCount), plan: pl, width: 96, height: 54)
                total += LoopCheck.meanAbsDiff(a, b)
            }
            return total
        }
        let ratio = step(10) / step(40)
        #expect(ratio > 0.6 && ratio < 1.6, "ratio \(ratio)")
    }
}

// MARK: - Image (continuous pan and zoom)

struct ImageCase: CustomTestStringConvertible, Sendable {
    var file: String
    var cycles: Int
    var pan: Double
    var zoom: Double
    var blur: Double
    var treatment: String
    var testDescription: String { "\(file) \(cycles) cycles pan \(pan) zoom \(zoom) blur \(blur) \(treatment)" }
}

@Suite struct ImageTests {
    static let cases = [
        ImageCase(file: "detail.png", cycles: 1, pan: 0.03, zoom: 0.05, blur: 0, treatment: "none"),
        ImageCase(file: "detail.png", cycles: -2, pan: 0.1, zoom: 0, blur: 0.5, treatment: "tint"),
        ImageCase(file: "portrait.png", cycles: 3, pan: 0, zoom: 0.2, blur: 1, treatment: "duotone"),
        ImageCase(file: "detail.png", cycles: 0, pan: 0.05, zoom: 0.1, blur: 0.2, treatment: "none"),
    ]

    @Test(arguments: cases, [(10.0, 24), (17.3, 60), (60.0, 30)])
    func loopsAndIsContinuous(c: ImageCase, timing: (Double, Int)) {
        let r0 = imageRenderer()
        let t = LoopTiming(duration: timing.0, fps: timing.1)
        var i = LayerContent(.image)
        i.set("image", c.file)
        i.set("pan", c.pan)
        i.set("zoom", c.zoom)
        i.set("blur", c.blur)
        i.set("treatment", c.treatment)
        // Cycles per minute that fit exactly `cycles` into the loop.
        i.set("speed", Double(c.cycles) * 60 / t.duration)
        let p = project(i, seed: 77)
        #expect(p.loopPlan(timing: t).cycles(for: p.layers[0].id) == abs(c.cycles))
        let r = LoopCheck.run(renderer: r0, project: p, timing: t)
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(r.isStill == (c.cycles == 0), "\(r)")
    }

    @Test func showsTheImageDarkened() {
        let r = imageRenderer()
        let p = project(LayerContent(.image, ["image": .choice("red.png"), "darken": .number(0.25), "speed": .number(0)]))
        let m = mean(r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 64, height: 36))
        #expect(abs(m.x - 0.75) < 0.01 && m.y < 0.01 && m.z < 0.01, "\(m)")
    }

    @Test func missingImageShowsPlaceholder() {
        let r = imageRenderer()
        for name in ["", "not-there.png"] {
            let p = project(LayerContent(.image, ["image": .choice(name), "darken": .number(0)]))
            let m = mean(r.renderPixels(p, phase: 0.2, plan: plan(p, 10), width: 32, height: 18))
            #expect(abs(m.x - 24 / 255) < 0.01, "\(name): \(m)")
        }
        #expect(!r.hasImage("not-there.png"))
        #expect(r.hasImage("detail.png"))
    }

    @Test func blurSoftensAndTreatmentsRecolour() {
        let r = imageRenderer()
        func px(_ s: [String: ParamValue]) -> [SIMD4<Float>] {
            var all: [String: ParamValue] = ["image": .choice("detail.png"), "speed": .number(0), "darken": .number(0)]
            for (k, v) in s { all[k] = v }
            let p = project(LayerContent(.image, all))
            return r.renderPixels(p, phase: 0, plan: plan(p, 10), width: 192, height: 108)
        }
        // Blur: neighbouring pixels differ less.
        func roughness(_ px: [SIMD4<Float>]) -> Float {
            var s: Float = 0
            for i in 1..<px.count where i % 192 != 0 { s += abs(px[i].x - px[i - 1].x) }
            return s
        }
        #expect(roughness(px(["blur": .number(1)])) < roughness(px([:])) * 0.6)
        // Duotone from black to white: grey everywhere.
        let duo = px(["treatment": .choice("duotone"), "duotone": .colors([RGB(0, 0, 0), RGB(1, 1, 1)])])
        #expect(duo.allSatisfy { abs($0.x - $0.y) < 0.01 && abs($0.y - $0.z) < 0.01 })
        // Tint at amount 0 is the original.
        #expect(LoopCheck.meanAbsDiff(px(["treatment": .choice("tint"), "amount": .number(0)]), px([:])) < 1e-6)
    }

    @Test(arguments: ["portrait.png", "wide.png"])
    func panAndZoomNeverShowAnEdge(file: String) {
        // Portrait images are limited by the frame's width, wide ones by its
        // height. At the far point of the pan the frame edge just meets the
        // image's red border (about a pixel); a missing margin would show
        // several pixels of red repeated along an edge.
        let r = imageRenderer()
        let p = project(LayerContent(.image, ["image": .choice(file), "pan": .number(0.1), "zoom": .number(0),
                                              "darken": .number(0), "speed": .number(6)]))
        let pl = plan(p, 10)
        for k in 0..<16 {
            let px = r.renderPixels(p, phase: Double(k) / 16, plan: pl, width: 160, height: 90)
            let red = px.filter { $0.x > 0.6 && $0.z < 0.5 }.count
            #expect(Double(red) / Double(px.count) < 0.02, "phase \(k)/16: \(red) red pixels")
        }
    }
}

// MARK: - Images in any layer type

@Suite struct TextureBindingChecks {
    typealias M = ParamLayout.Member

    @Test func imageSettingsNeedATextureOfTheirName() {
        let members = [
            M(name: "blur", offset: 0, slot: .scalar(.float)),
            M(name: "darken", offset: 4, slot: .scalar(.float)),
            M(name: "treatment", offset: 8, slot: .scalar(.uint)),
            M(name: "tint", offset: 16, slot: .float4Array(1)),
            M(name: "duotone", offset: 32, slot: .float4Array(2)),
            M(name: "amount", offset: 64, slot: .scalar(.float)),
            M(name: "pan", offset: 68, slot: .scalar(.float)),
            M(name: "zoom", offset: 72, slot: .scalar(.float)),
            M(name: "loopCycles", offset: 76, slot: .scalar(.float)),
        ]
        #expect(ParamLayout(size: 80, members: members, textures: [("image", 2)]).problems(for: .image).isEmpty)
        let missing = ParamLayout(size: 80, members: members).problems(for: .image)
        #expect(missing.contains { $0.hasPrefix("image") }, "\(missing)")
        let extra = ParamLayout(size: 80, members: members, textures: [("image", 2), ("mask", 3)]).problems(for: .image)
        #expect(extra.contains { $0.hasPrefix("mask") }, "\(extra)")
        let wrongKind = ParamLayout(size: 80, members: members, textures: [("image", 2), ("blur", 3)]).problems(for: .image)
        #expect(wrongKind.contains { $0.hasPrefix("blur") }, "\(wrongKind)")
    }

    @Test func realKernelBindsTheImageByName() throws {
        // From Metal's reflection data, not a hand-written list.
        #expect(renderer.layerParamProblems()["image"] == nil)
    }
}
