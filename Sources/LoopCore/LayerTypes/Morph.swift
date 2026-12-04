extension LayerType {
    /// "Morphing colour": domain-warped noise drifting in the wander loop
    /// style, colouring with a palette or distorting an image.
    /// Shader: `layer_morph` in `Shaders/layer-morph.metal`.
    public static let morph = LayerType(
        id: "morph",
        name: "Morphing colour",
        summary: "Morphing colour: domain-warped noise in a palette, drifting organically; or an image filling the frame, slowly distorted by the same flowing warp, like seen through moving water.",
        role: .overlay,
        category: .colour,
        params: [
            // Colours: noise through the colours. Image: the image, warped.
            ParamSpec("source", "Source", .choice([Choice("colors", "Colours"), Choice("image", "Image")]),
                      default: .choice("colors"), group: "Source"),
            ParamSpec("colors", "Colours", .colors(min: 2, max: 4),
                      default: .colors([RGB(hex: "#08111F")!, RGB(hex: "#355979")!, RGB(hex: "#A3824C")!]),
                      group: "Source", visibleWhen: ("source", ["colors"])),
            // Covers the frame; its transparency is kept.
            ParamSpec("image", "Image", .image, default: .choice(""), group: "Source",
                      visibleWhen: ("source", ["image"])),
            // Noise cells per frame height.
            ParamSpec("scale", "Scale", .number(range: 0.3...6, format: "%.2f"), default: .number(1.6), group: "Shape"),
            // With an image, each unit moves it up to 0.06 frame heights.
            ParamSpec("warp", "Warp", .number(range: 0...2, format: "%.2f"), default: .number(0.8), group: "Shape"),
            ParamSpec("contrast", "Contrast", .number(range: 0.2...3, format: "%.2f"), default: .number(1), group: "Shape",
                      visibleWhen: ("source", ["colors"])),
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
