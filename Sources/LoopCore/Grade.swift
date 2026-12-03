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

    public init() {}

    public var isNeutral: Bool {
        brightness == 0 && contrast == 0 && saturation == 0 && tintAmount == 0 && vignette == 0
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

// Stored as {"brightness": 0, ..., "tint": "#A3824C"}. Missing values take
// their defaults, so adding a grade setting needs no format upgrade.
extension Grade: Codable {
    private enum Keys: String, CodingKey { case brightness, contrast, saturation, tint, tintAmount, vignette }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        tint = try c.decodeIfPresent(RGB.self, forKey: .tint) ?? Grade().tint
        tintAmount = try c.decodeIfPresent(Double.self, forKey: .tintAmount) ?? 0
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(brightness, forKey: .brightness)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(tint, forKey: .tint)
        try c.encode(tintAmount, forKey: .tintAmount)
        try c.encode(vignette, forKey: .vignette)
    }
}
