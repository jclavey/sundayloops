import Foundation

public struct ExportSettings: Codable, Equatable, Sendable {
    public enum Resolution: String, Codable, CaseIterable, Sendable {
        case p1080, p900, p720, p540

        public var size: (width: Int, height: Int) {
            switch self {
            case .p1080: (1920, 1080)
            case .p900: (1600, 900)
            case .p720: (1280, 720)
            case .p540: (960, 540)
            }
        }

        public var label: String { "\(size.height)p" }
    }

    public enum Quality: String, Codable, CaseIterable, Sendable {
        case standard, high, maximum

        /// Megabits per second at 1920×1080, 60 fps.
        public var megabitsAt1080p60: Double {
            switch self {
            case .standard: 15
            case .high: 25
            case .maximum: 40
            }
        }

        public var label: String {
            switch self {
            case .standard: "Standard"
            case .high: "High"
            case .maximum: "Maximum"
            }
        }
    }

    public static let frameRates = [24, 25, 30, 50, 60]

    public var resolution: Resolution = .p1080
    public var fps: Int = 60
    public var quality: Quality = .high

    public init() {}

    /// Average bitrate in bits per second. Scaled from the 1080p60 figure by
    /// pixel rate to the power 0.75: halving the pixel rate needs less than
    /// half the bits for the same look.
    public var bitrate: Int {
        let (w, h) = resolution.size
        let ratio = Double(w * h * fps) / Double(1920 * 1080 * 60)
        return Int(quality.megabitsAt1080p60 * 1_000_000 * pow(ratio, 0.75))
    }

    public func estimatedBytes(duration: Double) -> Int {
        Int(Double(bitrate) * duration / 8)
    }

    /// File name such as `Advent Glow 1080p60 18s.mp4`.
    public func fileName(projectName: String, duration: Double) -> String {
        let secs = duration.rounded() == duration ? String(Int(duration)) : String(format: "%.1f", duration)
        return "\(projectName) \(resolution.label)\(fps) \(secs)s.mp4"
    }
}
