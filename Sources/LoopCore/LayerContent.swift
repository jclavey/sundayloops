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

    public func colors(_ id: String) -> [RGB] {
        if case .colors(let c)? = params[id] { return c }
        return []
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
        }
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
