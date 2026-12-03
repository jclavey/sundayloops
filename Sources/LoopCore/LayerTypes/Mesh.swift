extension LayerType {
    /// Mesh gradient: soft pools of colour around points that drift slowly in
    /// the wander loop style. Shader: `layer_mesh` in `Shaders/layer-mesh.metal`.
    public static let mesh = LayerType(
        id: "mesh",
        name: "Mesh gradient",
        summary: "Mesh gradient: soft pools of colour around points that drift slowly.",
        role: .background,
        category: .colour,
        params: [
            ParamSpec("colors", "Colours", .colors(min: 2, max: 5),
                      default: .colors([RGB(hex: "#08111F")!, RGB(hex: "#355979")!, RGB(hex: "#1C2B44")!,
                                        RGB(hex: "#A3824C")!]),
                      group: "Colours", palette: .darkest(4)),
            // Colour points across the frame. The seed places them.
            ParamSpec("points", "Points", .number(range: 3...12, format: "%.0f"), default: .number(7), group: "Shape"),
            // Width of each pool of colour, relative to the spacing between points.
            ParamSpec("softness", "Softness", .number(range: 0.3...1.5, format: "%.2f"), default: .number(0.7),
                      group: "Shape"),
            // How far points wander, in frame heights.
            ParamSpec("drift", "Drift", .number(range: 0...0.5, format: "%.2f"), default: .number(0.25),
                      group: "Motion: wander"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.05),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_mesh",
        motionNote: "Points drift and return by another route. Fits any loop length."
    )
}
