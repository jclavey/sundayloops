import Foundation

/// The final grade, applied to the whole stack after compositing: brightness,
/// contrast, saturation, tint and vignette. All zero is no change (and costs
/// nothing: the renderer skips the pass). Per pixel, so it can't affect the loop.
public struct Grade: Equatable, Sendable {
    /// Exposure in stops: -1 halves the light, +1 doubles it.
    public var brightness = 0.0
    /// Contrast around mid-grey, in log space; dark areas stay dark.
    public var contrast = 0.0
    /// -1 is greyscale, +1 doubles the colour.
    public var saturation = 0.0
    /// Colour washed over the whole picture (its hue and colourfulness, not its lightness).
    public var tint = RGB(hex: "#A3824C")!
    public var tintAmount = 0.0
    /// Darkens the edges and corners.
    public var vignette = 0.0
    /// What the vignette fades towards: black by default, or another colour
    /// (a dark brand colour, say), or the palette's darkest.
    public var vignetteColor = VignetteColor.black
    /// Text-safe dimming: darkens where the lyrics go, with soft edges.
    public var textSafe = TextSafeArea.off
    /// How much the text-safe area is darkened: 1 takes off 70% of the light.
    public var textSafeAmount = 0.5

    public init() {}

    public var isNeutral: Bool {
        brightness == 0 && contrast == 0 && saturation == 0 && tintAmount == 0 && vignette == 0 && !dimsText
    }

    public var dimsText: Bool { textSafe != .off && textSafeAmount > 0 }

    public static let textSafeAmountRange: ClosedRange<Double> = 0...1

    /// The vignette's colour as it renders, given the project palette.
    public func vignetteRGB(palette: [RGB]) -> RGB {
        switch vignetteColor {
        case .color(let c): c
        case .palette: PalettePick.darkest(1).colors(from: palette, min: 1, max: 1).first ?? RGB(0, 0, 0)
        }
    }

    /// The number settings, for the panel, the AI tools and the limits.
    public struct Setting: @unchecked Sendable {
        public let id: String
        public let label: String
        public let range: ClosedRange<Double>
        public let format: String
        public let keyPath: WritableKeyPath<Grade, Double>
    }

    public static let settings: [Setting] = [
        Setting(id: "brightness", label: "Brightness", range: -1...1, format: "%+.2f stops", keyPath: \.brightness),
        Setting(id: "contrast", label: "Contrast", range: -0.5...0.5, format: "%+.2f", keyPath: \.contrast),
        Setting(id: "saturation", label: "Saturation", range: -1...1, format: "%+.2f", keyPath: \.saturation),
        Setting(id: "tintAmount", label: "Tint amount", range: 0...1, format: "%.2f", keyPath: \.tintAmount),
        Setting(id: "vignette", label: "Vignette", range: 0...1, format: "%.2f", keyPath: \.vignette),
    ]
}

/// What the vignette fades towards. Stored as a hex colour or "palette".
public enum VignetteColor: Equatable, Sendable {
    case color(RGB)
    /// The project palette's darkest colour.
    case palette

    public static let black = VignetteColor.color(RGB(0, 0, 0))
}

extension VignetteColor: Codable {
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        if s == "palette" { self = .palette; return }
        guard let c = RGB(hex: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a colour: \(s)"))
        }
        self = .color(c)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .color(let rgb): try c.encode(rgb.hex)
        case .palette: try c.encode("palette")
        }
    }
}

/// Where lyrics go, for text-safe dimming and the sample lyrics in the preview.
public enum TextSafeArea: String, Codable, CaseIterable, Sendable {
    case off, centre, lowerThird

    public var label: String {
        switch self {
        case .off: "Off"
        case .centre: "Centre"
        case .lowerThird: "Lower third"
        }
    }

    /// Matches `TEXT_SAFE_*` in the grade kernel (`Shaders/Output.metal`).
    public var shaderIndex: UInt32 {
        switch self {
        case .off: 0
        case .centre: 1
        case .lowerThird: 2
        }
    }
}

/// Sample lyrics, drawn where the text-safe area is to judge readability by
/// eye: over the app's preview, and on the assistant's stills when asked.
/// Never exported. The app and the stills share this layout.
public enum LyricsLayout {
    public static let text = "Amazing grace! How sweet the sound\nthat saved a wretch like me!"
    /// Text size as a fraction of the frame height: 65 points at 1080p.
    public static let size = 0.06
    /// Space between lines, as a fraction of the frame height.
    public static let lineSpacing = 0.012
    /// The widest the text goes before wrapping, as a fraction of the frame width.
    public static let maxWidth = 0.9
    /// Points at 1080p, the size presentation software works in, as a fraction of the frame height.
    public static func size(points: Double) -> Double { points / 1080 }
    /// Where the middle of the text is, as a fraction of the frame height from the top.
    /// With text-safe dimming off, the lyrics go in the middle.
    public static func centreY(_ area: TextSafeArea) -> Double { area == .lowerThird ? 0.77 : 0.5 }
}

// Stored as {"brightness": 0, ..., "tint": "#A3824C"}. Missing values take
// their defaults, so adding a grade setting needs no format upgrade.
extension Grade: Codable {
    private enum Keys: String, CodingKey {
        case brightness, contrast, saturation, tint, tintAmount, vignette, vignetteColor, textSafe, textSafeAmount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        tint = try c.decodeIfPresent(RGB.self, forKey: .tint) ?? Grade().tint
        tintAmount = try c.decodeIfPresent(Double.self, forKey: .tintAmount) ?? 0
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
        // A colour this version can't read is black rather than an error.
        vignetteColor = (try? c.decodeIfPresent(VignetteColor.self, forKey: .vignetteColor)) ?? .black
        // An area this version doesn't know is off rather than an error.
        textSafe = (try? c.decodeIfPresent(TextSafeArea.self, forKey: .textSafe)) ?? .off
        textSafeAmount = try c.decodeIfPresent(Double.self, forKey: .textSafeAmount) ?? 0.5
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(brightness, forKey: .brightness)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(tint, forKey: .tint)
        try c.encode(tintAmount, forKey: .tintAmount)
        try c.encode(vignette, forKey: .vignette)
        // Black isn't written, so files that don't use it save as before.
        if vignetteColor != .black { try c.encode(vignetteColor, forKey: .vignetteColor) }
        try c.encode(textSafe, forKey: .textSafe)
        try c.encode(textSafeAmount, forKey: .textSafeAmount)
    }
}
