extension LayerType {
    /// "Blurry blobs": soft discs of colour that drift and swell in the
    /// wander loop style. Shader: `layer_blobs` in `Shaders/layer-blobs.metal`.
    public static let blobs = LayerType(
        id: "blobs",
        name: "Blurry blobs",
        summary: "Blurry blobs: soft discs of colour that drift and swell.",
        role: .overlay,
        category: .colour,
        params: [
            ParamSpec("colors", "Colours", .colors(min: 1, max: 5),
                      default: .colors([RGB(hex: "#CEA753")!, RGB(hex: "#3374B0")!, RGB(hex: "#6F9AC1")!]),
                      group: "Colours", palette: .lightest(3)),
            // The seed places them.
            ParamSpec("count", "Count", .number(range: 1...12, format: "%.0f"), default: .number(6), group: "Shape"),
            // Radius in frame heights.
            ParamSpec("size", "Size", .number(range: 0.05...0.6, format: "%.2f"), default: .number(0.25), group: "Shape"),
            // 1: fades all the way from the middle; low: a firmer disc with a soft rim.
            ParamSpec("softness", "Softness", .number(range: 0.1...1, format: "%.2f"), default: .number(0.9),
                      group: "Shape"),
            // How far blobs wander, in frame heights.
            ParamSpec("drift", "Drift", .number(range: 0...0.6, format: "%.2f"), default: .number(0.3),
                      group: "Motion: wander"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.05),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_blobs",
        defaultOpacity: 0.6,
        defaultBlend: .screen,
        motionNote: "Blobs drift, swell and return by another route. Fits any loop length."
    )
}
