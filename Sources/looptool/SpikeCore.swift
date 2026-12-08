import Foundation
import LoopCore

// App-shell spike (spike/app-shell, SPIKE-APP-SHELL.md step 2): data for the
// TypeScript port of LoopCore, so it reads the same layer declarations as
// Swift instead of a hand copy, and can be checked against Swift on many
// projects.
//
//   declarations.json   every layer type, the built-in palettes and blend modes
//   corpus/NAME.json    a project as Swift saves it
//   corpus/NAME.expected.json
//                       Swift's loop plans for it under many loop settings and
//                       frame rates, and the shader values of each visible
//                       layer at its own plan (as `looptool scene` writes them)
//   old/NAME.json       (if given) older-version files, each beside
//                       NAME.saved.json: Swift's reading of it, saved again
//   presets.json        the built-in presets (milestone S phase 2)
//   checks.json         Swift's answers for the TS ports of Limits,
//                       Randomiser and Palettes: setting problems, broken
//                       projects' problems, layer-scope variations, random
//                       palettes and hue turns

enum SpikeCore {
    static func write(to out: URL, oldFiles: URL?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: out.appending(path: "corpus"), withIntermediateDirectories: true)
        try json(declarations()).write(to: out.appending(path: "declarations.json"))
        try json(presets()).write(to: out.appending(path: "presets.json"))
        try json(checks()).write(to: out.appending(path: "checks.json"))

        var projects: [(String, Project)] = []
        for preset in Presets.builtIn {
            projects.append(("preset-\(preset.id)", preset.project))
            for (i, strength) in [RandomStrength.subtle, .balanced, .bold, .bold].enumerated() {
                let seed = UInt32(101 + i * 37)
                projects.append(("preset-\(preset.id)-\(strength.rawValue)-\(seed)",
                                 Randomiser.variation(of: preset.project, seed: seed, strength: strength)))
            }
        }
        for file in try fm.contentsOfDirectory(atPath: "Examples").sorted() where file.hasSuffix(".json") {
            projects.append(("example-\(file.dropLast(5))", try Project.load(from: URL(fileURLWithPath: "Examples/\(file)"))))
        }
        for (name, p) in projects {
            try ProjectFile.save(p, to: out.appending(path: "corpus/\(name).json"))
            try json(expected(p)).write(to: out.appending(path: "corpus/\(name).expected.json"))
        }

        var olds = 0
        if let oldFiles {
            for file in try fm.contentsOfDirectory(atPath: oldFiles.path).sorted()
            where file.hasSuffix(".json") && !file.hasSuffix(".saved.json") {
                let url = oldFiles.appending(path: file)
                try ProjectFile.save(try Project.load(from: url), to: oldFiles.appending(path: "\(file.dropLast(5)).saved.json"))
                olds += 1
            }
        }
        print("Wrote declarations (\(LayerTypes.all.count) types) and \(projects.count) projects to \(out.path)"
              + (olds > 0 ? "; \(olds) older files upgraded" : ""))
    }

    // MARK: - Declarations

    static func declarations() -> [String: Any] {
        [
            "layerTypes": LayerTypes.all.map(layerType),
            "palettes": Palettes.builtIn.map { ["id": $0.id, "name": $0.name, "group": $0.group, "colors": $0.colors.map(\.hex)] },
            "standardPalette": Palettes.standard.id,
            "blendModes": BlendMode.allCases.map { ["id": $0.rawValue, "name": $0.displayName, "shaderIndex": Int($0.shaderIndex)] },
            "categories": LayerType.Category.allCases.map { ["id": $0.rawValue, "title": $0.title] },
            "gradeSettings": Grade.settings.map { ["id": $0.id, "label": $0.label, "min": $0.range.lowerBound, "max": $0.range.upperBound, "format": $0.format] },
            "limits": ["maxOverlays": Limits.maxOverlays, "paletteMin": Palettes.count.lowerBound, "paletteMax": Palettes.count.upperBound,
                       "motionIntensityMin": LoopSettings.motionIntensityRange.lowerBound, "motionIntensityMax": LoopSettings.motionIntensityRange.upperBound],
            "presetGroups": Presets.groups,
        ]
    }

    // MARK: - Presets and checks (milestone S phase 2)

    static func projectJSON(_ p: Project) throws -> String { String(decoding: try p.jsonData(), as: UTF8.self) }

    static func presets() throws -> [[String: Any]] {
        try Presets.builtIn.map { ["id": $0.id, "name": $0.name, "group": $0.group, "summary": $0.summary, "project": try projectJSON($0.project)] }
    }

    static func problems(_ ps: [LimitProblem]) -> [[String: Any]] {
        ps.map { ["path": $0.path, "message": $0.message, "layer": $0.layerID?.uuidString ?? NSNull()] }
    }

    /// Values to try on every setting: in range, past each end, the wrong kind, and colour counts.
    static func trialValues(_ spec: ParamSpec) -> [ParamValue] {
        let c = RGB(hex: "#3374B0")!
        var v: [ParamValue] = [spec.defaultValue, .number(1), .choice("nope"), .toggle(true), .colors([c]), .colors([c, c, c, c, c, c]), .palette]
        switch spec.kind {
        case .number(let r, _), .signedSpeed(let r, _, _):
            let span = r.upperBound - r.lowerBound
            v += [r.lowerBound, r.upperBound, r.lowerBound - span * 0.01, r.upperBound + span * 0.37, -r.upperBound, -r.lowerBound * 0.5, 0, 1234.5678]
                .map { ParamValue.number($0) }
        case .choice(let cs): v += cs.map { .choice($0.id) }
        case .colors(let lo, let hi): v += [0, lo, hi, hi + 1].map { .colors(Array(repeating: c, count: $0)) }
        default: break
        }
        return v
    }

    static func checks() throws -> [String: Any] {
        // Every setting of every type against trial values, and unknown settings.
        var settings: [[String: Any]] = []
        for t in LayerTypes.all {
            for spec in t.params {
                for v in trialValues(spec) {
                    settings.append(["type": t.id, "setting": spec.id, "value": value(v),
                                     "problem": Limits.problem(type: t, setting: spec.id, value: v) ?? NSNull()])
                }
            }
            settings.append(["type": t.id, "setting": "sparkle", "value": 1,
                             "problem": Limits.problem(type: t, setting: "sparkle", value: .number(1)) ?? NSNull()])
        }

        // Broken projects, each as a file and Swift's problems in it.
        let base = Presets.find("midnight-silk")!.project
        var broken: [(String, Project)] = []
        func add(_ name: String, _ change: (inout Project) -> Void) { var p = base; change(&p); broken.append((name, p)) }
        add("as is") { _ in }
        add("snow background") { $0.layers[0] = Layer(.snow, name: "Background", seed: 1) }
        add("mesh overlay") { $0.layers.append(Layer(.mesh, seed: 2)) }
        add("too many layers") { p in for i in 0..<8 { p.layers.append(Layer(.dust, seed: UInt32(i + 3))) } }
        add("opacity") { $0.layers[1].opacity = 1.2; $0.layers[2].opacity = -0.25 }
        add("numbers") { $0.layers[1].content["bands"] = .number(99); $0.layers[2].content["density"] = .number(-3) }
        add("speed out of range") { $0.layers[1].content["speed"] = .number(5) }
        add("palette") { $0.palette = Array($0.palette.prefix(2)) }
        add("grade") { $0.grade.vignette = 1.5; $0.grade.contrast = -0.75; $0.grade.textSafeAmount = 1.25 }
        add("intensity") { $0.loop.motionIntensity = 2.5 }
        add("max duration") { $0.loop.maxDuration = 61 }
        add("locked short") { $0.loop.lockedDuration = 0.5 }
        add("locked long") { $0.loop.lockedDuration = 75.25 }
        add("speed raised") { p in
            p.layers[0] = Layer(.gradient, name: "Background", seed: 1)
            p.layers[0].content["rotationSpeed"] = .number(36); p.loop.lockedDuration = 9.4
        }
        add("speed raised, reversed") { p in
            p.layers[0] = Layer(.gradient, name: "Background", seed: 1)
            p.layers[0].content["rotationSpeed"] = .number(-36); p.loop.lockedDuration = 9.0
        }
        add("speed raised by intensity") { p in
            p.layers.append(Layer(.streaks, seed: 9)); p.layers[3].content["speed"] = .number(0.9)
            p.loop.motionIntensity = 2; p.loop.lockedDuration = 3.3
        }
        add("many") { p in
            p.layers[1].opacity = 3; p.layers[2].content["density"] = .number(-3); p.palette = []
            p.grade.brightness = 4; p.loop.lockedDuration = 5.5
        }
        let projects: [[String: Any]] = try broken.map { name, p in
            ["name": name, "project": try projectJSON(p), "problems": problems(Limits.problems(in: p))]
        }
        // newProblems: each broken project after the preset, and back.
        let changes: [[String: Any]] = broken.map { name, p in
            ["name": name, "added": problems(Limits.newProblems(from: base, to: p)),
             "removed": problems(Limits.newProblems(from: p, to: base))]
        }

        // Layer-scope variations of each preset (project scope is in the corpus).
        var layerScope: [[String: Any]] = []
        for (pi, preset) in Presets.builtIn.enumerated() {
            for (k, strength) in RandomStrength.allCases.enumerated() {
                let index = (pi + k) % preset.project.layers.count
                let seed = UInt32(500 + pi * 7 + k)
                let v = Randomiser.variation(of: preset.project, seed: seed, strength: strength, scope: .layer(preset.project.layers[index].id))
                layerScope.append(["preset": preset.id, "base": try projectJSON(preset.project), "seed": seed,
                                   "strength": strength.rawValue, "layer": index, "project": try projectJSON(v)])
            }
        }
        // A locked layer, an image source, a still aurora.
        var locked = Presets.find("northern-lights")!.project
        locked.layers[1].isLocked = true
        locked.layers.append(Layer(.morph, seed: 8))
        locked.layers[3].content["source"] = .choice("image"); locked.layers[3].content["image"] = .choice("lake.jpg")
        locked.layers[2].content["speed"] = .number(0)
        for seed in UInt32(1)...12 {
            for strength in RandomStrength.allCases {
                let v = Randomiser.variation(of: locked, seed: seed, strength: strength)
                layerScope.append(["preset": "locked", "base": try projectJSON(locked), "seed": seed, "strength": strength.rawValue,
                                   "layer": NSNull(), "project": try projectJSON(v)])
            }
        }

        var palettes: [[String: Any]] = []
        for seed in [UInt32(0), 1, 2, 3, 7, 42, 99, 1000, 65535, 4_000_000_000] + (UInt32(100)...UInt32(160)).map { $0 * 7919 } {
            palettes.append(["seed": seed, "scheme": NSNull(), "colors": Palettes.random(seed: seed).map(\.hex)])
            for scheme in Palettes.Scheme.allCases {
                palettes.append(["seed": seed, "scheme": scheme.rawValue, "colors": Palettes.random(seed: seed, scheme: scheme).map(\.hex)])
            }
        }
        var turns: [[String: Any]] = []
        for p in Palettes.builtIn {
            for d in [-60.0, -25, -3.5, 0, 12.25, 25, 60, 179] {
                turns.append(["colors": p.colors.map(\.hex), "degrees": d, "turned": Randomiser.turnHues(p.colors, by: d).map(\.hex)])
            }
        }
        turns.append(["colors": ["#000000", "#808080", "#FFFFFF", "#FF0000", "#00FF00", "#0000FF"], "degrees": 40,
                      "turned": Randomiser.turnHues(["#000000", "#808080", "#FFFFFF", "#FF0000", "#00FF00", "#0000FF"].map { RGB(hex: $0)! }, by: 40).map(\.hex)])

        return ["settings": settings, "projects": projects, "changes": changes, "base": try projectJSON(base),
                "variations": layerScope, "randomPalettes": palettes, "hueTurns": turns]
    }

    static func layerType(_ t: LayerType) -> [String: Any] {
        let role: String = switch t.role { case .background: "background"; case .overlay: "overlay"; case .either: "either" }
        var motion: [String: Any]
        switch t.motion {
        case .none: motion = ["style": "none"]
        case .continuous(let speed, let perCycle, let noun): motion = ["style": "continuous", "speed": speed, "perCycle": perCycle, "noun": noun]
        case .wander(let speed): motion = ["style": "wander", "speed": speed]
        case .lifetimes(let speed): motion = ["style": "lifetimes", "speed": speed]
        }
        return [
            "id": t.id, "name": t.name, "summary": t.summary, "role": role, "category": t.category.rawValue,
            "shader": t.shader, "defaultOpacity": t.defaultOpacity, "defaultBlend": t.defaultBlend.rawValue,
            "motionNote": t.motionNote, "motion": motion, "params": t.params.map(param),
        ]
    }

    static func param(_ p: ParamSpec) -> [String: Any] {
        var kind: [String: Any]
        switch p.kind {
        case .number(let r, let f): kind = ["kind": "number", "min": r.lowerBound, "max": r.upperBound, "format": f]
        case .signedSpeed(let r, let f, let d):
            kind = ["kind": "signedSpeed", "min": r.lowerBound, "max": r.upperBound, "format": f, "directions": [d.0, d.1]]
        case .choice(let cs): kind = ["kind": "choice", "choices": cs.map { ["id": $0.id, "label": $0.label] }]
        case .colors(let lo, let hi): kind = ["kind": "colors", "min": lo, "max": hi]
        case .toggle: kind = ["kind": "toggle"]
        case .image: kind = ["kind": "image"]
        }
        var d: [String: Any] = ["id": p.id, "label": p.label, "type": kind, "default": value(p.defaultValue), "group": p.group]
        if let w = p.visibleWhen { d["visibleWhen"] = ["param": w.param, "values": w.values] }
        if case .colors = p.kind {
            d["palette"] = switch p.palettePick {
            case .all: ["pick": "all"]
            case .darkest(let n): ["pick": "darkest", "n": n]
            case .lightest(let n): ["pick": "lightest", "n": n]
            case .darkAndLight: ["pick": "darkAndLight"]
            case .accent: ["pick": "accent"]
            }
        }
        return d
    }

    /// A setting's value as a project file stores it.
    static func value(_ v: ParamValue) -> Any {
        switch v {
        case .number(let d): d
        case .choice(let s): s
        case .colors(let cs): cs.map(\.hex)
        case .toggle(let b): b
        case .palette: "palette"
        }
    }

    // MARK: - Expected results

    /// Loop settings and frame rates to solve each project under.
    static let loopVariants: [(String, (inout Project) -> Void)] = [
        ("as saved", { _ in }),
        ("shorter", { $0.loop.variety = .shorter; $0.loop.lockedDuration = nil }),
        ("longer", { $0.loop.variety = .longer; $0.loop.lockedDuration = nil }),
        ("max 12", { $0.loop.maxDuration = 12; $0.loop.lockedDuration = nil }),
        ("longer, max 15", { $0.loop.variety = .longer; $0.loop.maxDuration = 15; $0.loop.lockedDuration = nil }),
        ("locked 7.3", { $0.loop.lockedDuration = 7.3 }),
        ("intensity 0", { $0.loop.motionIntensity = 0 }),
        ("intensity 0.4", { $0.loop.motionIntensity = 0.4 }),
        ("intensity 1.6", { $0.loop.motionIntensity = 1.6; $0.loop.lockedDuration = nil }),
        ("intensity 2", { $0.loop.motionIntensity = 2; $0.loop.lockedDuration = nil }),
    ]

    static func expected(_ project: Project) -> [String: Any] {
        var plans: [[String: Any]] = []
        for fps in ExportSettings.frameRates {
            for (name, change) in loopVariants {
                var p = project
                p.export.fps = fps
                change(&p)
                let plan = p.loopPlan()
                plans.append([
                    "variant": name, "fps": fps, "frameCount": plan.timing.frameCount,
                    "cycles": Dictionary(uniqueKeysWithValues: plan.cycles.map { ($0.key.uuidString, $0.value) }),
                    "speedRatios": Dictionary(uniqueKeysWithValues: plan.speedRatios.map { ($0.key.uuidString, $0.value) }),
                ])
            }
        }
        return ["plans": plans, "scene": scene(project), "bitrate": project.export.bitrate,
                "limits": problems(Limits.problems(in: project))]
    }

    /// Each visible layer's shader values at the project's own plan, as
    /// `looptool scene` writes them for the WebGPU page.
    static func scene(_ p: Project) -> [String: Any] {
        let plan = p.loopPlan()
        let layers: [[String: Any]] = p.layers.filter(\.isVisible).enumerated().map { index, layer in
            let content = p.renderContent(layer)
            let type = content.type
            var values: [String: Any] = [:]
            for spec in type.params {
                switch spec.kind {
                case .number, .signedSpeed: values[spec.id] = content.number(spec.id)
                case .choice(let choices): values[spec.id] = choices.firstIndex { $0.id == content.choice(spec.id) } ?? 0
                case .toggle: values[spec.id] = content.toggle(spec.id) ? 1 : 0
                case .colors:
                    var cs = content.colors(spec.id)
                    if cs.isEmpty { cs = [RGB(0, 0, 0)] }
                    if cs.count == 1 { cs.append(cs[0]) }
                    values[spec.id] = cs.map { c in let l = Oklab.fromRGB(c); return [l.x, l.y, l.z, 0] }
                    values[spec.id + "Count"] = cs.count
                case .image:
                    if let name = content.image(spec.id) { values[spec.id] = name }
                }
            }
            values["loopCycles"] = content.signedCycles(plan.cycles(for: layer.id))
            if case .wander(let speed) = type.motion {
                values["wanderRadius"] = Wander.radius(speed: content.number(speed), duration: plan.duration)
            }
            return ["type": type.id, "shader": type.shader, "name": layer.name,
                    "opacity": min(max(layer.opacity, 0), 1), "blendMode": Int(layer.blendMode.shaderIndex),
                    "seed": Int(layer.seed), "isBackground": index == 0 ? 1 : 0, "values": values]
        }
        return ["duration": plan.duration, "fps": plan.timing.fps, "frameCount": plan.timing.frameCount, "layers": layers,
                "grade": grade(p)]
    }

    /// The grade pass's values, as `Renderer.encode` fills `GradeUniforms` (null when the pass is skipped).
    static func grade(_ p: Project) -> Any {
        let g = p.grade
        guard !g.isNeutral else { return NSNull() }
        let t = Oklab.fromRGB(g.tint)
        let vc = g.vignetteRGB(palette: p.palette)
        return [
            "tint": [t.x, t.y, t.z, 0],
            "vignetteColor": [Oklab.srgbToLinear(vc.r), Oklab.srgbToLinear(vc.g), Oklab.srgbToLinear(vc.b), 0],
            "brightness": g.brightness, "contrast": g.contrast, "saturation": g.saturation,
            "tintAmount": g.tintAmount, "vignette": g.vignette,
            "textSafeAmount": g.dimsText ? g.textSafeAmount : 0, "textSafeArea": Int(g.textSafe.shaderIndex),
        ] as [String: Any]
    }

    static func json(_ o: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
    }
}
