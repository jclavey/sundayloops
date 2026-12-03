extension LayerType {
    /// "Aurora / silk waves": ribbons of light that ripple across the frame
    /// in the wander loop style. Silk is a smooth ribbon with a sheen; aurora
    /// is a curtain with rays rising from a brighter lower edge.
    /// Shader: `layer_aurora` in `Shaders/layer-aurora.metal`.
    public static let aurora = LayerType(
        id: "aurora",
        name: "Aurora / silk waves",
        summary: "Aurora or silk waves: ribbons of light rippling across the frame. Silk is a smooth ribbon with a sheen; aurora is a curtain with rays rising from a brighter lower edge.",
        role: .overlay,
        category: .light,
        params: [
            ParamSpec("look", "Look", .choice([Choice("silk", "Silk"), Choice("aurora", "Aurora")]),
                      default: .choice("silk"), group: "Shape"),
            ParamSpec("colors", "Colours", .colors(min: 1, max: 4),
                      default: .colors([RGB(hex: "#CEA753")!, RGB(hex: "#6F9AC1")!, RGB(hex: "#3374B0")!]),
                      group: "Colours", palette: .lightest(3)),
            ParamSpec("bands", "Bands", .number(range: 1...6, format: "%.0f"), default: .number(3), group: "Shape"),
            // Up and down from the middle of the frame, in frame heights.
            ParamSpec("position", "Position", .number(range: -0.4...0.4, format: "%.2f"), default: .number(0),
                      group: "Shape"),
            // How far the waves rise and fall, in frame heights.
            ParamSpec("height", "Wave height", .number(range: 0...0.4, format: "%.2f"), default: .number(0.15),
                      group: "Shape"),
            // Wave crests per frame height, roughly.
            ParamSpec("waves", "Waves", .number(range: 0.2...3, format: "%.2f"), default: .number(0.8),
                      group: "Shape"),
            // Ribbon thickness, in frame heights.
            ParamSpec("thickness", "Thickness", .number(range: 0.01...0.3, format: "%.2f"), default: .number(0.06),
                      group: "Shape"),
            // 1: edges fade all the way in; low: crisper edges.
            ParamSpec("softness", "Softness", .number(range: 0.05...1, format: "%.2f"), default: .number(0.7),
                      group: "Shape"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.04),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_aurora",
        defaultOpacity: 0.7,
        defaultBlend: .screen,
        motionNote: "Waves ripple and return by another route. Fits any loop length."
    )
}
