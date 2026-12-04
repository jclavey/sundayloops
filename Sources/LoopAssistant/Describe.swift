import Foundation
import LoopCore

// Layer types and projects as JSON for the assistant, generated from the
// layer declarations, so new types and settings appear without changes here.

extension ParamValue {
    var json: JSON {
        switch self {
        case .number(let d): .number(d)
        case .choice(let s): .string(s)
        case .colors(let cs): .array(cs.map { .string($0.hex) })
        case .toggle(let b): .bool(b)
        case .palette: "palette"
        }
    }
}

extension ParamSpec {
    /// A JSON value as this setting's value, or why it can't be one. Strict:
    /// the shape must match, and the value must be within the limits.
    func value(from j: JSON) throws -> ParamValue {
        let v: ParamValue
        switch (kind, j) {
        case (.number, .number(let d)), (.signedSpeed, .number(let d)): v = .number(d)
        case (.choice, .string(let s)), (.image, .string(let s)): v = .choice(s)
        case (.toggle, .bool(let b)): v = .toggle(b)
        case (.colors, .string("palette")): v = .palette
        case (.colors, .array(let a)):
            var cs: [RGB] = []
            for item in a {
                guard let s = item.string, let c = RGB(hex: s) else {
                    throw ToolError("colours are hex strings such as \"#0E1A2B\"; got \(item.compact())")
                }
                cs.append(c)
            }
            v = .colors(cs)
        default:
            throw ToolError("must be \(expected); got \(j.compact())")
        }
        if let p = problem(with: v) { throw ToolError(p) }
        return v
    }

    /// The unit printed after the number, from the display format ("°", "/min").
    var unit: String {
        let f: String
        switch kind {
        case .number(_, let fmt), .signedSpeed(_, let fmt, _): f = fmt
        default: return ""
        }
        return f.replacingOccurrences(of: #"%[-+ 0#]*\d*(\.\d+)?[fgde]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "%%", with: "%")
    }

    var info: JSON {
        var o: [String: JSON] = ["id": .string(id), "label": .string(label), "group": .string(group),
                                 "default": defaultValue.json]
        switch kind {
        case .number(let r, _):
            o["type"] = "number"; o["min"] = .number(r.lowerBound); o["max"] = .number(r.upperBound)
        case .signedSpeed(let r, _, let dirs):
            o["type"] = "speed"
            o["min"] = .number(r.lowerBound); o["max"] = .number(r.upperBound)
            o["note"] = .string("0 is still; otherwise from min to max, positive \(dirs.0.lowercased()), negative \(dirs.1.lowercased())")
        case .choice(let cs):
            o["type"] = "choice"
            o["choices"] = .array(cs.map { ["id": .string($0.id), "label": .string($0.label)] })
        case .colors(let lo, let hi):
            o["type"] = "colours"; o["minColours"] = .number(Double(lo)); o["maxColours"] = .number(Double(hi))
            o["note"] = .string("hex colours, or \"palette\" to follow the project palette (taking \(palettePick.description))")
        case .toggle:
            o["type"] = "toggle"
        case .image:
            o["type"] = "image"
            o["note"] = "a file name in the project's assets, from import_image; empty for none"
        }
        if !unit.isEmpty { o["unit"] = .string(unit) }
        if let w = visibleWhen {
            o["usedWhen"] = ["setting": .string(w.param), "is": .array(w.values.map { .string($0) })]
        }
        return .object(o)
    }
}

extension LayerType {
    var roleText: String {
        switch role {
        case .background: "background"
        case .overlay: "overlay"
        case .either: "background or overlay"
        }
    }

    var motionInfo: JSON {
        var o: [String: JSON] = [:]
        switch motion {
        case .none:
            o["style"] = "still"
        case .continuous(let speed, let perCycle, let noun):
            o["style"] = "continuous"
            o["speedSetting"] = .string(speed)
            let per = perCycle == 1 ? "1 \(noun)" : String(format: "%g", perCycle) + " (\(noun))"
            o["howItLoops"] = .string("travels and repeats; one cycle is \(per) in the speed setting's units. The loop length is chosen so each layer runs a whole number of cycles, adjusting speeds slightly")
        case .wander(let speed):
            o["style"] = "wander"
            o["speedSetting"] = .string(speed)
            o["howItLoops"] = "drifts organically and returns by another route; fits any loop length at any speed"
        case .lifetimes(let speed):
            o["style"] = "lifetimes"
            o["speedSetting"] = .string(speed)
            o["howItLoops"] = "particles live a whole number of lifetimes per loop; fits any loop length at any speed"
        }
        if !motionNote.isEmpty { o["note"] = .string(motionNote) }
        return .object(o)
    }

    var info: JSON {
        [
            "id": .string(id), "name": .string(name), "summary": .string(summary), "role": .string(roleText),
            "category": .string(category.title),
            "motion": motionInfo,
            "newLayer": ["opacity": .number(defaultOpacity), "blendMode": .string(defaultBlend.rawValue)],
            "settings": .array(params.map(\.info)),
        ]
    }
}

extension Grade {
    var json: JSON {
        var o: [String: JSON] = ["tint": .string(tint.hex)]
        for s in Grade.settings { o[s.id] = .number(self[keyPath: s.keyPath]) }
        switch vignetteColor {
        case .color(let c): o["vignetteColor"] = .string(c.hex)
        case .palette: o["vignetteColor"] = "palette (its darkest)"
        }
        o["textSafe"] = .string(textSafe.rawValue)
        o["textSafeAmount"] = .number(textSafeAmount)
        if isNeutral { o["note"] = "neutral: no change" }
        return .object(o)
    }
}

extension Project {
    /// Everything the assistant needs to see: layers with every setting, the
    /// loop and its plan, export settings, and any limits already broken.
    func info(file: URL?) -> JSON {
        let plan = loopPlan()
        var layersJSON: [JSON] = []
        for (i, l) in layers.enumerated() {
            var settings: [String: JSON] = [:]
            var unused: [String] = []
            var fromPalette: [String: JSON] = [:]
            for spec in l.content.type.params {
                guard let v = l.content[spec.id] else { continue }
                settings[spec.id] = v.json
                if !l.content.isVisible(spec) { unused.append(spec.id) }
                if l.content.isLinked(spec.id) {
                    fromPalette[spec.id] = .array(l.content.colors(spec.id, palette: palette).map { .string($0.hex) })
                }
            }
            var o: [String: JSON] = [
                "index": .number(Double(i)), "id": .string(l.id.uuidString), "name": .string(l.name),
                "type": .string(l.content.type.id), "visible": .bool(l.isVisible), "locked": .bool(l.isLocked),
                "opacity": .number(l.opacity), "blendMode": .string(l.blendMode.rawValue),
                "seed": .number(Double(l.seed)), "settings": .object(settings),
            ]
            if !unused.isEmpty { o["unusedSettings"] = .array(unused.map { .string($0) }) }
            if !fromPalette.isEmpty { o["coloursFromPalette"] = .object(fromPalette) }
            if let c = plan.cycles[l.id] {
                o["loop"] = .string(String(format: "%d cycle%@ per loop, speed %+.1f%% to fit%@", c, c == 1 ? "" : "s",
                                           plan.speedChange(for: l.id) * 100,
                                           plan.isAdjusted(l.id) ? " (more than the 5% tolerance)" : ""))
            }
            layersJSON.append(.object(o))
        }
        var loopJSON: [String: JSON] = [
            "variety": .string(loop.variety.rawValue),
            "lockedDuration": loop.lockedDuration.map { .number($0) } ?? .null,
            "maxDuration": loop.maxDuration.map { .number($0) } ?? .null,
            "motionIntensity": .number(loop.motionIntensity),
            "duration": .number(plan.duration), "frames": .number(Double(plan.timing.frameCount)),
            "fps": .number(Double(plan.timing.fps)),
        ]
        loopJSON["note"] = loop.lockedDuration != nil ? "length locked"
            : loop.maxDuration.map { .string(String(format: "length chosen by the loop solver, at most %gs", $0)) }
            ?? .string("length chosen by the loop solver, aiming for \(Int(loop.variety.target))s")
        var o: [String: JSON] = [
            "name": .string(name),
            "loop": .object(loopJSON),
            "export": [
                "resolution": .string(export.resolution.label), "fps": .number(Double(export.fps)),
                "quality": .string(export.quality.rawValue),
                "estimatedSize": .string(String(format: "%.0f MB", Double(export.estimatedBytes(duration: plan.duration)) / 1e6)),
            ],
            "layers": .array(layersJSON),
            "palette": .array(palette.map { .string($0.hex) }),
            "grade": grade.json,
        ]
        if let file { o["file"] = .string(file.path) }
        let problems = Limits.problems(in: self)
        if !problems.isEmpty {
            o["limitsAlreadyBroken"] = .array(problems.map { .string($0.description) })
        }
        return .object(o)
    }
}
