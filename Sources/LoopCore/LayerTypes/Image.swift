extension LayerType {
    /// A still image filling the frame, with an optional slow pan and zoom
    /// that loops, blur, darken, and tint or duotone. Shader: `layer_image`
    /// in `Shaders/layer-image.metal`.
    public static let image = LayerType(
        id: "image",
        name: "Image",
        summary: "A still image filling the frame, with an optional slow pan and zoom, blur, darken, and tint or duotone.",
        role: .background,
        category: .images,
        params: [
            ParamSpec("image", "Image", .image, default: .choice(""), group: "Image"),
            // Blur radius, as a fraction of 4% of the frame height.
            ParamSpec("blur", "Blur", .number(range: 0...1, format: "%.2f"), default: .number(0), group: "Adjust"),
            ParamSpec("darken", "Darken", .number(range: 0...0.9, format: "%.2f"), default: .number(0.3), group: "Adjust"),
            ParamSpec("treatment", "Colour",
                      .choice([Choice("none", "Original"), Choice("tint", "Tint"), Choice("duotone", "Duotone")]),
                      default: .choice("none"), group: "Colour"),
            ParamSpec("tint", "Tint", .colors(min: 1, max: 1), default: .colors([RGB(hex: "#A3824C")!]),
                      group: "Colour", visibleWhen: ("treatment", ["tint"]), palette: .accent),
            // Shadows, then highlights.
            ParamSpec("duotone", "Shadows and highlights", .colors(min: 2, max: 2),
                      default: .colors([RGB(hex: "#08111F")!, RGB(hex: "#6F9AC1")!]),
                      group: "Colour", visibleWhen: ("treatment", ["duotone"]), palette: .darkAndLight),
            ParamSpec("amount", "Amount", .number(range: 0...1, format: "%.2f"), default: .number(1),
                      group: "Colour", visibleWhen: ("treatment", ["tint", "duotone"])),
            // Radius of the circle the view pans around, in frame heights.
            ParamSpec("pan", "Pan", .number(range: 0...0.1, format: "%.3f"), default: .number(0.03),
                      group: "Motion: continuous"),
            // Extra zoom at the furthest point of each cycle.
            ParamSpec("zoom", "Zoom", .number(range: 0...0.2, format: "%.2f"), default: .number(0.05),
                      group: "Motion: continuous"),
            // Pan-and-zoom cycles per minute. 1 a minute is the slowest that fits a 60s loop.
            ParamSpec("speed", "Speed",
                      .signedSpeed(range: 1...6, format: "%.1f/min", directions: ("Anticlockwise", "Clockwise")),
                      default: .number(3), group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 60, noun: "cycle"),
        shader: "layer_image",
        motionNote: "The view circles and gently zooms in and out."
    )
}
