extension LayerType {
    /// "Starfield": points of light on several depth planes that twinkle,
    /// drift slowly with parallax, and fade in and out over long lives. The
    /// brightest can have a cross-shaped glint. Built on the particle core.
    /// Shader: `layer_stars` in `Shaders/layer-stars.metal`.
    public static let stars = LayerType(
        id: "stars",
        name: "Starfield",
        summary: "Starfield: points of light on depth planes that twinkle and drift with parallax; the brightest can have a cross-shaped glint.",
        role: .overlay,
        category: .particles,
        params: [
            ParticleSettings.colors(["#FFFFFF", "#CFE0FF", "#FFE7C2"]),
            ParticleSettings.density(300, range: 20...1000),
            ParticleSettings.size(0.002, range: 0.0008...0.006),
            ParticleSettings.sizeVariety(0.8),
            // A cross of light on the brightest stars (about one in five).
            ParamSpec("glint", "Glint", .number(range: 0...1, format: "%.2f"), default: .number(0.4),
                      group: "Particles"),
            ParticleSettings.depth(0.6),
            ParticleSettings.direction(180),
            ParticleSettings.twinkle(0.5),
            // Frame heights per second for the nearest stars; 0 holds them
            // still (they still twinkle). One cycle is a frame height, so
            // 0.05 fits a 20s loop exactly.
            ParamSpec("speed", "Speed", .number(range: 0...0.2, format: "%.3f"), default: .number(0.05),
                      group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 1, noun: "frame height"),
        shader: "layer_stars",
        defaultOpacity: 1,
        defaultBlend: .screen,
        motionNote: "Stars drift with parallax and wrap round; each fades in and out over about 20 seconds, so the drift doesn't visibly repeat."
    )
}
