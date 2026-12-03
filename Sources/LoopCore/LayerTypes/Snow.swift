extension LayerType {
    /// "Snow": soft flakes falling on several depth planes, swaying as they
    /// go, travelling and wrapping. Built on the particle core.
    /// Shader: `layer_snow` in `Shaders/layer-snow.metal`.
    public static let snow = LayerType(
        id: "snow",
        name: "Snow",
        summary: "Snow: soft flakes falling on several depth planes, swaying as they go.",
        role: .overlay,
        category: .particles,
        params: [
            ParticleSettings.colors(["#FFFFFF", "#DCE6F2"]),
            ParticleSettings.density(120),
            ParticleSettings.size(0.006),
            ParticleSettings.sizeVariety(0.6),
            // 0: hard-edged flakes; 1: fade all the way from the middle.
            ParamSpec("softness", "Softness", .number(range: 0...1, format: "%.2f"), default: .number(0.6),
                      group: "Particles"),
            ParticleSettings.depth(0.7),
            ParticleSettings.direction(270),
            ParticleSettings.sway(0.02),
            // Frame heights per second for the nearest flakes. One cycle is a
            // frame height, so 0.05 fits a 20s loop exactly, and 0.1 fits it twice.
            ParamSpec("speed", "Speed", .number(range: 0.02...0.5, format: "%.2f"), default: .number(0.1),
                      group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 1, noun: "frame height"),
        shader: "layer_snow",
        defaultOpacity: 0.9,
        defaultBlend: .normal,
        motionNote: "Flakes fall and wrap round; each fades in and out over about 10 seconds, so the fall doesn't visibly repeat."
    )
}
