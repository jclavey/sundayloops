extension LayerType {
    /// "Sprites": particles drawn from an image (a star, a holly sprig, a
    /// flake of gold foil), in the image's own colours or tinted, on depth
    /// planes, travelling or floating in place, fading in and out, with an
    /// optional random turn and slow spin. Built on the particle core.
    /// Shader: `layer_sprites` in `Shaders/layer-sprites.metal`.
    public static let sprites = LayerType(
        id: "sprites",
        name: "Sprites",
        summary: "Particles drawn from an image (a star, a holly sprig, gold foil), keeping its own colours or tinted, on depth planes; they fall or drift, or float in place, fading in and out, and can turn and slowly spin.",
        role: .overlay,
        category: .particles,
        params: [
            ParamSpec("sprite", "Image", .image, default: .choice(""), group: "Image"),
            // Own colours keep foil and texture; tinted multiplies the image
            // by the colours, so a white sprite takes them exactly.
            ParamSpec("coloring", "Colour", .choice([Choice("own", "Own colours"), Choice("tint", "Tinted")]),
                      default: .choice("own"), group: "Colours"),
            {
                var c = ParticleSettings.colors(["#F7E3B1", "#CEA753"])
                c.visibleWhen = (param: "coloring", values: ["tint"])
                return c
            }(),
            ParticleSettings.density(30, range: 2...200),
            // Half the sprite's longest side, for the nearest.
            ParticleSettings.size(0.03, range: 0.005...0.12),
            ParticleSettings.sizeVariety(0.5),
            // 0: every sprite upright; 1: turned any way.
            ParamSpec("turn", "Random turn", .number(range: 0...1, format: "%.2f"), default: .number(0.2),
                      group: "Particles"),
            // Turns a minute; each sprite spins a whole number of turns per
            // loop, its own way round, at 0.6 to 1.4 times this.
            ParamSpec("spin", "Spin", .number(range: 0...10, format: "%.1f/min"), default: .number(0),
                      group: "Particles"),
            ParticleSettings.depth(0.5),
            ParticleSettings.direction(270),
            ParticleSettings.sway(0.015),
            ParticleSettings.twinkle(0, label: "Shimmer"),
            ParticleSettings.lifetime(10, range: 3...30, group: "Motion: continuous"),
            // Frame heights per second for the nearest; 0 floats them in
            // place (they still fade in and out, sway and spin). One cycle is
            // a frame height, so 0.05 fits a 20s loop exactly.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.05),
                      group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 1, noun: "frame height"),
        shader: "layer_sprites",
        defaultOpacity: 1,
        defaultBlend: .normal,
        motionNote: "Sprites travel and wrap round, each fading in and out over its lifetime, so the travel doesn't visibly repeat."
    )
}
