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

enum SpikeCore {
    static func write(to out: URL, oldFiles: URL?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: out.appending(path: "corpus"), withIntermediateDirectories: true)
        try json(declarations()).write(to: out.appending(path: "declarations.json"))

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
        ]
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
        return ["plans": plans, "scene": scene(project), "bitrate": project.export.bitrate]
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
