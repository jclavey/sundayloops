import simd

// Mirrors of `Shaders/ShaderTypes.h`. Field order and sizes must match.

struct LayerUniforms {
    var size: SIMD2<Float>
    var phase: Float
    var duration: Float
    var opacity: Float
    var blendMode: UInt32
    var seed: UInt32
    var isBackground: UInt32
}

struct OutputUniforms {
    var frameIndex: UInt32
    var dither: Float
    var grain: Float = 1
    var pad1: UInt32 = 0
}

enum ShaderLayout {
    /// Expected sizes of the Metal structs, checked by a test.
    static let expected: [(String, Int, Int)] = [
        ("LayerUniforms", MemoryLayout<LayerUniforms>.stride, 32),
        ("OutputUniforms", MemoryLayout<OutputUniforms>.stride, 16),
    ]
}
