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
    var bg = GradientSettings()
    bg.colors = [RGB(hex: "#101820")!, RGB(hex: "#000000")!]
    var layers = [Layer(name: "Background", content: .gradient(bg))]
    if case .gradient = content {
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
    var kind: GradientSettings.Kind
    var turns: Int
    var testDescription: String { "\(kind) \(turns) turns" }
}

@Suite struct GradientLoopTests {
    static let cases = [
        GradientCase(kind: .linear, turns: 0), GradientCase(kind: .linear, turns: 1), GradientCase(kind: .linear, turns: -2),
        GradientCase(kind: .radial, turns: 0), GradientCase(kind: .radial, turns: 1), GradientCase(kind: .radial, turns: 3),
    ]

    @Test(arguments: cases, [(10.0, 24), (17.3, 60), (60.0, 30)])
    func loopsAndIsContinuous(c: GradientCase, timing: (Double, Int)) {
        var g = GradientSettings()
        let t = LoopTiming(duration: timing.0, fps: timing.1)
        g.kind = c.kind
        g.rotationSpeed = speed(turns: c.turns, duration: t.duration)
        g.colors = [RGB(hex: "#CEA753")!, RGB(hex: "#3374B0")!, RGB(hex: "#000000")!]
        let p = project(.gradient(g))
        #expect(p.loopPlan(timing: t).cycles(for: p.layers[0].id) == abs(c.turns))
        let r = LoopCheck.run(renderer: renderer, project: p, timing: t)
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        if c.turns != 0 { #expect(!r.isStill, "should move: \(r)") }
    }

    @Test func darkGradientIsSmooth() {
        // Neighbouring pixels in a dark gradient change by far less than one 8-bit step.
        let p = renderer.renderPixels(project(.gradient(GradientSettings())), phase: 0, plan: plan(project(.gradient(GradientSettings())), 20), width: 32, height: 1080)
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
        var m = MorphSettings()
        m.speed = c.speed
        m.warp = c.warp
        let r = LoopCheck.run(renderer: renderer, project: project(.morph(m), seed: c.seed), timing: LoopTiming(duration: timing.0, fps: timing.1))
        #expect(r.loopPasses, "\(r)")
        #expect(r.continuityPasses, "\(r)")
        #expect(!r.isStill, "should move: \(r)")
    }

    @Test func seedChangesTheResult() {
        let p1 = project(.morph(MorphSettings()), seed: 1), p2 = project(.morph(MorphSettings()), seed: 2)
        let a = renderer.renderPixels(p1, phase: 0.3, plan: plan(p1, 20), width: 64, height: 36)
        let b = renderer.renderPixels(p2, phase: 0.3, plan: plan(p2, 20), width: 64, height: 36)
        #expect(LoopCheck.meanAbsDiff(a, b) > 0.01)
    }

    @Test func sameInputsGiveSameFrame() {
        let p = project(.morph(MorphSettings()), seed: 9)
        let a = renderer.renderPixels(p, phase: 0.61, plan: plan(p, 20), width: 64, height: 36)
        let b = renderer.renderPixels(p, phase: 0.61, plan: plan(p, 20), width: 64, height: 36)
        #expect(a == b)
    }

    @Test func apparentSpeedDoesNotDependOnDuration() {
        // One frame step at 60 fps should look about the same in a 10s and a 40s loop.
        let p = project(.morph(MorphSettings()), seed: 3)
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
        var p = project(.morph(MorphSettings()))
        p.layers[1].blendMode = mode
        let r = LoopCheck.run(renderer: renderer, project: p, timing: LoopTiming(duration: 12, fps: 30), width: 96, height: 54)
        #expect(r.passes, "\(r)")
    }
}

@Suite(.serialized) struct CheckerCatchesFaults {
    @Test func brokenLoopFails() throws {
        let r = try Renderer(workingFormat: .rgba32Float)
        let p = project(.morph(MorphSettings()), seed: 5)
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
        var g = GradientSettings()
        g.rotationSpeed = speed(turns: 1, duration: 10)
        g.colors = [RGB(hex: "#CEA753")!, RGB(hex: "#000000")!]
        let p = project(.gradient(g))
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

        var g = GradientSettings()
        g.colors = [RGB(1, 1, 1), RGB(1, 1, 1)]
        let p = Project(name: "White", layers: [Layer(name: "BG", content: .gradient(g))])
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
        var bg = GradientSettings()
        bg.kind = .radial
        bg.colors = [RGB(hex: "#355979")!, RGB(hex: "#101820")!, RGB(hex: "#000000")!]
        bg.rotationSpeed = speedA
        var p = Project(name: "Stack", loop: LoopSettings(variety: variety), layers: [Layer(name: "Background", content: .gradient(bg))])
        let modes: [BlendMode] = [.screen, .softLight, .add, .multiply, .normal]
        for (i, mode) in modes.enumerated() {
            var m = MorphSettings()
            m.speed = i == 4 ? 0 : 0.03 + 0.02 * Double(i)
            m.scale = 1 + Double(i) * 0.7
            p.addLayer(Layer(name: "Morph \(i)", opacity: 0.5, blendMode: mode, seed: UInt32(100 + i), content: .morph(m)))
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
