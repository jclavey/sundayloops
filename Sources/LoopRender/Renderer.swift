import Foundation
import LoopCore
import Metal

public enum RenderError: Error, CustomStringConvertible {
    case noDevice
    case noLibrary
    case setup(String)

    public var description: String {
        switch self {
        case .noDevice: "No Metal GPU found"
        case .noLibrary: "Shader library LoopShaders.metallib not found"
        case .setup(let s): s
        }
    }
}

/// Renders a project at a phase. Every frame is a pure function of the
/// project, the phase and the loop duration: nothing is carried between frames.
public final class Renderer: @unchecked Sendable {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    /// Composite format. 16-bit float for preview and export; tests use 32-bit.
    public let workingFormat: MTLPixelFormat

    let library: MTLLibrary
    private let gradientPSO: MTLComputePipelineState
    private let morphPSO: MTLComputePipelineState
    private let yuvPSO: MTLComputePipelineState
    private let toBufferPSO: MTLComputePipelineState
    private let hashPSO: MTLComputePipelineState

    private var targets: [MTLTexture] = []
    /// Tests only: scales the phase to simulate a broken loop.
    var testPhaseScale: Double = 1
    private let lock = NSLock()

    public init(device: MTLDevice? = nil, workingFormat: MTLPixelFormat = .rgba16Float) throws {
        guard let device = device ?? GPU.preferredDevice() else { throw RenderError.noDevice }
        guard let url = ShaderLibrary.url() else { throw RenderError.noLibrary }
        self.device = device
        self.workingFormat = workingFormat
        guard let queue = device.makeCommandQueue() else { throw RenderError.setup("No command queue") }
        self.queue = queue
        let lib = try device.makeLibrary(URL: url)
        library = lib
        func pso(_ name: String) throws -> MTLComputePipelineState {
            guard let f = lib.makeFunction(name: name) else { throw RenderError.setup("Missing shader \(name)") }
            return try device.makeComputePipelineState(function: f)
        }
        gradientPSO = try pso("layer_gradient")
        morphPSO = try pso("layer_morph")
        yuvPSO = try pso("to_yuv420")
        toBufferPSO = try pso("to_buffer")
        hashPSO = try pso("hash_probe")
    }

    // MARK: - Compositing

    private func pingPong(width: Int, height: Int) -> (MTLTexture, MTLTexture) {
        lock.lock(); defer { lock.unlock() }
        if targets.count == 2, targets[0].width == width, targets[0].height == height {
            return (targets[0], targets[1])
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: workingFormat, width: width, height: height, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        targets = (0..<2).map { _ in device.makeTexture(descriptor: d)! }
        return (targets[0], targets[1])
    }

    /// Encodes the full layer stack. `plan` gives the loop length and each
    /// layer's whole cycles per loop (from `project.loopPlan()`). Returns the
    /// texture holding the result, which is reused by the next call with the same size.
    @discardableResult
    public func encode(
        _ project: Project, phase: Double, plan: LoopPlan, width: Int, height: Int,
        into cb: MTLCommandBuffer
    ) -> MTLTexture {
        let duration = plan.duration
        let (a, b) = pingPong(width: width, height: height)
        var src = b, dst = a
        var layers = project.layers.filter(\.isVisible)
        if layers.isEmpty {
            var black = GradientSettings()
            black.colors = [RGB(0, 0, 0), RGB(0, 0, 0)]
            layers = [Layer(name: "Black", content: .gradient(black))]
        }
        guard let enc = cb.makeComputeCommandEncoder() else { return dst }
        for (index, layer) in layers.enumerated() {
            var u = LayerUniforms(
                size: SIMD2(Float(width), Float(height)),
                phase: Float(phase * testPhaseScale),
                duration: Float(duration),
                opacity: Float(min(max(layer.opacity, 0), 1)),
                blendMode: layer.blendMode.shaderIndex,
                seed: layer.seed,
                isBackground: index == 0 ? 1 : 0)
            switch layer.content {
            case .gradient(let g):
                var p = Self.params(g, turns: plan.cycles(for: layer.id))
                enc.setComputePipelineState(gradientPSO)
                enc.setBytes(&p, length: MemoryLayout<GradientParams>.stride, index: 1)
            case .morph(let m):
                var p = Self.params(m, duration: duration)
                enc.setComputePipelineState(morphPSO)
                enc.setBytes(&p, length: MemoryLayout<MorphParams>.stride, index: 1)
            }
            enc.setBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
            enc.setTexture(src, index: 0)
            enc.setTexture(dst, index: 1)
            dispatch(enc, width: width, height: height)
            swap(&src, &dst)
        }
        enc.endEncoding()
        return src
    }

    private func dispatch(_ enc: MTLComputeCommandEncoder, width: Int, height: Int) {
        let tg = MTLSize(width: 16, height: 16, depth: 1)
        let groups = MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: tg)
    }

    static func oklabColors(_ colors: [RGB]) -> (ColorArray4, UInt32) {
        var cs = colors.isEmpty ? [RGB(0, 0, 0)] : Array(colors.prefix(4))
        if cs.count == 1 { cs.append(cs[0]) }
        let v = cs.map { c -> SIMD4<Float> in
            let l = Oklab.fromRGB(c)
            return SIMD4(Float(l.x), Float(l.y), Float(l.z), 0)
        }
        let z = SIMD4<Float>(repeating: 0)
        let arr = (v[0], v[1], v.count > 2 ? v[2] : z, v.count > 3 ? v[3] : z)
        return (arr, UInt32(v.count))
    }

    static func params(_ g: GradientSettings, turns: Int) -> GradientParams {
        let (cs, n) = oklabColors(g.colors)
        let signedTurns = g.rotationSpeed == 0 ? 0 : (g.rotationSpeed > 0 ? turns : -turns)
        return GradientParams(
            colors: cs, count: n,
            kind: g.kind == .linear ? 0 : 1,
            angle: Float(g.angle * .pi / 180),
            turns: Float(signedTurns),
            center: SIMD2(Float(g.centerX), Float(g.centerY)),
            radius: Float(g.radius))
    }

    static func params(_ m: MorphSettings, duration: Double) -> MorphParams {
        let (cs, n) = oklabColors(m.colors)
        return MorphParams(
            colors: cs, count: n,
            scale: Float(m.scale), warp: Float(m.warp), contrast: Float(m.contrast),
            radius: Float(Wander.radius(speed: m.speed, duration: duration)))
    }

    // MARK: - Output

    /// Converts the composite to 8-bit 4:2:0 video-range Rec. 709 planes.
    public func encodeYUV(
        source: MTLTexture, luma: MTLTexture, chroma: MTLTexture, frameIndex: Int, dither: Double = 1, grain: Double = 1,
        into cb: MTLCommandBuffer
    ) {
        guard let enc = cb.makeComputeCommandEncoder() else { return }
        var o = OutputUniforms(frameIndex: UInt32(truncatingIfNeeded: frameIndex), dither: Float(dither), grain: Float(grain))
        enc.setComputePipelineState(yuvPSO)
        enc.setTexture(source, index: 0)
        enc.setTexture(luma, index: 1)
        enc.setTexture(chroma, index: 2)
        enc.setBytes(&o, length: MemoryLayout<OutputUniforms>.stride, index: 0)
        dispatch(enc, width: chroma.width, height: chroma.height)
        enc.endEncoding()
    }

    /// Renders one frame and reads it back as RGBA floats, row by row from the top.
    public func renderPixels(_ project: Project, phase: Double, plan: LoopPlan, width: Int, height: Int) -> [SIMD4<Float>] {
        let count = width * height
        let buf = device.makeBuffer(length: count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)!
        let cb = queue.makeCommandBuffer()!
        let tex = encode(project, phase: phase, plan: plan, width: width, height: height, into: cb)
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(toBufferPSO)
        enc.setTexture(tex, index: 0)
        enc.setBuffer(buf, offset: 0, index: 0)
        dispatch(enc, width: width, height: height)
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let p = buf.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
        return Array(UnsafeBufferPointer(start: p, count: count))
    }

    /// Runs the shader hash on the GPU, for the GPU/CPU agreement test.
    public func gpuHash(_ inputs: [SIMD4<UInt32>]) -> [UInt32] {
        let inBuf = device.makeBuffer(bytes: inputs, length: inputs.count * 16, options: .storageModeShared)!
        let outBuf = device.makeBuffer(length: inputs.count * 4, options: .storageModeShared)!
        let cb = queue.makeCommandBuffer()!
        let enc = cb.makeComputeCommandEncoder()!
        enc.setComputePipelineState(hashPSO)
        enc.setBuffer(inBuf, offset: 0, index: 0)
        enc.setBuffer(outBuf, offset: 0, index: 1)
        enc.dispatchThreads(MTLSize(width: inputs.count, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        let p = outBuf.contents().bindMemory(to: UInt32.self, capacity: inputs.count)
        return Array(UnsafeBufferPointer(start: p, count: inputs.count))
    }

    // MARK: - Preview

    private var presentPSO: MTLRenderPipelineState?

    /// Draws `texture` into a render pass (a view's drawable), scaled to fit
    /// with letterboxing.
    public func encodePresent(
        _ texture: MTLTexture, pass: MTLRenderPassDescriptor, drawableSize: CGSize, pixelFormat: MTLPixelFormat,
        into cb: MTLCommandBuffer
    ) {
        if presentPSO == nil || presentPSO?.label != "\(pixelFormat.rawValue)" {
            let d = MTLRenderPipelineDescriptor()
            d.label = "\(pixelFormat.rawValue)"
            d.vertexFunction = library.makeFunction(name: "present_vertex")
            d.fragmentFunction = library.makeFunction(name: "present_fragment")
            d.colorAttachments[0].pixelFormat = pixelFormat
            presentPSO = try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let pso = presentPSO, let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let aspect = Double(texture.width) / Double(texture.height)
        var w = Double(drawableSize.width), h = w / aspect
        if h > Double(drawableSize.height) { h = Double(drawableSize.height); w = h * aspect }
        enc.setViewport(MTLViewport(originX: (Double(drawableSize.width) - w) / 2, originY: (Double(drawableSize.height) - h) / 2,
                                    width: w, height: h, znear: 0, zfar: 1))
        enc.setRenderPipelineState(pso)
        enc.setFragmentTexture(texture, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Exposed for tests.
    public static var layoutChecks: [(String, Int, Int)] { ShaderLayout.expected }
}
