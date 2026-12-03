extension LayerType {
    /// "Embers": small glowing sparks that rise, flicker and burn out, then
    /// appear somewhere else. Built on the particle core.
    /// Shader: `layer_embers` in `Shaders/layer-embers.metal`.
    public static let embers = LayerType(
        id: "embers",
        name: "Embers",
        summary: "Embers: small glowing sparks that rise, flicker and burn out.",
        role: .overlay,
        category: .particles,
        params: [
            ParticleSettings.colors(["#FFB347", "#FF6A1A", "#FFD27A"], palette: .lightest(3)),
            ParticleSettings.density(40, range: 2...150),
            ParticleSettings.size(0.004, range: 0.001...0.015),
            ParticleSettings.sizeVariety(0.5),
            // Strength of the glow around each spark.
            ParamSpec("glow", "Glow", .number(range: 0...1, format: "%.2f"), default: .number(0.5), group: "Particles"),
            ParticleSettings.depth(0.5),
            ParticleSettings.direction(90),
            ParticleSettings.sway(0.015, range: 0...0.05),
            ParticleSettings.twinkle(0.5, label: "Flicker"),
            ParticleSettings.lifetime(3, range: 1...8, group: "Motion: lifetimes"),
            // Frame heights per second while a spark lives, for the nearest.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.2f"), default: .number(0.08),
                      group: "Motion: lifetimes"),
        ],
        motion: .lifetimes(speed: "speed"),
        shader: "layer_embers",
        defaultOpacity: 1,
        defaultBlend: .screen,
        motionNote: "Sparks rise and burn out, then start again elsewhere. Each lives a whole number of times per loop, so any length fits."
    )
}
