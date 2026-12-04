extension LayerType {
    /// "Picture": an image over the background, keeping its transparency.
    /// Placed (position, size, rotation), or filling the frame for
    /// full-frame artwork such as a border. Optional gentle bob, drift, pulse,
    /// rock or breathe, whole cycles per loop.
    /// Shader: `layer_picture` in `Shaders/layer-picture.metal`.
    public static let picture = LayerType(
        id: "picture",
        name: "Picture",
        summary: "An image over the background, keeping its transparency: a logo, hand lettering, a sprig of holly, or full-frame artwork such as a border. Placed by position, size and rotation, or filling the frame; can gently bob, drift, pulse, rock, or breathe (fade softly down and back up, without moving: suits a glowing star or a logo).",
        role: .overlay,
        category: .images,
        params: [
            ParamSpec("image", "Image", .image, default: .choice(""), group: "Image"),
            // Placed: positioned by its centre. Fill frame: covers the frame,
            // keeping its proportions (for 16:9 artwork, exactly the frame).
            ParamSpec("fit", "Fit", .choice([Choice("placed", "Placed"), Choice("fill", "Fill frame")]),
                      default: .choice("placed"), group: "Image"),
            // Centre, as in every layer type: 0 to 1 across the frame from the left.
            ParamSpec("x", "Across", .number(range: 0...1, format: "%.2f"), default: .number(0.5),
                      group: "Image", visibleWhen: ("fit", ["placed"])),
            // Centre, 0 to 1 up the frame from the bottom.
            ParamSpec("y", "Up", .number(range: 0...1, format: "%.2f"), default: .number(0.5),
                      group: "Image", visibleWhen: ("fit", ["placed"])),
            // The image's height in frame heights.
            ParamSpec("size", "Size", .number(range: 0.02...1.5, format: "%.2f"), default: .number(0.4),
                      group: "Image", visibleWhen: ("fit", ["placed"])),
            ParamSpec("rotation", "Rotation", .number(range: -180...180, format: "%.0f°"), default: .number(0),
                      group: "Image", visibleWhen: ("fit", ["placed"])),
            // Original colours, or one colour through the image's transparency
            // (white lettering in gold, say).
            ParamSpec("treatment", "Colour", .choice([Choice("none", "Original"), Choice("color", "One colour")]),
                      default: .choice("none"), group: "Colour"),
            ParamSpec("color", "Colour", .colors(min: 1, max: 1), default: .colors([RGB(hex: "#CEA753")!]),
                      group: "Colour", visibleWhen: ("treatment", ["color"]), palette: .lightest(1)),
            ParamSpec("movement", "Movement",
                      .choice([Choice("bob", "Bob"), Choice("drift", "Drift"), Choice("pulse", "Pulse"), Choice("rock", "Rock"),
                               Choice("breathe", "Breathe")]),
                      default: .choice("bob"), group: "Motion: continuous"),
            // Bob and drift: up to 0.05 frame heights. Pulse: up to 8% larger.
            // Rock: up to 6° either way. Breathe: fades down by up to 70%.
            ParamSpec("amount", "Amount", .number(range: 0...1, format: "%.2f"), default: .number(0.4),
                      group: "Motion: continuous"),
            // Cycles per minute: 1 is the slowest that fits a 60s loop, 20 is one every 3s.
            ParamSpec("speed", "Speed",
                      .signedSpeed(range: 1...20, format: "%.1f/min", directions: ("Forward", "Reverse")),
                      default: .number(0), group: "Motion: continuous"),
        ],
        motion: .continuous(speed: "speed", perCycle: 60, noun: "cycle"),
        shader: "layer_picture",
        motionNote: "Bob goes up and down, drift circles, pulse grows and shrinks, rock tilts either way, breathe fades down and back up in place. At the slowest speeds a pulse or rock is very gentle; 3/min or more makes it easier to see."
    )
}
