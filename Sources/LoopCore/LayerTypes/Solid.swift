extension LayerType {
    /// One flat colour. As an overlay, it tints what's below through its
    /// blend mode (multiply or soft light, say). Shader: `layer_solid` in
    /// `Shaders/layer-solid.metal`.
    public static let solid = LayerType(
        id: "solid",
        name: "Solid colour",
        summary: "One flat colour. As an overlay it tints what's below through its blend mode (multiply or soft light, say).",
        role: .either,
        category: .colour,
        params: [
            // A one-colour palette, so changing the background's type keeps its first colour.
            ParamSpec("colors", "Colour", .colors(min: 1, max: 1),
                      default: .colors([RGB(hex: "#0E1A2B")!]), group: "Colour", palette: .darkest(1)),
        ],
        motion: .none,
        shader: "layer_solid",
        defaultOpacity: 0.5,
        defaultBlend: .softLight
    )
}
