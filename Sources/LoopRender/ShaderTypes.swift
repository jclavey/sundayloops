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

typealias ColorArray4 = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

struct GradientParams {
    var colors: ColorArray4
    var count: UInt32
    var kind: UInt32
    var angle: Float
    var turns: Float
    var center: SIMD2<Float>
    var radius: Float
    var pad: Float = 0
}

struct MorphParams {
    var colors: ColorArray4
    var count: UInt32
    var scale: Float
    var warp: Float
    var contrast: Float
    var radius: Float
    var pad0: Float = 0
    var pad1: Float = 0
    var pad2: Float = 0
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
        ("GradientParams", MemoryLayout<GradientParams>.stride, 96),
        ("MorphParams", MemoryLayout<MorphParams>.stride, 96),
        ("OutputUniforms", MemoryLayout<OutputUniforms>.stride, 16),
    ]
}
