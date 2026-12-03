import Foundation

public enum BlendMode: String, Codable, CaseIterable, Sendable {
    case normal, screen, add, softLight, multiply

    /// Matches `BLEND_*` in `Shaders/Common.h`.
    public var shaderIndex: UInt32 {
        switch self {
        case .normal: 0
        case .screen: 1
        case .add: 2
        case .softLight: 3
        case .multiply: 4
        }
    }

    public var displayName: String {
        switch self {
        case .normal: "Normal"
        case .screen: "Screen"
        case .add: "Add"
        case .softLight: "Soft light"
        case .multiply: "Multiply"
        }
    }
}

public enum LoopStyle: String, Codable, CaseIterable, Sendable {
    case continuous, thereAndBack, wander
}

// MARK: - Layer settings

public struct GradientSettings: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case linear, radial }

    public var kind: Kind = .linear
    /// Two to four colours, evenly spaced, mixed in Oklab.
    public var colors: [RGB] = [RGB(hex: "#0E1A2B")!, RGB(hex: "#020305")!]
    /// Direction of a linear gradient, in degrees. 90 runs bottom to top.
    public var angle: Double = 90
    /// Centre of a radial gradient, relative to frame height, from the middle of the frame.
    public var centerX: Double = 0
    public var centerY: Double = 0
    /// Radius of a radial gradient, relative to frame height.
    public var radius: Double = 0.9
    /// Degrees per second, anticlockwise when positive; 0 is still
    /// (continuous loop style). A linear gradient rotates; a radial one circles
    /// its centre. The loop solver fits a whole number of turns into the loop.
    public var rotationSpeed: Double = 0

    public init() {}

    public static let loopStyles: [LoopStyle] = [.continuous]
    /// Slowest and fastest non-zero rotation offered, in degrees per second.
    /// 6°/s is one turn a minute, the longest loop allowed.
    public static let speedRange = 6.0...36.0

    public var motion: LayerMotion {
        rotationSpeed == 0 ? .still : .cyclic(period: 360 / abs(rotationSpeed))
    }
}

/// "Morphing colour": domain-warped noise drifting in the wander loop style.
public struct MorphSettings: Codable, Equatable, Sendable {
    /// Two to four colours the noise is mapped onto, mixed in Oklab.
    public var colors: [RGB] = [RGB(hex: "#08111F")!, RGB(hex: "#355979")!, RGB(hex: "#A3824C")!]
    /// Feature size: noise cells per frame height.
    public var scale: Double = 1.6
    /// Strength of domain warping, 0 to 2.
    public var warp: Double = 0.8
    /// Contrast of the colour mapping, 0.2 to 3.
    public var contrast: Double = 1.0
    /// Drift speed, in noise units per second.
    public var speed: Double = 0.05

    public init() {}

    public static let loopStyles: [LoopStyle] = [.wander]
    public static let scaleRange = 0.3...6.0
    public static let warpRange = 0.0...2.0
    public static let contrastRange = 0.2...3.0
    public static let speedRange = 0.0...0.3
}

public enum LayerContent: Equatable, Sendable {
    case gradient(GradientSettings)
    case morph(MorphSettings)

    public var typeName: String {
        switch self {
        case .gradient: "Gradient"
        case .morph: "Morphing colour"
        }
    }

    public var motion: LayerMotion {
        switch self {
        case .gradient(let g): g.motion
        case .morph(let m): m.speed == 0 ? .still : .wander
        }
    }

    /// Layer types that can be the background, and that can go above it.
    public var canBeBackground: Bool {
        switch self {
        case .gradient: true
        case .morph: false
        }
    }
}

// Stored as {"type": "gradient", "settings": {...}}.
extension LayerContent: Codable {
    private enum Keys: String, CodingKey { case type, settings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "gradient": self = .gradient(try c.decode(GradientSettings.self, forKey: .settings))
        case "morph": self = .morph(try c.decode(MorphSettings.self, forKey: .settings))
        case let t: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown layer type \(t)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .gradient(let g): try c.encode("gradient", forKey: .type); try c.encode(g, forKey: .settings)
        case .morph(let m): try c.encode("morph", forKey: .type); try c.encode(m, forKey: .settings)
        }
    }
}

public struct Layer: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isVisible: Bool
    public var opacity: Double
    public var blendMode: BlendMode
    public var seed: UInt32
    /// Locked layers are left alone by Randomise and can't be edited.
    public var isLocked: Bool
    public var content: LayerContent

    public init(
        id: UUID = UUID(), name: String, isVisible: Bool = true, opacity: Double = 1,
        blendMode: BlendMode = .normal, seed: UInt32 = 1, isLocked: Bool = false, content: LayerContent
    ) {
        self.id = id; self.name = name; self.isVisible = isVisible; self.opacity = opacity
        self.blendMode = blendMode; self.seed = seed; self.isLocked = isLocked; self.content = content
    }
}

// MARK: - Project

public struct Project: Codable, Equatable, Sendable {
    /// Version 2 (milestone 2): loop settings replace the fixed duration,
    /// gradients have a rotation speed, layers have a lock.
    public static let currentVersion = 2

    public var version: Int = Project.currentVersion
    public var name: String
    /// Loop length is chosen by the loop solver from these and the layers' speeds.
    public var loop: LoopSettings
    /// The first layer is the background; the rest are composited on top in order.
    public var layers: [Layer]
    public var export: ExportSettings

    public init(name: String, loop: LoopSettings = LoopSettings(), layers: [Layer], export: ExportSettings = ExportSettings()) {
        self.name = name; self.loop = loop; self.layers = layers; self.export = export
    }

    /// Reads a `.mbg` package or a bare project JSON file, upgrading older versions.
    public static func load(from url: URL) throws -> Project {
        try ProjectFile.load(from: url)
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    /// The milestone 1 test design: a dark gradient with gold and blue morphing colour on top.
    public static func milestoneSample() -> Project {
        var morph = MorphSettings()
        morph.colors = [RGB(hex: "#000000")!, RGB(hex: "#355979")!, RGB(hex: "#CEA753")!]
        return Project(
            name: "Sample",
            layers: [
                Layer(name: "Background", content: .gradient(GradientSettings())),
                Layer(name: "Morphing colour", opacity: 0.55, blendMode: .screen, seed: 7, content: .morph(morph)),
            ]
        )
    }

    /// What File > New starts from, until the preset gallery exists.
    public static func starter() -> Project {
        var p = milestoneSample()
        p.name = "Untitled"
        return p
    }
}
