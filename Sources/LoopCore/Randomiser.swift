import Foundation

// Randomise: new variations of the open design, from its layers' declared
// settings, so new layer types and settings need no changes here. The same
// project, seed, strength and scope always give the same result. Locked
// layers are left alone, and layers are never added or removed.
//
// This is the pure part. `SafeRandomiser` (LoopRender) filters the results
// through the limits and the brightness and flash checks, which need rendering.

public enum RandomStrength: String, CaseIterable, Codable, Sendable {
    case subtle, balanced, bold

    public var label: String { rawValue.capitalized }

    /// How far a number setting may move from its current value, as a
    /// fraction of its range, and speeds as a factor either way.
    var reach: Double {
        switch self {
        case .subtle: 0.12
        case .balanced: 0.3
        case .bold: 0.6
        }
    }

    /// Hue turn for colours (degrees, either way).
    var hueTurn: Double {
        switch self {
        case .subtle: 0
        case .balanced: 25
        case .bold: 0  // bold takes a new palette instead
        }
    }
}

public enum RandomScope: Equatable, Sendable {
    case project
    case layer(UUID)
}

public enum Randomiser {
    /// Bold numbers stay inside the middle of each setting's range, where the
    /// declared ranges' ends (very dense, very large, very bright) are avoided.
    static let boldMargin = 0.1

    /// A variation of `project`. Every unlocked layer in scope gets a new
    /// seed and settings moved from their current values by up to the
    /// strength's reach; bold may also change choices and toggles. For the
    /// whole project, balanced turns the palette's hues a little and bold
    /// takes a new random palette. Images, blend modes, the grade, the loop
    /// and export settings are kept.
    public static func variation(of project: Project, seed: UInt32, strength: RandomStrength,
                                 scope: RandomScope = .project) -> Project {
        var p = project
        var rng = Rng(seed: seed)
        for i in p.layers.indices {
            let layer = p.layers[i]
            guard !layer.isLocked else { continue }
            if case .layer(let id) = scope, id != layer.id { continue }
            // Each layer draws from its own stream, so randomising one layer
            // gives it the same result as it gets in the whole project.
            var lr = Rng(seed: LoopHash.hash(seed, LoopHash.hash(layerKey(layer.id), 0x5EED)))
            p.layers[i] = vary(layer, isBackground: i == 0, strength: strength, rng: &lr)
        }
        if scope == .project {
            switch strength {
            case .subtle: break
            case .balanced: p.palette = turnHues(p.palette, by: rng.signed() * strength.hueTurn)
            case .bold: p.palette = Palettes.random(seed: rng.next()).map { RGB(hex: $0.hex) ?? $0 }
            }
        }
        return p
    }

    static func vary(_ layer: Layer, isBackground: Bool, strength: RandomStrength, rng: inout Rng) -> Layer {
        var l = layer
        l.seed = max(1, rng.next())
        let type = l.content.type
        let speedID = type.motion.speedParamID
        for spec in type.params {
            guard let v = l.content[spec.id] else { continue }
            switch (spec.kind, v) {
            case (.number(let range, _), .number(let d)) where spec.id == speedID:
                l.content[spec.id] = .number(varySpeed(d, range: range, strength: strength, rng: &rng))
            case (.signedSpeed(let range, _, _), .number(let d)):
                // Still stays still and the direction is kept: those are choices, not looks.
                guard d != 0 else { continue }
                let m = varySpeed(abs(d), range: range, strength: strength, rng: &rng)
                l.content[spec.id] = .number(d < 0 ? -m : m)
            case (.number(let range, _), .number(let d)):
                l.content[spec.id] = .number(varyNumber(d, range: range, strength: strength, whole: isWhole(spec), rng: &rng))
            case (.choice(let cs), .choice):
                // A choice that shows or hides an image is a source, not a
                // look: changing it would show an empty image or drop one.
                // Checked before drawing, so other settings draw as before.
                guard !type.params.contains(where: { $0.kind == .image && $0.visibleWhen?.param == spec.id }) else { continue }
                guard strength == .bold, cs.count > 1, rng.unit() < 0.3 else { continue }
                l.content[spec.id] = .choice(cs[Int(rng.unit() * Double(cs.count))].id)
            case (.toggle, .toggle(let b)):
                guard strength == .bold, rng.unit() < 0.3 else { continue }
                l.content[spec.id] = .toggle(!b)
            case (.colors, .colors(let cs)):
                // A layer's own colours turn with the palette; palette-following ones follow it.
                guard strength != .subtle else { continue }
                let turn = strength == .bold ? rng.signed() * 60 : rng.signed() * strength.hueTurn
                l.content[spec.id] = .colors(turnHues(cs, by: turn))
            default:
                continue  // images, and colours following the palette
            }
        }
        if !isBackground {
            let o = l.opacity + rng.signed() * strength.reach * 0.5
            l.opacity = min(max(o, 0.25), 1)
        }
        return l
    }

    static func varyNumber(_ d: Double, range: ClosedRange<Double>, strength: RandomStrength, whole: Bool,
                           rng: inout Rng) -> Double {
        let span = range.upperBound - range.lowerBound
        var lo = range.lowerBound, hi = range.upperBound
        if strength == .bold { lo += span * boldMargin; hi -= span * boldMargin }
        // Values already outside the middle (the user's own) may stay where they are.
        let current = min(max(d, range.lowerBound), range.upperBound)
        lo = min(lo, current); hi = max(hi, current)
        var v = current + rng.signed() * strength.reach * span
        v = min(max(v, lo), hi)
        if whole { v = v.rounded() }
        return v
    }

    /// Speeds scale rather than shift, so slow layers stay slow and still stays still.
    static func varySpeed(_ d: Double, range: ClosedRange<Double>, strength: RandomStrength, rng: inout Rng) -> Double {
        guard d > 0 else { return d }
        let f = exp(rng.signed() * strength.reach * 1.2)
        return min(max(d * f, range.lowerBound), range.upperBound)
    }

    /// A count (shown with no decimals) stays a whole number.
    static func isWhole(_ spec: ParamSpec) -> Bool {
        if case .number(_, let f) = spec.kind { return f.contains(".0f") }
        return false
    }

    /// The same colours with their hues turned in Oklch; lightness and
    /// colourfulness are kept (within sRGB). Rounded to 8 bits, as files store
    /// them, so a saved result is exactly the same.
    public static func turnHues(_ colors: [RGB], by degrees: Double) -> [RGB] {
        guard degrees != 0 else { return colors }
        return colors.map { c in
            let lab = Oklab.fromRGB(c)
            let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
            guard chroma > 1e-4 else { return c }
            let hue = atan2(lab.z, lab.y) * 180 / .pi + degrees
            let turned = Palettes.oklch(lab.x, chroma, hue)
            return RGB(hex: turned.hex) ?? turned
        }
    }

    static func layerKey(_ id: UUID) -> UInt32 {
        let u = id.uuid
        let bytes = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        var h: UInt32 = 0x811C_9DC5
        for b in bytes { h = LoopHash.hash(h, UInt32(b)) }
        return h
    }

    /// A stream of integer hashes from a seed (never `sin()`-based, so it's
    /// the same on every Mac).
    struct Rng {
        var seed: UInt32
        var counter: UInt32 = 0

        mutating func next() -> UInt32 {
            counter &+= 1
            return LoopHash.hash(seed, counter, 0xA11CE)
        }

        mutating func unit() -> Double { LoopHash.unit(next()) }
        /// From -1 to 1.
        mutating func signed() -> Double { unit() * 2 - 1 }
    }
}
