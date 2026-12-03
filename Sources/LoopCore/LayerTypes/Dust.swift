extension LayerType {
    /// "Dust": tiny motes drifting slowly and shimmering as they catch the
    /// light, then fading and appearing elsewhere. Built on the particle core.
    /// Shader: `layer_dust` in `Shaders/layer-dust.metal`.
    public static let dust = LayerType(
        id: "dust",
        name: "Dust",
        summary: "Dust: tiny motes drifting slowly and shimmering as they catch the light.",
        role: .overlay,
        category: .particles,
        params: [
            ParticleSettings.colors(["#F3E6C8", "#FFFFFF"]),
            ParticleSettings.density(250, range: 20...800),
            ParticleSettings.size(0.0025, range: 0.001...0.008),
            ParticleSettings.sizeVariety(0.7),
            // How out of focus the nearest motes are: bigger, softer and fainter.
            ParamSpec("blur", "Near blur", .number(range: 0...1, format: "%.2f"), default: .number(0.5),
                      group: "Particles"),
            ParticleSettings.depth(0.8),
            ParticleSettings.direction(60),
            ParticleSettings.sway(0.01, range: 0...0.04),
            ParticleSettings.twinkle(0.6, label: "Shimmer"),
            ParticleSettings.lifetime(6, range: 2...15, group: "Motion: lifetimes"),
            // Frame heights per second while a mote lives, for the nearest.
            ParamSpec("speed", "Speed", .number(range: 0...0.1, format: "%.3f"), default: .number(0.02),
                      group: "Motion: lifetimes"),
        ],
        motion: .lifetimes(speed: "speed"),
        shader: "layer_dust",
        defaultOpacity: 0.8,
        defaultBlend: .screen,
        motionNote: "Motes drift and shimmer, then fade and appear elsewhere. Each lives a whole number of times per loop, so any length fits."
    )
}
