import Foundation

/// A layer's type and settings. Settings are stored by name; any the file
/// doesn't have take the type's default, so adding a setting to a type
/// doesn't need a project format upgrade.
public struct LayerContent: Equatable, Sendable {
    public let type: LayerType
    public private(set) var params: [String: ParamValue]

    /// A layer of `type` with its defaults, then `settings` on top.
    public init(_ type: LayerType, _ settings: [String: ParamValue] = [:]) {
        self.type = type
        params = type.defaults
        for (k, v) in settings { self[k] = v }
    }

    public static func == (a: LayerContent, b: LayerContent) -> Bool {
        a.type.id == b.type.id && a.params == b.params
    }

    public var typeName: String { type.name }
    public var canBeBackground: Bool { type.canBeBackground }

    /// Setting by id. Values of the wrong kind fall back to the default and
    /// unknown ids are ignored, but numbers aren't clamped: inputs (sliders,
    /// Randomise, the AI tools) keep to the declared ranges themselves, using
    /// `ParamSpec.clamp`.
    public subscript(_ id: String) -> ParamValue? {
        get { params[id] }
        set {
            guard let spec = type.param(id) else { return }
            params[id] = newValue.map(spec.conform) ?? spec.defaultValue
        }
    }

    public func number(_ id: String) -> Double {
        if case .number(let d)? = params[id] { return d }
        return 0
    }

    public func choice(_ id: String) -> String {
        if case .choice(let s)? = params[id] { return s }
        return ""
    }

    /// A colours setting's own colours; empty if it follows the palette (see `colors(_:palette:)`).
    public func colors(_ id: String) -> [RGB] {
        if case .colors(let c)? = params[id] { return c }
        return []
    }

    /// A colours setting's colours, taken from `palette` if it follows it.
    public func colors(_ id: String, palette: [RGB]) -> [RGB] {
        guard isLinked(id), let spec = type.param(id), case .colors(let lo, let hi) = spec.kind else { return colors(id) }
        return spec.palettePick.colors(from: palette, min: lo, max: hi)
    }

    /// True if this colours setting follows the project palette.
    public func isLinked(_ id: String) -> Bool { params[id] == .palette }

    /// Makes a colours setting follow the palette, or (off) keep the
    /// palette's colours as its own, so it looks the same until changed.
    public mutating func link(_ id: String, _ on: Bool, palette: [RGB]) {
        if on { self[id] = .palette } else if isLinked(id) { self[id] = .colors(colors(id, palette: palette)) }
    }

    /// The same content with every palette-following setting given the
    /// palette's colours, for rendering.
    public func resolved(palette: [RGB]) -> LayerContent {
        var c = self
        for spec in type.params where isLinked(spec.id) {
            c.params[spec.id] = .colors(colors(spec.id, palette: palette))
        }
        return c
    }

    /// A layer of `type` with its defaults, its colours following the palette.
    public static func linked(_ type: LayerType) -> LayerContent {
        var c = LayerContent(type)
        for spec in type.params { if case .colors = spec.kind { c.params[spec.id] = .palette } }
        return c
    }

    /// An image setting's file name in the assets folder, or nil if none is chosen.
    public func image(_ id: String) -> String? {
        guard case .image? = type.param(id)?.kind, case .choice(let s)? = params[id], !s.isEmpty else { return nil }
        return s
    }

    /// File names of every image this layer uses.
    public var images: [String] {
        type.params.compactMap { $0.kind == .image ? image($0.id) : nil }
    }

    /// The same layer as another type, keeping each setting both types have
    /// with the same id and kind (colours, for example), within the new
    /// type's limits. Used to change the background's type.
    public func converted(to newType: LayerType) -> LayerContent {
        var c = LayerContent(newType)
        for spec in newType.params {
            guard let old = type.param(spec.id), old.kind == spec.kind || Self.sameShape(old.kind, spec.kind),
                  let v = params[spec.id] else { continue }
            c.params[spec.id] = spec.clamp(v)
        }
        return c
    }

    private static func sameShape(_ a: ParamKind, _ b: ParamKind) -> Bool {
        switch (a, b) {
        case (.colors, .colors), (.number, .number), (.signedSpeed, .signedSpeed): true
        default: false
        }
    }

    public func toggle(_ id: String) -> Bool {
        if case .toggle(let b)? = params[id] { return b }
        return false
    }

    public mutating func set(_ id: String, _ value: Double) { self[id] = .number(value) }
    public mutating func set(_ id: String, _ value: String) { self[id] = .choice(value) }
    public mutating func set(_ id: String, _ value: [RGB]) { self[id] = .colors(value) }
    public mutating func set(_ id: String, _ value: Bool) { self[id] = .toggle(value) }

    /// The setting is shown, given the current values of the choices it depends on.
    public func isVisible(_ spec: ParamSpec) -> Bool {
        guard let w = spec.visibleWhen else { return true }
        return w.values.contains(choice(w.param))
    }

    public var motion: LayerMotion {
        switch type.motion {
        case .none:
            return .still
        case .continuous(let speed, let perCycle, _):
            let v = number(speed)
            return v == 0 ? .still : .cyclic(period: perCycle / abs(v))
        case .wander(let speed):
            return number(speed) == 0 ? .still : .wander
        case .lifetimes:
            return .lifetimes
        }
    }

    /// The speed setting scaled by a motion intensity, kept within the
    /// setting's range: still stays still, the direction is kept, and a
    /// layer at its fastest stays there.
    public func scaledMotion(by intensity: Double) -> LayerContent {
        guard intensity != 1, let id = type.motion.speedParamID, let spec = type.param(id),
              case .number(let v)? = self[id] else { return self }
        var c = self
        c[id] = spec.clamp(.number(v * intensity))
        return c
    }

    /// Whole cycles per loop as the shader uses them: signed like the speed.
    public func signedCycles(_ cycles: Int) -> Int {
        guard case .continuous(let speed, _, _) = type.motion else { return 0 }
        let v = number(speed)
        return v == 0 ? 0 : (v > 0 ? cycles : -cycles)
    }
}

// Stored as {"type": "gradient", "settings": {"angle": 90, "colors": [...], ...}}.
extension LayerContent: Codable {
    private enum Keys: String, CodingKey { case type, settings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let id = try c.decode(String.self, forKey: .type)
        guard let type = LayerTypes.find(id) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown layer type \(id)")
        }
        let stored = try c.decodeIfPresent([String: ParamValue].self, forKey: .settings) ?? [:]
        // Unknown settings are dropped; missing ones take their defaults.
        // Numbers aren't clamped: a file keeps its values.
        self.type = type
        params = type.defaults
        for spec in type.params {
            if let v = stored[spec.id] { params[spec.id] = spec.conform(v) }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(type.id, forKey: .type)
        try c.encode(params, forKey: .settings)
    }
}
