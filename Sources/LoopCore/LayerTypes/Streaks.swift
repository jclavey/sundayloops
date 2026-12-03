extension LayerType {
    /// "Light streaks": thin lines of light with fading tails, travelling in
    /// lanes and wrapping. Shader: `layer_streaks` in `Shaders/layer-streaks.metal`.
    public static let streaks = LayerType(
        id: "streaks",
        name: "Light streaks",
        summary: "Light streaks: thin lines of light with fading tails, travelling in lanes.",
        role: .overlay,
        category: .light,
        params: [
            ParamSpec("colors", "Colours", .colors(min: 1, max: 4),
                      default: .colors([RGB(hex: "#F7E3B1")!, RGB(hex: "#6F9AC1")!]),
                      group: "Colours", palette: .lightest(2)),
            // Direction of travel in degrees; 0 runs left to right, 90 upwards.
            ParamSpec("angle", "Angle", .number(range: 0...360, format: "%.0f°"), default: .number(20), group: "Shape"),
            // Average streak length, in frame heights.
            ParamSpec("length", "Length", .number(range: 0.05...1.5, format: "%.2f"), default: .number(0.5),
                      group: "Shape"),
            // Average line thickness, in frame heights.
            ParamSpec("thickness", "Thickness", .number(range: 0.001...0.02, format: "%.3f"), default: .number(0.004),
                      group: "Shape"),
            // Lanes per frame height; about two in three carry a streak.
            ParamSpec("density", "Density", .number(range: 2...40, format: "%.0f"), default: .number(10),
                      group: "Shape"),
            // Frame heights per second. Lanes vary from 0.7 to 1.4× this.
            // One cycle is 3 frame heights, so 0.05 is the slowest that fits a 60s
            // loop, and 0.15 fits 20s.
            ParamSpec("speed", "Speed", .number(range: 0.05...0.6, format: "%.2f"), default: .number(0.15),
                      group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 3, noun: "pass"),
        shader: "layer_streaks",
        defaultOpacity: 0.8,
        defaultBlend: .screen,
        motionNote: "Streaks travel and wrap round. Faster lanes are spaced further apart."
    )
}
