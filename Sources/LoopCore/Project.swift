import Foundation

public enum BlendMode: String, Codable, CaseIterable, Sendable {
    case normal, screen, add, softLight, multiply, lighten

    /// Matches `BLEND_*` in `Shaders/Common.h`.
    public var shaderIndex: UInt32 {
        switch self {
        case .normal: 0
        case .screen: 1
        case .add: 2
        case .softLight: 3
        case .multiply: 4
        case .lighten: 5
        }
    }

    public var displayName: String {
        switch self {
        case .normal: "Normal"
        case .screen: "Screen"
        case .add: "Add"
        case .softLight: "Soft light"
        case .multiply: "Multiply"
        case .lighten: "Lighten"
        }
    }
}

public enum LoopStyle: String, Codable, CaseIterable, Sendable {
    case continuous, thereAndBack, wander, lifetimes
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

    /// A new layer of `type` with the type's default opacity and blend mode.
    /// `followingPalette`: its colours settings follow the project palette, as
    /// for layers added in the app.
    public init(_ type: LayerType, name: String? = nil, seed: UInt32 = 1, followingPalette: Bool = false) {
        self.init(name: name ?? type.name, opacity: type.defaultOpacity, blendMode: type.defaultBlend,
                  seed: seed, content: followingPalette ? .linked(type) : LayerContent(type))
    }
}

// MARK: - Project

public struct Project: Codable, Equatable, Sendable {
    /// Version 2 (milestone 2): loop settings replace the fixed duration,
    /// gradients have a rotation speed, layers have a lock.
    /// Version 3 (milestone 4): project palette and final grade; a colours
    /// setting can be "palette".
    public static let currentVersion = 4

    public var version: Int = Project.currentVersion
    public var name: String
    /// Loop length is chosen by the loop solver from these and the layers' speeds.
    public var loop: LoopSettings
    /// The first layer is the background; the rest are composited on top in order.
    public var layers: [Layer]
    /// 3 to 5 colours, dark to light, that layers can follow.
    public var palette: [RGB]
    /// Applied to the whole stack after compositing.
    public var grade: Grade
    public var export: ExportSettings

    public init(name: String, loop: LoopSettings = LoopSettings(), layers: [Layer],
                palette: [RGB] = Palettes.standard.colors, grade: Grade = Grade(), export: ExportSettings = ExportSettings()) {
        self.name = name; self.loop = loop; self.layers = layers; self.palette = palette; self.grade = grade
        self.export = export
    }

    /// A layer's content as it renders: palette-following colours filled in,
    /// and its speed scaled by the motion intensity.
    public func renderContent(_ layer: Layer) -> LayerContent {
        layer.content.resolved(palette: palette).scaledMotion(by: loop.motionIntensity)
    }

    /// File names of every image the layers use, in the assets folder.
    public var images: [String] { layers.flatMap(\.content.images) }

    /// Reads a `.sundayloop` project file or a bare project JSON file, upgrading older versions.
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
        let morph = LayerContent(.morph, ["colors": .colors([RGB(hex: "#000000")!, RGB(hex: "#355979")!, RGB(hex: "#CEA753")!])])
        return Project(
            name: "Sample",
            layers: [
                Layer(name: "Background", content: LayerContent(.gradient)),
                Layer(name: "Morphing colour", opacity: 0.55, blendMode: .screen, seed: 7, content: morph),
            ]
        )
    }

    /// What File > New starts from, until the preset gallery exists. Given a
    /// palette (the one chosen for new projects), it takes it, and its layers
    /// follow it.
    public static func starter(palette: [RGB]? = nil) -> Project {
        var p = milestoneSample()
        p.name = "Untitled"
        if let palette {
            p.palette = palette
            for i in p.layers.indices {
                for spec in p.layers[i].content.type.params {
                    if case .colors = spec.kind { p.layers[i].content.link(spec.id, true, palette: palette) }
                }
            }
        }
        return p
    }
}
