import Foundation
import Metal
import Testing
import LoopCore
@testable import LoopRender

/// 32-bit float composite so the loop tolerance measures the shaders, not storage.
let renderer: Renderer = try! Renderer(workingFormat: .rgba32Float)

/// A plan with the length locked to `duration` at 60 fps.
func plan(_ p: Project, _ duration: Double) -> LoopPlan {
    p.loopPlan(timing: LoopTiming(duration: duration, fps: 60))
}

/// Rotation speed that fits exactly `turns` turns into `duration` seconds.
func speed(turns: Int, duration: Double) -> Double { Double(turns) * 360 / duration }

func project(_ content: LayerContent, seed: UInt32 = 1) -> Project {
    var bg = LayerContent(.gradient)
    bg.set("colors", [RGB(hex: "#101820")!, RGB(hex: "#000000")!])
    var layers = [Layer(name: "Background", content: bg)]
    if content.canBeBackground {
        layers = [Layer(name: "Gradient", seed: seed, content: content)]
    } else {
        layers.append(Layer(name: "Layer", opacity: 0.8, blendMode: .screen, seed: seed, content: content))
    }
    return Project(name: "Test", layers: layers)
}

@Suite struct SetupTests {
    @Test func usesDiscreteGPU() {
        // On the Intel MacBook Pro this must be the AMD GPU, not the Intel one.
        #expect(!renderer.device.isLowPower, "Rendering on \(renderer.device.name)")
    }

    @Test func structLayoutsMatchShaders() {
        for (name, actual, expected) in Renderer.layoutChecks {
            #expect(actual == expected, "\(name)")
        }
    }

    /// Every layer type's settings reach its shader by name, and every shader
    /// member is filled.
    @Test func layerTypesMatchTheirShaders() {
        #expect(renderer.layerParamProblems().isEmpty, "\(renderer.layerParamProblems())")
    }

    @Test func gpuHashMatchesCPU() {
        var inputs: [SIMD4<UInt32>] = []
        for i in 0..<4096 {
            let u = UInt32(i)
            inputs.append(SIMD4(u, u &* 2_654_435_761, UInt32.max &- u, u ^ 0xDEAD_BEEF))
        }
        let gpu = renderer.gpuHash(inputs)
        let cpu = inputs.map { LoopHash.hash($0.x, $0.y, $0.z, $0.w) }
        #expect(gpu == cpu)
    }
}

// MARK: - Gradient

struct GradientCase: CustomTestStringConvertible, Sendable {
    var kind: String
    var turns: Int
    var testDescription: String { "\(kind) \(turns) turns" }
}

@Suite struct GradientLoopTests {
    static let cases = [
        GradientCase(kind: "linear", turns: 0), GradientCase(kind: "linear", turns: 1), GradientCase(kind: "linear", turns: -2),
        GradientCase(kind: "radial", turns: 0), GradientCase(kind: "radial", turns: 1), GradientCase(kind: "radial", turns: 3),
    ]

    @Test(arguments: cases, [(10.0, 24), (17.3, 60), (60.0, 30)])
    func loopsAndIsContinuous(c: GradientCase, timing: (Double, Int)) {
        var g = LayerContent(.gradient)
        let t = LoopTiming(duration: timing.0, fps: timing.1)
        g.set("kind", c.kind)
        g.set("rotationSpeed", speed(turns: c.turns, duration: t.duration))
        g.set("colors", [RGB(hex: "#CEA753")!, RGB(hex: "#3374B0")!, RGB(hex: "#000000")!])
        let p = project(g)
        #expect(p.loopPlan(timing: t).cycles(for: p.layers[0].id) == abs(c.turns))
        let r = LoopCheck.run(renderer: renderer, project: p, timing: t)
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        if c.turns != 0 { #expect(!r.isStill, "should move: \(r)") }
    }

    @Test func darkGradientIsSmooth() {
        // Neighbouring pixels in a dark gradient change by far less than one 8-bit step.
        let p = renderer.renderPixels(project(LayerContent(.gradient)), phase: 0, plan: plan(project(LayerContent(.gradient)), 20), width: 32, height: 1080)
        var maxStep: Float = 0
        for y in 1..<1080 { maxStep = max(maxStep, abs(p[y * 32].z - p[(y - 1) * 32].z)) }
        #expect(maxStep < 0.5 / 255)
    }
}

// MARK: - Morphing colour (wander)

struct MorphCase: CustomTestStringConvertible, Sendable {
    var speed: Double
    var warp: Double
    var seed: UInt32
    var testDescription: String { "speed \(speed) warp \(warp) seed \(seed)" }
}

@Suite struct MorphLoopTests {
    static let cases = [
        MorphCase(speed: 0.05, warp: 0.8, seed: 1),
        MorphCase(speed: 0.3, warp: 2.0, seed: 12_345),
        MorphCase(speed: 0.02, warp: 0.0, seed: .max),
    ]

    @Test(arguments: cases, [(5.5, 24), (20.0, 60), (60.0, 25)])
    func loopsAndIsContinuous(c: MorphCase, timing: (Double, Int)) {
        var m = LayerContent(.morph)
        m.set("speed", c.speed)
        m.set("warp", c.warp)
        let r = LoopCheck.run(renderer: renderer, project: project(m, seed: c.seed), timing: LoopTiming(duration: timing.0, fps: timing.1))
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(!r.isStill, "should move: \(r)")
    }

    @Test func seedChangesTheResult() {
        let p1 = project(LayerContent(.morph), seed: 1), p2 = project(LayerContent(.morph), seed: 2)
        let a = renderer.renderPixels(p1, phase: 0.3, plan: plan(p1, 20), width: 64, height: 36)
        let b = renderer.renderPixels(p2, phase: 0.3, plan: plan(p2, 20), width: 64, height: 36)
        #expect(LoopCheck.meanAbsDiff(a, b) > 0.01)
    }

    @Test func sameInputsGiveSameFrame() {
        let p = project(LayerContent(.morph), seed: 9)
        let a = renderer.renderPixels(p, phase: 0.61, plan: plan(p, 20), width: 64, height: 36)
        let b = renderer.renderPixels(p, phase: 0.61, plan: plan(p, 20), width: 64, height: 36)
        #expect(a == b)
    }

    @Test func apparentSpeedDoesNotDependOnDuration() {
        // One frame step at 60 fps should look about the same in a 10s and a 40s loop.
        let p = project(LayerContent(.morph), seed: 3)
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

@Suite struct BlendTests {
    @Test(arguments: BlendMode.allCases)
    func everyBlendModeLoops(mode: BlendMode) {
        var p = project(LayerContent(.morph))
        p.layers[1].blendMode = mode
        let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: 12, fps: 30), width: 96, height: 54)
        #expect(r.passes, "\(r)")
    }

    @Test func lightenKeepsTheLightsOwnColour() {
        // Gold over dark green: lighten gives gold, where screen turns it olive.
        var bg = LayerContent(.solid)
        bg.set("colors", [RGB(hex: "#002D18")!])
        var gold = LayerContent(.solid)
        gold.set("colors", [RGB(hex: "#C9A227")!])
        var p = Project(name: "T", layers: [Layer(name: "Background", content: bg)])
        p.addLayer(Layer(name: "Gold", opacity: 1, blendMode: .lighten, seed: 1, content: gold))
        let px = renderer.renderPixels(p, phase: 0, plan: plan(p, 10), width: 32, height: 18)[9 * 32 + 16]
        let want = RGB(hex: "#C9A227")!
        #expect(abs(Double(px.x) - want.r) < 0.01 && abs(Double(px.y) - want.g) < 0.01 && abs(Double(px.z) - want.b) < 0.01, "\(px)")
    }
}

@Suite struct StillDitherTests {
    @Test func stillsAreDitheredWithoutShiftingTheColour() throws {
        // A level between two codes comes out as a mix of both, averaging to
        // the level, rather than rounding to one (which bands gradients).
        let level: Float = (20 + 0.3) / 255
        let px = [SIMD4<Float>](repeating: SIMD4(level, level, level, 1), count: 128 * 72)
        let image = try #require(PNG.image(px, width: 128, height: 72))
        let data = try #require(image.dataProvider?.data as Data?)
        let reds = stride(from: 0, to: data.count, by: 4).map { Double(data[$0]) }
        let mean = reds.reduce(0, +) / Double(reds.count)
        #expect(abs(mean - 20.3) < 0.05, "\(mean)")
        #expect(Set(reds).count >= 2)
        let plain = try #require(PNG.image(px, width: 128, height: 72, dither: false))
        #expect(Set(try #require(plain.dataProvider?.data as Data?)).count <= 2)  // 20 and 255 (alpha)
    }
}

@Suite(.serialized) struct CheckerCatchesFaults {
    @Test func brokenLoopFails() throws {
        let r = try Renderer(workingFormat: .rgba32Float)
        let p = project(LayerContent(.morph), seed: 5)
        let timing = LoopTiming(duration: 10, fps: 30)
        #expect(LoopCheck.run(renderer: r, project: p, timing: timing).passes)
        r.testPhaseScale = 0.98  // phase 1 no longer matches phase 0
        let bad = LoopCheck.run(renderer: r, project: p, timing: timing)
        #expect(!bad.loopPasses, "\(bad)")
        #expect(!bad.continuityPasses, "\(bad)")
    }

    @Test func pauseAtJoinFails() {
        // A layer that stops at the join: steps elsewhere are normal but the
        // join step is zero. Simulated with a gradient rotation whose last
        // frame equals the first.
        var g = LayerContent(.gradient)
        g.set("rotationSpeed", speed(turns: 1, duration: 10))
        g.set("colors", [RGB(hex: "#CEA753")!, RGB(hex: "#000000")!])
        let p = project(g)
        let timing = LoopTiming(fps: 30, frameCount: 300)
        var r = LoopCheck.run(renderer: renderer, project: p, timing: timing)
        #expect(r.passes, "\(r)")
        r.joinStep = 0
        #expect(!r.continuityPasses)
    }
}

@Suite struct PreviewTests {
    @Test func presentDrawsLetterboxedImage() throws {
        let r = try Renderer()
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 400, height: 400, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .managed
        let target = r.device.makeTexture(descriptor: d)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store

        var g = LayerContent(.gradient)
        g.set("colors", [RGB(1, 1, 1), RGB(1, 1, 1)])
        let p = Project(name: "White", layers: [Layer(name: "BG", content: g)])
        let cb = r.queue.makeCommandBuffer()!
        let tex = r.encode(p, phase: 0, plan: plan(p, 10), width: 160, height: 90, into: cb)
        r.encodePresent(tex, pass: pass, drawableSize: CGSize(width: 400, height: 400), pixelFormat: .bgra8Unorm, into: cb)
        let blit = cb.makeBlitCommandEncoder()!
        blit.synchronize(resource: target)
        blit.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()

        var px = [UInt8](repeating: 0, count: 400 * 400 * 4)
        target.getBytes(&px, bytesPerRow: 1600, from: MTLRegionMake2D(0, 0, 400, 400), mipmapLevel: 0)
        func at(_ x: Int, _ y: Int) -> UInt8 { px[(y * 400 + x) * 4] }
        // 16:9 in a square: white band in the middle (height 225), black above and below.
        #expect(at(200, 200) == 255)
        #expect(at(200, 50) == 0)
        #expect(at(200, 350) == 0)
    }
}

// MARK: - Multi-layer projects and the loop solver

@Suite struct StackTests {
    /// A stack of every kind of motion: a rotating background, several wander
    /// layers in different blend modes, a still one and a hidden one.
    static func stack(speedA: Double, variety: Variety = .balanced) -> Project {
        var bg = LayerContent(.gradient)
        bg.set("kind", "radial")
        bg.set("colors", [RGB(hex: "#355979")!, RGB(hex: "#101820")!, RGB(hex: "#000000")!])
        bg.set("rotationSpeed", speedA)
        var p = Project(name: "Stack", loop: LoopSettings(variety: variety), layers: [Layer(name: "Background", content: bg)])
        let modes: [BlendMode] = [.screen, .softLight, .add, .multiply, .normal]
        for (i, mode) in modes.enumerated() {
            var m = LayerContent(.morph)
            m.set("speed", i == 4 ? 0 : 0.03 + 0.02 * Double(i))
            m.set("scale", 1 + Double(i) * 0.7)
            p.addLayer(Layer(name: "Morph \(i)", opacity: 0.5, blendMode: mode, seed: UInt32(100 + i), content: m))
        }
        p.layers[3].isVisible = false
        return p
    }

    @Test(arguments: [(7.0, Variety.balanced, 60), (-23.0, .shorter, 30), (9.0, .longer, 25)])
    func solvedStackLoops(speedA: Double, variety: Variety, fps: Int) {
        var p = Self.stack(speedA: speedA, variety: variety)
        p.export.fps = fps
        let plan = p.loopPlan()
        #expect(plan.cycles(for: p.layers[0].id) >= 1)
        #expect(!plan.isAdjusted(p.layers[0].id), "\(plan)")
        let r = LoopCheck.run(renderer: renderer, project: p, plan: plan, width: 128, height: 72)
        #expect(r.passes, "\(r)")
        #expect(!r.isStill)
    }

    @Test func reorderingChangesTheImageButStillLoops() {
        var p = Self.stack(speedA: 10)
        let before = renderer.renderPixels(p, phase: 0.4, plan: p.loopPlan(), width: 64, height: 36)
        p.moveLayer(p.layers[1].id, by: 3)
        let after = renderer.renderPixels(p, phase: 0.4, plan: p.loopPlan(), width: 64, height: 36)
        #expect(LoopCheck.meanAbsDiff(before, after) > 1e-3)
        #expect(LoopCheck.run(renderer: renderer, project: p, plan: p.loopPlan(), width: 96, height: 54).passes)
    }
}

@Suite struct ParamLayoutChecks {
    typealias M = ParamLayout.Member

    @Test func catchesMismatches() {
        // Morph's real struct, minus `warp`, plus a member nobody fills.
        let layout = ParamLayout(size: 96, members: [
            M(name: "colors", offset: 0, slot: .float4Array(4)),
            M(name: "colorsCount", offset: 64, slot: .scalar(.uint)),
            M(name: "scale", offset: 68, slot: .scalar(.float)),
            M(name: "contrast", offset: 72, slot: .scalar(.float)),
            M(name: "sparkle", offset: 76, slot: .scalar(.float)),
            M(name: "loopCycles", offset: 80, slot: .scalar(.float)),
        ])
        let problems = layout.problems(for: .morph)
        #expect(problems.contains { $0.hasPrefix("warp") }, "\(problems)")
        #expect(problems.contains { $0.hasPrefix("sparkle") }, "\(problems)")
        #expect(problems.contains { $0.hasPrefix("loopCycles") }, "\(problems)")
        #expect(problems.contains { $0.hasPrefix("speed") }, "\(problems)")  // no wanderRadius
    }

    @Test func packsByName() {
        let layout = ParamLayout(size: 32, members: [
            M(name: "kind", offset: 0, slot: .scalar(.uint)),
            M(name: "angle", offset: 4, slot: .scalar(.float)),
            M(name: "loopCycles", offset: 8, slot: .scalar(.float)),
        ])
        var g = LayerContent(.gradient)
        g.set("kind", "radial")
        g.set("angle", 45)
        g.set("rotationSpeed", -10)
        let b = layout.pack(g, cycles: 3, duration: 20)
        func u32(_ o: Int) -> UInt32 { b[o..<o + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
        func f32(_ o: Int) -> Float { b[o..<o + 4].withUnsafeBytes { $0.loadUnaligned(as: Float.self) } }
        #expect(u32(0) == 1)       // "radial" is the second choice
        #expect(f32(4) == 45)
        #expect(f32(8) == -3)      // signed like the speed
    }
}

// MARK: - Motion intensity and maximum length

@Suite struct MotionIntensityRenderTests {
    /// One of each motion style: a turning gradient (continuous), morphing
    /// colour (wander), snow (lifetimes) and a bobbing picture.
    func stack() -> Project {
        var p = Project(name: "M", layers: [Layer(.gradient, name: "Background", seed: 2)])
        p.layers[0].content.set("rotationSpeed", 12)
        p.addLayer(Layer(.morph, seed: 3))
        p.addLayer(Layer(.snow, seed: 4))
        var pic = Layer(.picture, seed: 5)
        pic.content.set("image", "logo.png")
        pic.content.set("speed", 6)
        p.addLayer(pic)
        return p
    }

    @Test(arguments: [0.0, 0.25, 0.6, 1.7])
    func rendersAsIfEverySpeedWereScaled(k: Double) {
        // Intensity k renders the same as the speeds scaled by hand (within
        // their ranges), at the same timing.
        let r = imageRenderer()
        var a = stack()
        a.loop.motionIntensity = k
        var b = stack()
        for i in b.layers.indices { b.layers[i].content = b.layers[i].content.scaledMotion(by: k) }
        let t = LoopTiming(duration: 20, fps: 30)
        for ph in [0.0, 0.31, 0.77] {
            #expect(r.renderPixels(a, phase: ph, plan: a.loopPlan(timing: t), width: 96, height: 54)
                    == r.renderPixels(b, phase: ph, plan: b.loopPlan(timing: t), width: 96, height: 54), "\(k) \(ph)")
        }
        // And differently from intensity 1.
        let one = stack()
        #expect(LoopCheck.meanAbsDiff(r.renderPixels(a, phase: 0.31, plan: a.loopPlan(timing: t), width: 96, height: 54),
                                      r.renderPixels(one, phase: 0.31, plan: one.loopPlan(timing: t), width: 96, height: 54)) > 1e-3)
    }

    @Test(arguments: [(0.0, nil), (0.25, nil), (1.8, nil), (1.0, 12.0), (0.5, 15.0), (2.0, 8.0)] as [(Double, Double?)])
    func loopsAndIsContinuous(k: Double, longest: Double?) {
        // With the solver's own plan, as the app and export use it.
        var p = stack()
        p.loop.motionIntensity = k
        p.loop.maxDuration = longest
        p.export.fps = 30
        let plan = p.loopPlan()
        if let longest { #expect(plan.duration <= longest + 1e-9, "\(plan)") }
        let r = LoopCheck.run(renderer: imageRenderer(), project: p, timing: plan.timing, width: 96, height: 54)
        #expect(r.passes, "\(k) \(String(describing: longest)): \(r)")
        #expect(!r.isStill)  // at 0, snow still falls at its slowest
    }
}
