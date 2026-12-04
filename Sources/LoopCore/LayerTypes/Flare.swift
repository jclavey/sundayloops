extension LayerType {
    /// "Lens flare / light leak", in the wander loop style. A flare is a
    /// bright source with a soft streak and a chain of ghost discs on the
    /// line through the middle of the frame; the source wanders and the
    /// ghosts follow. A light leak is a few large warm glows coming in from
    /// the sides, drifting and breathing. Not on the particle core: there are
    /// only a handful of elements. Shader: `layer_flare` in `Shaders/layer-flare.metal`.
    public static let flare = LayerType(
        id: "flare",
        name: "Lens flare / light leak",
        summary: "Lens flare or light leak. A flare is a bright source with a soft streak and ghost discs; a light leak is a few large warm glows coming in from the sides.",
        role: .overlay,
        category: .light,
        params: [
            ParamSpec("look", "Look", .choice([Choice("flare", "Lens flare"), Choice("leak", "Light leak")]),
                      default: .choice("flare"), group: "Shape"),
            // Flare: the source's colour first, then the ghosts'. Leak: one
            // colour per glow in turn, with the first in the middle of each.
            ParamSpec("colors", "Colours", .colors(min: 1, max: 4),
                      default: .colors([RGB(hex: "#FFE2B0")!, RGB(hex: "#FF9A5C")!, RGB(hex: "#8FB8FF")!]),
                      group: "Colours", palette: .lightest(3)),
            // Where the source sits, as in every layer type: 0 to 1 across from
            // the left, and up from the bottom; a little outside is off the frame.
            ParamSpec("x", "Source across", .number(range: -0.1...1.1, format: "%.2f"), default: .number(0.19),
                      group: "Shape", visibleWhen: ("look", ["flare"])),
            ParamSpec("y", "Source up", .number(range: 0...1, format: "%.2f"), default: .number(0.8),
                      group: "Shape", visibleWhen: ("look", ["flare"])),
            ParamSpec("ghosts", "Ghosts", .number(range: 0...10, format: "%.0f"), default: .number(6),
                      group: "Shape", visibleWhen: ("look", ["flare"])),
            // A thin horizontal streak through the source.
            ParamSpec("streak", "Streak", .number(range: 0...1, format: "%.2f"), default: .number(0.4),
                      group: "Shape", visibleWhen: ("look", ["flare"])),
            ParamSpec("count", "Glows", .number(range: 1...4, format: "%.0f"), default: .number(2),
                      group: "Shape", visibleWhen: ("look", ["leak"])),
            // Radius of each glow, in frame heights.
            ParamSpec("size", "Size", .number(range: 0.3...1.5, format: "%.2f"), default: .number(0.8),
                      group: "Shape", visibleWhen: ("look", ["leak"])),
            ParamSpec("intensity", "Intensity", .number(range: 0...1.5, format: "%.2f"), default: .number(0.8),
                      group: "Shape"),
            // How far the source or glows wander, in frame heights.
            ParamSpec("drift", "Drift", .number(range: 0...0.5, format: "%.2f"), default: .number(0.12),
                      group: "Motion: wander"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.04),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_flare",
        defaultOpacity: 0.9,
        defaultBlend: .screen,
        motionNote: "The light wanders and breathes, returning by another route. Fits any loop length."
    )
}
