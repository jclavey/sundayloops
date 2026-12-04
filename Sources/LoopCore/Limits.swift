import Foundation

// Limits for changes made by the AI assistant's tools and by Randomise. They
// don't apply to the user's own edits or to values already in a file: those
// are kept as they are (see `ParamSpec.conform`).
//
// These are the checks that need no rendering: each setting within its
// declared range and shape, layers in a valid place in the stack, the loop
// length, and speeds after the loop solver has fitted them. Brightness and
// flashing are measured on rendered frames (`ComfortCheck` in LoopRender).
//
// Every problem says what's wrong and what's allowed, so whoever asked can
// correct the request.

/// Something a change isn't allowed to do, with the reason.
public struct LimitProblem: Equatable, Hashable, Sendable, CustomStringConvertible {
    /// Where: "layer 2 (Snow) › speed", "loop › lockedDuration".
    public var path: String
    public var message: String
    /// The layer it's about, if any, so a problem keeps its identity when the
    /// layer moves in the stack.
    public var layerID: UUID?

    public init(_ path: String, _ message: String, layer: UUID? = nil) {
        self.path = path; self.message = message; self.layerID = layer
    }

    /// Identity for comparing before and after a change: the layer, the part
    /// of it (the path after the layer) and the message.
    var key: String {
        let part = path.components(separatedBy: " › ").dropFirst(layerID == nil ? 0 : 1).joined(separator: " › ")
        return "\(layerID?.uuidString ?? "-")|\(part)|\(message)"
    }

    public var description: String { "\(path): \(message)" }
}

extension ParamSpec {
    /// Why `value` isn't allowed for this setting, or nil if it is. Unlike
    /// `clamp`, nothing is adjusted: a value outside the range is refused.
    public func problem(with value: ParamValue) -> String? {
        switch (kind, value) {
        case let (.number(range, format), .number(d)):
            guard d.isFinite else { return "must be a number" }
            if !range.contains(d) {
                return "must be from \(Self.show(range.lowerBound, format)) to \(Self.show(range.upperBound, format)); got \(Self.show(d, format))"
            }
            return nil
        case let (.signedSpeed(range, format, dirs), .number(d)):
            guard d.isFinite else { return "must be a number" }
            if d != 0 && !range.contains(abs(d)) {
                return "must be 0 (still), or from \(Self.show(range.lowerBound, format)) to \(Self.show(range.upperBound, format)) either way (positive is \(dirs.0.lowercased()), negative \(dirs.1.lowercased())); got \(Self.show(d, format))"
            }
            return nil
        case let (.choice(cs), .choice(s)):
            if !cs.contains(where: { $0.id == s }) {
                return "must be one of \(cs.map { "\"\($0.id)\"" }.joined(separator: ", ")); got \"\(s)\""
            }
            return nil
        case let (.colors(lo, hi), .colors(cs)):
            if !(lo...hi).contains(cs.count) {
                let want = lo == hi ? "exactly \(lo)" : "\(lo) to \(hi)"
                return "needs \(want) colour\(hi == 1 ? "" : "s"); got \(cs.count)"
            }
            return nil
        case (.toggle, .toggle), (.colors, .palette):
            return nil
        case (.image, .choice):
            // Whether the file exists in the project's assets is checked where
            // the assets are known.
            return nil
        default:
            return "must be \(expected)"
        }
    }

    /// What kind of value this setting takes, for messages and tool descriptions.
    public var expected: String {
        switch kind {
        case .number, .signedSpeed: "a number"
        case .choice: "one of its choices (a string)"
        case .colors: "a list of colours such as [\"#0E1A2B\", \"#CEA753\"], or \"palette\" to follow the project palette"
        case .toggle: "true or false"
        case .image: "an image file name in the project's assets"
        }
    }

    /// A number as the app shows it, using the setting's printf format.
    public static func show(_ d: Double, _ format: String) -> String {
        String(format: format, d)
    }
}

public enum Limits {
    public static let opacity: ClosedRange<Double> = 0...1
    /// Layers above the background. More still work, but the preview may drop frames.
    public static var maxOverlays: Int { Project.softLayerLimit }

    /// Why this setting value isn't allowed on a layer of `type`, or nil if it is.
    public static func problem(type: LayerType, setting id: String, value: ParamValue) -> String? {
        guard let spec = type.param(id) else {
            return "isn't a setting of \(type.name) (\(type.id)); its settings are \(type.params.map(\.id).joined(separator: ", "))"
        }
        return spec.problem(with: value)
    }

    /// Every problem in a project, checked as a whole: settings, the stack,
    /// the loop length, and speeds after the loop solver has fitted them.
    ///
    /// Changes are judged by the problems they add (`newProblems`), so a
    /// project that already breaks a limit through the user's own edits can
    /// still be changed in other ways.
    public static func problems(in project: Project) -> [LimitProblem] {
        var out: [LimitProblem] = []
        if project.layers.isEmpty {
            return [LimitProblem("layers", "a project needs a background layer")]
        }
        if project.layers.count - 1 > maxOverlays {
            out.append(LimitProblem("layers", "at most \(maxOverlays) layers above the background (the preview drops frames with more)"))
        }
        for (i, layer) in project.layers.enumerated() {
            let at = path(i, layer)
            let type = layer.content.type
            if i == 0 && !type.canBeBackground {
                out.append(LimitProblem(at, "\(type.name) can't be the background; backgrounds are \(names(LayerTypes.all.filter(\.canBeBackground)))", layer: layer.id))
            }
            if i > 0 && !type.canBeOverlay {
                out.append(LimitProblem(at, "\(type.name) can only be the background; layers above it are \(names(LayerTypes.all.filter(\.canBeOverlay)))", layer: layer.id))
            }
            if !(layer.opacity.isFinite && opacity.contains(layer.opacity)) {
                out.append(LimitProblem(at + " › opacity", "must be from 0 to 1; got \(layer.opacity)", layer: layer.id))
            }
            for spec in type.params {
                guard let v = layer.content[spec.id], let p = spec.problem(with: v) else { continue }
                out.append(LimitProblem(at + " › " + spec.id, p, layer: layer.id))
            }
        }
        if !Palettes.count.contains(project.palette.count) {
            out.append(LimitProblem("palette", "needs \(Palettes.count.lowerBound) to \(Palettes.count.upperBound) colours; got \(project.palette.count)"))
        }
        for s in Grade.settings {
            let v = project.grade[keyPath: s.keyPath]
            if !(v.isFinite && s.range.contains(v)) {
                out.append(LimitProblem("grade › " + s.id, "must be from \(ParamSpec.show(s.range.lowerBound, "%g")) to \(ParamSpec.show(s.range.upperBound, "%g")); got \(ParamSpec.show(v, "%g"))"))
            }
        }
        let dim = project.grade.textSafeAmount
        if !(dim.isFinite && Grade.textSafeAmountRange.contains(dim)) {
            out.append(LimitProblem("grade › textSafeAmount", "must be from 0 to 1; got \(ParamSpec.show(dim, "%g"))"))
        }
        let k = project.loop.motionIntensity
        let kr = LoopSettings.motionIntensityRange
        if !(k.isFinite && kr.contains(k)) {
            out.append(LimitProblem("loop › motionIntensity", "must be from \(ParamSpec.show(kr.lowerBound, "%g")) to \(ParamSpec.show(kr.upperBound, "%g")); got \(ParamSpec.show(k, "%g"))"))
            return out // no loop plan to check speeds against
        }
        if let longest = project.loop.maxDuration {
            let r = LoopSolver.minDuration...LoopSolver.maxDuration
            if !(longest.isFinite && r.contains(longest)) {
                out.append(LimitProblem("loop › maxDuration", "must be from \(Int(r.lowerBound)) to \(Int(r.upperBound)) seconds; got \(longest)"))
                return out
            }
        }
        if let lock = project.loop.lockedDuration {
            let r = LoopSolver.minDuration...LoopSolver.maxDuration
            if !(lock.isFinite && r.contains(lock)) {
                out.append(LimitProblem("loop › lockedDuration", "must be from \(Int(r.lowerBound)) to \(Int(r.upperBound)) seconds; got \(lock)"))
                return out // no loop plan to check speeds against
            }
        }
        out += speedProblems(project)
        return out
    }

    /// Problems in `after` that weren't in `before`. A change is allowed when this is empty.
    public static func newProblems(from before: Project, to after: Project) -> [LimitProblem] {
        let old = Set(problems(in: before).map(\.key))
        return problems(in: after).filter { !old.contains($0.key) }
    }

    /// Cyclic layers whose speed the loop solver had to raise past the top of
    /// the setting's range (by more than its 5% tolerance) to fit the loop.
    /// Slowing down is never a problem.
    static func speedProblems(_ project: Project) -> [LimitProblem] {
        let plan = project.loopPlan()
        var out: [LimitProblem] = []
        for (i, layer) in project.layers.enumerated() {
            guard case .continuous(let id, _, _) = layer.content.type.motion,
                  let spec = layer.content.type.param(id), let top = spec.topSpeed,
                  let ratio = plan.speedRatios[layer.id],
                  let v = layer.content[id], spec.problem(with: v) == nil // else already reported
            else { continue }
            // As it renders: the motion intensity applied.
            let actual = abs(layer.content.scaledMotion(by: project.loop.motionIntensity).number(id)) * ratio
            guard actual > top * (1 + LoopSolver.tolerance) + 1e-9 else { continue }
            out.append(LimitProblem(path(i, layer) + " › " + id,
                "the \(String(format: "%.1f", plan.duration))s loop speeds it up to \(ParamSpec.show(actual, spec.format)), past the fastest allowed (\(ParamSpec.show(top, spec.format))). Lower the speed, or change the loop length or variety", layer: layer.id))
        }
        return out
    }

    static func path(_ i: Int, _ layer: Layer) -> String {
        i == 0 ? "layer 0 (background, \(layer.name))" : "layer \(i) (\(layer.name))"
    }

    static func names(_ types: [LayerType]) -> String { types.map(\.id).joined(separator: ", ") }
}

extension ParamSpec {
    /// The top of a speed setting's range.
    var topSpeed: Double? {
        switch kind {
        case .number(let r, _), .signedSpeed(let r, _, _): r.upperBound
        default: nil
        }
    }

    var format: String {
        switch kind {
        case .number(_, let f), .signedSpeed(_, let f, _): f
        default: "%g"
        }
    }
}
