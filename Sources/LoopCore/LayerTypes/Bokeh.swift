extension LayerType {
    /// "Bokeh": large out-of-focus discs of light that drift slowly and
    /// fade in and out. Built on the particle core.
    /// Shader: `layer_bokeh` in `Shaders/layer-bokeh.metal`.
    public static let bokeh = LayerType(
        id: "bokeh",
        name: "Bokeh",
        summary: "Bokeh: large out-of-focus discs of light that drift slowly and fade in and out.",
        role: .overlay,
        category: .light,
        params: [
            ParticleSettings.colors(["#CEA753", "#6F9AC1", "#F7E3B1"], palette: .lightest(3)),
            ParticleSettings.density(12, range: 1...40),
            ParticleSettings.size(0.06, range: 0.015...0.15),
            ParticleSettings.sizeVariety(0.6),
            // The lens aperture: round, or six-sided like a camera's blades.
            ParamSpec("shape", "Shape", .choice([Choice("circle", "Circle"), Choice("hexagon", "Hexagon")]),
                      default: .choice("circle"), group: "Particles"),
            // A brighter ring at the edge of each disc, as real bokeh often has.
            ParamSpec("edge", "Edge", .number(range: 0...1, format: "%.2f"), default: .number(0.4),
                      group: "Particles"),
            // Width of the soft edge, as a fraction of the radius.
            ParamSpec("softness", "Softness", .number(range: 0.05...1, format: "%.2f"), default: .number(0.3),
                      group: "Particles"),
            ParticleSettings.depth(0.6),
            ParticleSettings.direction(75),
            ParticleSettings.sway(0.01, range: 0...0.04),
            ParticleSettings.twinkle(0.15, label: "Shimmer"),
            ParticleSettings.lifetime(8, range: 3...20, group: "Motion: lifetimes"),
            // Frame heights per second while a disc lives, for the nearest.
            ParamSpec("speed", "Speed", .number(range: 0...0.08, format: "%.3f"), default: .number(0.015),
                      group: "Motion: lifetimes"),
        ],
        motion: .lifetimes(speed: "speed"),
        shader: "layer_bokeh",
        defaultOpacity: 0.7,
        defaultBlend: .screen,
        motionNote: "Discs drift and fade in and out. Each lives a whole number of times per loop, so any length fits."
    )
}
