import Foundation
import LoopCore
import LoopRender

// Milestone S phase 1: the corpus the Tauri app's renderer is checked against
// (app/checks/scenes). Each folder holds a project as Swift saves it
// (project.json, with its images in assets/) and Metal's frames of it at a
// few phases, so the app builds its own scene from the project with its own
// core, renders it in WebGPU and compares. Frames are 16-bit RGB, clamped to
// 0..1 as the output pass does (ref-<phase>.rgb16, little-endian, rows from
// the top), so they're small enough to carry to Windows.
//
//   scenes.json         the list: name, phases, size, and Swift's checks of
//                       each (milestone S phase 2): limit problems, comfort,
//                       loop and continuity, and motion
//   NAME/project.json   NAME/assets/…   NAME/ref-0.3700.rgb16 …
//
// The corpus: every built-in preset and example; for every layer type, its
// defaults and each other choice and toggle value, another seed, its fastest
// and its still speed, at several loop lengths and frame rates; every blend
// mode; and the grade's settings one at a time.

enum CheckScenes {
    struct Entry { let name: String; let project: Project; let phases: [Double] }

    static let timings: [(Double, Int)] = [(10, 30), (17.3, 60), (5.5, 24), (60, 25), (20, 50)]

    static func write(to out: URL, images: URL, height: Int, renderer r: Renderer) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        var list: [[String: Any]] = []
        var count = 0
        for e in try entries() {
            let dir = out.appending(path: e.name)
            try? fm.removeItem(at: dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            // Images the project uses, from the examples' assets or the test images.
            let used = Set(e.project.images)
            if !used.isEmpty {
                let assets = dir.appending(path: "assets")
                try fm.createDirectory(at: assets, withIntermediateDirectories: true)
                for name in used {
                    let from = [images.appending(path: name), URL(fileURLWithPath: "Examples/assets/\(name)")]
                        .first { fm.fileExists(atPath: $0.path) }
                    guard let from else { fail("\(e.name): no image \(name)") }
                    try fm.copyItem(at: from, to: assets.appending(path: name))
                }
            }
            try ProjectFile.save(e.project, to: dir.appending(path: "project.json"))
            r.assetFolder = dir.appending(path: "assets")
            let plan = e.project.loopPlan()
            let w = height * 16 / 9
            for phase in e.phases {
                let px = r.renderPixels(e.project, phase: phase, plan: plan, width: w, height: height)
                var data = Data(capacity: px.count * 6)
                for p in px {
                    for c in [p.x, p.y, p.z] {
                        var v = UInt16(min(max(c, 0), 1) * 65535 + 0.5).littleEndian
                        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
                    }
                }
                try data.write(to: dir.appending(path: String(format: "ref-%.4f.rgb16", phase)))
            }
            list.append(["name": e.name, "phases": e.phases, "width": w, "height": height,
                         "duration": plan.duration, "fps": plan.timing.fps, "frameCount": plan.timing.frameCount,
                         "checks": checks(e.project, plan: plan, renderer: r)])
            count += 1
        }
        let json = try JSONSerialization.data(withJSONObject: ["scenes": list, "renderer": r.device.name],
                                              options: [.prettyPrinted, .sortedKeys])
        try json.write(to: out.appending(path: "scenes.json"))
        print("Wrote \(count) scenes to \(out.path) on \(r.device.name)")
    }

    /// Swift's checks of a scene, for the app's ports of them to match.
    static func checks(_ p: Project, plan: LoopPlan, renderer r: Renderer) -> [String: Any] {
        let c = ComfortCheck.run(renderer: r, project: p, plan: plan)
        let l = LoopCheck.run(renderer: r, project: p, plan: plan)
        let m = MotionMeasure.run(renderer: r, project: p, plan: plan)
        return [
            "limits": Limits.problems(in: p).map { ["path": $0.path, "message": $0.message] },
            "comfort": ["brightestMean": c.brightestMean, "brightestFrame": c.brightestFrame, "flashArea": c.flashArea,
                        "redFlashArea": c.redFlashArea, "frameRate": c.frameRate, "passes": c.passes, "problems": c.problems],
            "loop": ["seamError": Double(l.seamError), "joinStep": l.joinStep, "typicalStep": l.typicalStep,
                     "twoFrameRatio": l.twoFrameRatio, "loopChange": l.loopChange, "passes": l.passes],
            "motion": ["typical": m.typical, "fastest": m.fastest, "largestStep": m.largestStep,
                       "direction": m.direction.map { [$0.x, $0.y] } ?? NSNull(), "movingShare": m.movingShare,
                       "trackedShare": m.trackedShare, "change": m.change, "largestChange": m.largestChange,
                       "changeSeconds": m.changeSeconds, "fps": m.fps, "slowShare": m.slowShare, "slowSeconds": m.slowSeconds,
                       "summary": m.summary],
        ]
    }

    static func entries() throws -> [Entry] {
        var out: [Entry] = []
        let full = [0.0, 0.37, 0.81], one = [0.37]
        for preset in Presets.builtIn { out.append(Entry(name: "preset-\(preset.id)", project: preset.project, phases: full)) }
        let fm = FileManager.default
        for file in try fm.contentsOfDirectory(atPath: "Examples").sorted() where file.hasSuffix(".json") {
            out.append(Entry(name: "example-\(file.dropLast(5))",
                             project: try Project.load(from: URL(fileURLWithPath: "Examples/\(file)")), phases: full))
        }

        // Each project in turn gets the next loop length and frame rate.
        var t = 0
        func timed(_ p: Project) -> Project {
            var p = p
            let (duration, fps) = timings[t % timings.count]
            t += 1
            p.loop = LoopSettings(lockedDuration: duration)
            p.export.fps = fps
            return p
        }

        for type in LayerTypes.all {
            var variants: [(String, LayerContent, UInt32)] = [("default", base(type), 1)]
            for spec in type.params {
                switch spec.kind {
                case .choice(let choices):
                    for c in choices where ParamValue.choice(c.id) != spec.defaultValue {
                        var content = base(type)
                        content.set(spec.id, c.id)
                        variants.append(("\(spec.id)-\(c.id)", content, 1))
                    }
                case .toggle:
                    var content = base(type)
                    content.set(spec.id, spec.defaultValue != .toggle(true))
                    variants.append(("\(spec.id)-flipped", content, 1))
                default: break
                }
            }
            variants.append(("seed", base(type), 4_242))
            if let speed = speedParam(type), let range = range(of: speed, in: type) {
                var fast = base(type)
                fast.set(speed, range.upperBound)
                variants.append(("fastest", fast, 7))
                if case .signedSpeed = type.params.first(where: { $0.id == speed })?.kind {
                    var back = base(type)
                    back.set(speed, range.lowerBound)
                    variants.append(("reversed", back, 9))
                }
                if range.contains(0) {
                    var still = base(type)
                    still.set(speed, 0.0)
                    variants.append(("still", still, 11))
                }
            }
            for (label, content, seed) in variants {
                out.append(Entry(name: "type-\(type.id)-\(label)", project: timed(alone(content, seed: seed)), phases: one))
            }
        }

        // Every blend mode: rays over morphing colour, at partial opacity.
        for mode in BlendMode.allCases {
            let p = Project(name: "Blend \(mode.rawValue)", layers: [
                Layer(name: "Morph", seed: 3, content: LayerContent(.morph)),
                Layer(name: "Rays", opacity: 0.7, blendMode: mode, seed: 5, content: LayerContent(.rays)),
            ])
            out.append(Entry(name: "blend-\(mode.rawValue)", project: timed(p), phases: one))
        }

        // The grade, one setting at a time, over the milestone sample.
        var grades: [(String, Grade)] = []
        func g(_ name: String, _ change: (inout Grade) -> Void) { var x = Grade(); change(&x); grades.append((name, x)) }
        g("brightness-up") { $0.brightness = 0.6 }
        g("brightness-down") { $0.brightness = -0.8 }
        g("contrast-up") { $0.contrast = 0.4 }
        g("contrast-down") { $0.contrast = -0.4 }
        g("saturation-up") { $0.saturation = 0.8 }
        g("greyscale") { $0.saturation = -1 }
        g("tint") { $0.tintAmount = 0.6 }
        g("vignette") { $0.vignette = 0.8 }
        g("vignette-palette") { $0.vignette = 1; $0.vignetteColor = .palette }
        g("vignette-colour") { $0.vignette = 0.7; $0.vignetteColor = .color(RGB(hex: "#3A1020")!) }
        g("text-safe-centre") { $0.textSafe = .centre; $0.textSafeAmount = 0.8 }
        g("text-safe-lower-third") { $0.textSafe = .lowerThird; $0.textSafeAmount = 1 }
        g("everything") {
            $0.brightness = 0.2; $0.contrast = 0.15; $0.saturation = -0.3; $0.tintAmount = 0.3
            $0.vignette = 0.5; $0.textSafe = .centre; $0.textSafeAmount = 0.5
        }
        for (name, grade) in grades {
            var p = Project.milestoneSample()
            p.grade = grade
            out.append(Entry(name: "grade-\(name)", project: p, phases: one))
        }
        return out
    }

    /// A type's defaults, with a test image in each image setting it shows.
    static func base(_ type: LayerType) -> LayerContent {
        var c = LayerContent(type)
        for spec in type.params where spec.kind == .image {
            // The image type covers the frame (an opaque photo); the others are placed or particles (transparent).
            c.set(spec.id, type.id == "image" ? "photo.png" : "alpha.png")
        }
                return c
    }

    /// On its own if it can be a background, else over black at its own blend mode.
    static func alone(_ content: LayerContent, seed: UInt32) -> Project {
        let type = content.type
        if type.role == .background {
            return Project(name: type.name, layers: [Layer(name: type.name, seed: seed, content: content)])
        }
        let black = LayerContent(.solid, ["colors": .colors([RGB(0x0A / 255.0, 0x0C / 255.0, 0x14 / 255.0)])])
        return Project(name: type.name, layers: [
            Layer(name: "Black", content: black),
            Layer(name: type.name, opacity: 1, blendMode: type.defaultBlend, seed: seed, content: content),
        ])
    }

    static func speedParam(_ type: LayerType) -> String? {
        switch type.motion {
        case .continuous(let s, _, _), .wander(let s), .lifetimes(let s): s
        default: nil
        }
    }

    static func range(of id: String, in type: LayerType) -> ClosedRange<Double>? {
        switch type.params.first(where: { $0.id == id })?.kind {
        case .number(let r, _), .signedSpeed(let r, _, _): r
        default: nil
        }
    }
}
