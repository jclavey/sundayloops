extension LayerType {
    /// "Light rays": shafts of light fanning out from a point, shimmering in
    /// the wander loop style. Shader: `layer_rays` in `Shaders/layer-rays.metal`.
    public static let rays = LayerType(
        id: "rays",
        name: "Light rays",
        summary: "Light rays: shafts of light fanning out from a point, shimmering.",
        role: .overlay,
        category: .light,
        params: [
            ParamSpec("colors", "Colour", .colors(min: 1, max: 1), default: .colors([RGB(hex: "#F7E3B1")!]),
                      group: "Colour", palette: .lightest(1)),
            // Where the rays come from, as in every layer type: 0 to 1 across
            // from the left, and up from the bottom. Outside 0 to 1 is off the frame.
            ParamSpec("x", "Origin across", .number(range: -0.35...1.35, format: "%.2f"), default: .number(0.78),
                      group: "Rays"),
            ParamSpec("y", "Origin up", .number(range: -0.5...1.5, format: "%.2f"), default: .number(1.2),
                      group: "Rays"),
            // Direction the fan points, in degrees; 270 points straight down.
            ParamSpec("angle", "Angle", .number(range: 0...360, format: "%.0f°"), default: .number(240), group: "Rays"),
            // Width of the fan, in degrees. 360 shines all round.
            ParamSpec("spread", "Spread", .number(range: 10...360, format: "%.0f°"), default: .number(70),
                      group: "Rays"),
            // Rays across the fan, roughly.
            ParamSpec("count", "Rays", .number(range: 3...40, format: "%.0f"), default: .number(12), group: "Rays"),
            // Distance over which the light fades, in frame heights.
            ParamSpec("reach", "Reach", .number(range: 0.2...3, format: "%.2f"), default: .number(1.2), group: "Rays"),
            ParamSpec("intensity", "Intensity", .number(range: 0...1.5, format: "%.2f"), default: .number(0.7),
                      group: "Rays"),
            // Noise units per second.
            ParamSpec("speed", "Speed", .number(range: 0...0.3, format: "%.3f"), default: .number(0.05),
                      group: "Motion: wander"),
        ],
        motion: .wander(speed: "speed"),
        shader: "layer_rays",
        defaultOpacity: 0.8,
        defaultBlend: .screen,
        motionNote: "Rays shimmer and return by another route. Fits any loop length."
    )
}
