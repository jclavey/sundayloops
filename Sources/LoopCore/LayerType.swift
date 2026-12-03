import Foundation

// A layer type declares everything about itself in one place: its settings
// (with ranges and defaults), loop styles, motion and shader. The settings
// panel, the renderer's parameter packing and project files are all
// generated from the declaration, so adding a type touches no other type
// and no shared code beyond one line in `LayerTypes.all`.

/// A setting's value, as stored in project files.
public enum ParamValue: Equatable, Hashable, Sendable {
    case number(Double)
    case choice(String)
    case colors([RGB])
    case toggle(Bool)
    /// A colours setting that follows the project palette (stored as "palette").
    case palette
}

extension ParamValue: Codable {
    // Plain JSON values: 0.8, "radial", ["#000000", "#CEA753"], true.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .toggle(b) }
        else if let s = try? c.decode(String.self), s == "palette" { self = .palette }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .choice(s) }
        else if let cs = try? c.decode([RGB].self) { self = .colors(cs) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported setting value") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let d): try c.encode(d)
        case .choice(let s): try c.encode(s)
        case .colors(let cs): try c.encode(cs)
        case .toggle(let b): try c.encode(b)
        case .palette: try c.encode("palette")
        }
    }
}

public struct Choice: Equatable, Sendable {
    public var id: String
    public var label: String
    public init(_ id: String, _ label: String) { self.id = id; self.label = label }
}

public enum ParamKind: Equatable, Sendable {
    /// A number in `range`, shown with a printf `format` such as "%.2f".
    case number(range: ClosedRange<Double>, format: String)
    /// A speed that can be zero (still) or run either way: a direction
    /// picker plus a magnitude slider over `range`. Positive is the first direction.
    case signedSpeed(range: ClosedRange<Double>, format: String, directions: (String, String))
    case choice([Choice])
    /// A palette of `min` to `max` colours, mixed in Oklab. The shader gets
    /// `float4 <id>[max]` (Oklab) and `uint <id>Count`.
    case colors(min: Int, max: Int)
    case toggle
    /// An image in the project's `assets/` folder, stored as its file name
    /// (a string; empty for none). The kernel takes it as a texture argument
    /// named after the setting, at index 2 or above.
    case image

    public static func == (a: ParamKind, b: ParamKind) -> Bool {
        switch (a, b) {
        case let (.number(r1, f1), .number(r2, f2)): r1 == r2 && f1 == f2
        case let (.signedSpeed(r1, f1, d1), .signedSpeed(r2, f2, d2)): r1 == r2 && f1 == f2 && d1 == d2
        case let (.choice(c1), .choice(c2)): c1 == c2
        case let (.colors(a1, b1), .colors(a2, b2)): a1 == a2 && b1 == b2
        case (.toggle, .toggle), (.image, .image): true
        default: false
        }
    }
}

public struct ParamSpec: Sendable {
    /// Key in project files, and the name of the shader struct member it fills.
    public var id: String
    public var label: String
    public var kind: ParamKind
    public var defaultValue: ParamValue
    /// Section heading in the settings panel.
    public var group: String
    /// Shown only when another setting (a choice) has one of these values.
    public var visibleWhen: (param: String, values: [String])?
    /// For a colours setting: which project palette colours it takes when it
    /// follows the palette.
    public var palettePick: PalettePick

    public init(_ id: String, _ label: String, _ kind: ParamKind, default value: ParamValue,
                group: String, visibleWhen: (String, [String])? = nil, palette: PalettePick = .all) {
        self.id = id; self.label = label; self.kind = kind; self.defaultValue = value
        self.group = group; self.visibleWhen = visibleWhen.map { (param: $0.0, values: $0.1) }
        self.palettePick = palette
    }

    /// Checks a stored value has the right shape (kind, a known choice, a
    /// usable number of colours) without clamping numbers, so files keep
    /// their values even outside the ranges offered in the app.
    public func conform(_ v: ParamValue) -> ParamValue {
        switch (kind, v) {
        case (.number, .number), (.signedSpeed, .number), (.toggle, .toggle), (.image, .choice), (.colors, .palette): return v
        case (.choice, .choice), (.colors, .colors): return clamp(v)
        default: return defaultValue
        }
    }

    /// Clamps a value into this setting's range and shape.
    public func clamp(_ v: ParamValue) -> ParamValue {
        switch (kind, v) {
        case let (.number(range, _), .number(d)):
            return .number(min(max(d, range.lowerBound), range.upperBound))
        case let (.signedSpeed(range, _, _), .number(d)):
            if d == 0 { return .number(0) }
            return .number((d < 0 ? -1 : 1) * min(max(abs(d), range.lowerBound), range.upperBound))
        case let (.choice(cs), .choice(s)):
            return cs.contains { $0.id == s } ? v : defaultValue
        case let (.colors(lo, hi), .colors(cs)):
            var c = Array(cs.prefix(hi))
            while c.count < lo { c.append(c.last ?? RGB(0, 0, 0)) }
            return .colors(c)
        case (.toggle, .toggle), (.image, .choice), (.colors, .palette):
            return v
        default:
            return defaultValue
        }
    }
}

/// How a layer moves, and which setting sets its speed.
public enum MotionSpec: Sendable {
    case none
    /// Keeps travelling and wraps. `perCycle` is the distance of one cycle
    /// in the speed setting's units (360 for degrees per second). The shader
    /// gets `float loopCycles`: whole cycles per loop, signed like the speed.
    case continuous(speed: String, perCycle: Double, noun: String)
    /// Organic drift on a closed noise path; fits any length. The shader gets
    /// `float wanderRadius`, the circle's radius in noise units.
    case wander(speed: String)
    /// Particles that drift while they live, then fade and come back
    /// somewhere else. Each lives a whole number of lifetimes per loop, so it
    /// fits any length. The speed reaches the shader as a member named after
    /// the setting (frame heights per second), and the layer moves even at
    /// speed 0, since lifetimes keep running.
    case lifetimes(speed: String)

    public var loopStyle: LoopStyle? {
        switch self {
        case .none: nil
        case .continuous: .continuous
        case .wander: .wander
        case .lifetimes: .lifetimes
        }
    }

    /// The setting that sets the speed, if the layer moves.
    public var speedParamID: String? {
        switch self {
        case .none: nil
        case .continuous(let s, _, _), .wander(let s), .lifetimes(let s): s
        }
    }
}

public struct LayerType: Sendable, Identifiable {
    public enum Role: Sendable { case background, overlay, either }

    /// What it looks like, for grouping the Add Layer menu. Menu order is
    /// the order of the cases.
    public enum Category: String, CaseIterable, Sendable {
        case colour, light, particles, images

        public var title: String {
            switch self {
            case .colour: "Colour & texture"
            case .light: "Light"
            case .particles: "Particles"
            case .images: "Images"
            }
        }
    }

    /// Stored in project files as the layer's `type`. Never change it.
    public var id: String
    public var name: String
    /// One or two sentences on what it looks like, for the AI assistant's tools.
    public var summary: String
    public var role: Role
    public var category: Category
    public var params: [ParamSpec]
    public var motion: MotionSpec
    /// Name of the Metal kernel. Its `[[buffer(1)]]` struct has a member for
    /// each setting it uses, named after the setting.
    public var shader: String
    /// Opacity and blend mode for a newly added layer of this type.
    public var defaultOpacity: Double
    public var defaultBlend: BlendMode
    /// One line under the motion settings, e.g. how the loop closes.
    public var motionNote: String

    public init(id: String, name: String, summary: String = "", role: Role, category: Category, params: [ParamSpec], motion: MotionSpec, shader: String,
                defaultOpacity: Double = 1, defaultBlend: BlendMode = .normal, motionNote: String = "") {
        self.id = id; self.name = name; self.summary = summary; self.role = role; self.category = category; self.params = params; self.motion = motion
        self.shader = shader; self.defaultOpacity = defaultOpacity; self.defaultBlend = defaultBlend
        self.motionNote = motionNote
    }

    public var canBeBackground: Bool { role != .overlay }
    public var canBeOverlay: Bool { role != .background }

    public func param(_ id: String) -> ParamSpec? { params.first { $0.id == id } }

    public var defaults: [String: ParamValue] {
        Dictionary(uniqueKeysWithValues: params.map { ($0.id, $0.defaultValue) })
    }

    /// Setting groups in declaration order.
    public var groups: [String] {
        var seen: [String] = []
        for p in params where !seen.contains(p.group) { seen.append(p.group) }
        return seen
    }
}

/// Every layer type. Adding a type: declare it in its own file under
/// `LayerTypes/`, add its kernel under `LoopRender/Shaders/`, add it here,
/// and give it loop and continuity tests.
public enum LayerTypes {
    public static let all: [LayerType] = [
        .solid, .gradient, .mesh, .image,
        .morph, .blobs, .streaks, .aurora, .rays, .fog,
        .snow, .embers, .dust, .bokeh, .stars, .sprites, .flare,
        .picture,
    ]

    public static func find(_ id: String) -> LayerType? { all.first { $0.id == id } }
}
