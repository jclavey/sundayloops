extension LayerType {
    /// "Morphing colour": domain-warped noise drifting in the wander loop
    /// style. Shader: `layer_morph` in `Shaders/layer-morph.metal`.
    public static let morph = LayerType(
        id: "morph",
        name: "Morphing colour",
        summary: "Morphing colour: domain-warped noise in a palette, drifting organically.",
        role: .overlay,
        category: .colour,
        params: [
            ParamSpec("colors", "Colours", .colors(min: 2, max: 4),
                      default: .colors([RGB(hex: "#08111F")!, RGB(hex: "#355979")!, RGB(hex: "#A3824C")!]),
                      group: "Colours"),
            // Noise cells per frame height.
            ParamSpec("scale", "Scale", .number(range: 0.3...6, format: "%.2f"), default: .number(1.6), group: "Shape"),
            ParamSpec("warp", "Warp", .number(range: 0...2, format: "%.2f"), default: .number(0.8), group: "Shape"),
            ParamSpec("contrast", "Contrast", .number(range: 0.2...3, format: "%.2f"), default: .number(1), group: "Shape"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.05),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_morph",
        defaultOpacity: 0.6,
        defaultBlend: .screen,
        motionNote: "Drifts and returns by another route. Fits any loop length."
    )
}
