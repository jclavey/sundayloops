extension LayerType {
    /// Linear or radial gradient. A linear one can rotate; a radial one's
    /// centre can circle. Shader: `layer_gradient` in `Shaders/layer-gradient.metal`.
    public static let gradient = LayerType(
        id: "gradient",
        name: "Gradient",
        summary: "Linear or radial gradient of 2 to 4 colours. A linear one can rotate; a radial one's centre can circle.",
        role: .background,
        category: .colour,
        params: [
            ParamSpec("kind", "Kind", .choice([Choice("linear", "Linear"), Choice("radial", "Radial")]),
                      default: .choice("linear"), group: "Gradient"),
            ParamSpec("colors", "Colours", .colors(min: 2, max: 4),
                      default: .colors([RGB(hex: "#0E1A2B")!, RGB(hex: "#020305")!]), group: "Gradient",
                      palette: .darkest(2)),
            // Degrees; 90 runs bottom to top.
            ParamSpec("angle", "Angle", .number(range: 0...360, format: "%.0f°"),
                      default: .number(90), group: "Gradient", visibleWhen: ("kind", ["linear"])),
            // Position, as in every layer type: 0 to 1 across from the left, and up from the bottom.
            ParamSpec("x", "Centre across", .number(range: 0...1, format: "%.2f"),
                      default: .number(0.5), group: "Gradient", visibleWhen: ("kind", ["radial"])),
            ParamSpec("y", "Centre up", .number(range: 0...1, format: "%.2f"),
                      default: .number(0.5), group: "Gradient", visibleWhen: ("kind", ["radial"])),
            ParamSpec("radius", "Radius", .number(range: 0.2...2, format: "%.2f"),
                      default: .number(0.9), group: "Gradient", visibleWhen: ("kind", ["radial"])),
            // Degrees per second, anticlockwise when positive. 6°/s is one turn a
            // minute, the slowest that fits a whole turn into a 60s loop.
            ParamSpec("rotationSpeed", "Speed",
                      .signedSpeed(range: 6...36, format: "%.1f°/s", directions: ("Anticlockwise", "Clockwise")),
                      default: .number(0), group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "rotationSpeed", perCycle: 360, noun: "turn"),
        shader: "layer_gradient",
        motionNote: "A linear gradient rotates; a radial one's centre circles."
    )
}
