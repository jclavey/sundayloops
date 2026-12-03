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

// Stored as {"brightness": 0, ..., "tint": "#A3824C"}. Missing values take
// their defaults, so adding a grade setting needs no format upgrade.
extension Grade: Codable {
    private enum Keys: String, CodingKey { case brightness, contrast, saturation, tint, tintAmount, vignette, textSafe, textSafeAmount }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        tint = try c.decodeIfPresent(RGB.self, forKey: .tint) ?? Grade().tint
        tintAmount = try c.decodeIfPresent(Double.self, forKey: .tintAmount) ?? 0
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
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
        try c.encode(textSafe, forKey: .textSafe)
        try c.encode(textSafeAmount, forKey: .textSafeAmount)
    }
}
