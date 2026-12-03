extension LayerType {
    /// "Soft fog": low-lying mist that drifts sideways and wraps, slowly
    /// changing shape as it goes. Shader: `layer_fog` in `Shaders/layer-fog.metal`.
    public static let fog = LayerType(
        id: "fog",
        name: "Soft fog",
        summary: "Soft fog: low-lying mist drifting sideways and slowly changing shape.",
        role: .overlay,
        category: .colour,
        params: [
            ParamSpec("colors", "Colour", .colors(min: 1, max: 1), default: .colors([RGB(hex: "#B8C4D0")!]),
                      group: "Colour", palette: .lightest(1)),
            ParamSpec("density", "Density", .number(range: 0...1, format: "%.2f"), default: .number(0.6), group: "Fog"),
            // Fog features per frame height, roughly.
            ParamSpec("scale", "Scale", .number(range: 0.5...4, format: "%.2f"), default: .number(1.5), group: "Fog"),
            // How far up the frame the fog reaches; above 1 it covers the whole frame.
            ParamSpec("height", "Height", .number(range: 0.2...1.5, format: "%.2f"), default: .number(0.6),
                      group: "Fog"),
            // Frame heights per second. One cycle is 4 frame heights, so 0.07
            // is about the slowest that fits a 60s loop, and 0.2 fits 20s.
            ParamSpec("speed", "Speed",
                      .signedSpeed(range: 0.07...0.4, format: "%.2f", directions: ("Right", "Left")),
                      default: .number(0.2), group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 4, noun: "pass"),
        shader: "layer_fog",
        defaultOpacity: 0.7,
        defaultBlend: .screen,
        motionNote: "Fog drifts sideways, changing shape, and wraps round."
    )
}
