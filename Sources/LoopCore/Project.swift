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
    /// Whole turns per loop (continuous loop style). 0 means still.
    /// A linear gradient rotates; a radial one circles its centre.
    public var turns: Int = 0

    public init() {}

    public static let loopStyles: [LoopStyle] = [.continuous]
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

public enum LayerContent: Codable, Equatable, Sendable {
    case gradient(GradientSettings)
    case morph(MorphSettings)

    public var typeName: String {
        switch self {
        case .gradient: "Gradient"
        case .morph: "Morphing colour"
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
    public var content: LayerContent

    public init(
        id: UUID = UUID(), name: String, isVisible: Bool = true, opacity: Double = 1,
        blendMode: BlendMode = .normal, seed: UInt32 = 1, content: LayerContent
    ) {
        self.id = id; self.name = name; self.isVisible = isVisible; self.opacity = opacity
        self.blendMode = blendMode; self.seed = seed; self.content = content
    }
}

// MARK: - Project

public struct Project: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int = Project.currentVersion
    public var name: String
    /// Loop length in seconds. The exported duration is this rounded to whole frames.
    /// (The loop solver replaces this in milestone 2.)
    public var duration: Double
    /// The first layer is the background; the rest are composited on top in order.
    public var layers: [Layer]
    public var export: ExportSettings

    public init(name: String, duration: Double = 20, layers: [Layer], export: ExportSettings = ExportSettings()) {
        self.name = name; self.duration = duration; self.layers = layers; self.export = export
    }

    public static func load(from url: URL) throws -> Project {
        try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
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
            duration: 20,
            layers: [
                Layer(name: "Background", content: .gradient(GradientSettings())),
                Layer(name: "Morphing colour", opacity: 0.55, blendMode: .screen, seed: 7, content: .morph(morph)),
            ]
        )
    }
}
