import Foundation
import Metal
import LoopCore
import LoopExport
import LoopRender

// Command-line render and loop check, for testing.

let usage = """
usage:
  looptool sample <out.json|out.sundayloop>          write the milestone sample project
  looptool save <project> <out.json|out.sundayloop>  read (upgrading older versions) and write
  looptool convert <old.mbg|folder>... [--replace]   make a .sundayloop beside each old .mbg package (in folders too)
  looptool plan <project> [--fps F]                  show the loop solver's result
  looptool still <project.json> <out.png> [--phase P] [--height H]
  looptool check <project.json> [--fps F]            loop and continuity checks, per layer
  looptool motion <project> [--fps F]                measured speed and change, per layer and whole
  looptool limits <project> [--fps F]               setting limits, brightness and flash checks
  looptool export <project.json> <out.mp4> [options] export, then verify
      --fps F  --res 1080|900|720|540  --quality standard|high|maximum
      --duration S (locks the length)  --keyframes SECONDS|none  --force  --psnr  [dither options]
  looptool verify <project.json> <file.mp4> [--psnr] [dither options]
  looptool bench <project.json> [--height H]         GPU time per frame
  looptool scene <project.json> <out-folder> [--height H] [--phases 0,0.5] [--fps F]
                                                     WebGPU spike: settings by name and Metal reference frames
  looptool spike-core <out-folder> [--old FOLDER]    app-shell spike: declarations and a test corpus for the TS core
  looptool check-scenes <out-folder> --images FOLDER [--height H]
                                                     the Tauri app's renderer checks: projects and Metal frames
  looptool banding <project.json> <file.mp4|-> [--frames 0,45] [--blur R] [dither options]
                                                     low-frequency error vs ideal ("-": before encoding)
  looptool raw <project.json> <out.yuv> [--count N] [dither options]   NV12 frames, to compare encoders
  looptool gpu                                       show the GPUs and which one is used
  looptool presets <out-folder> [--height H]         still, limits and comfort for every built-in preset
  looptool randomise <project> <out-folder> [--strength subtle|balanced|bold] [--seed N] [--count N]
                                                     checked variations, as stills and projects

dither options: --no-dither  --dither CODES  --grain PIXELS  --frame-dither
"""

var args = Array(CommandLine.arguments.dropFirst())

func fail(_ s: String) -> Never {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    exit(1)
}

func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

/// The loaded project's images: its file's working folder, or `assets/` beside a JSON file.
var assetFolder: URL?

func loadProject(_ path: String?) -> Project {
    guard let path else { fail(usage) }
    assetFolder = ImageAssets.folder(forProjectAt: URL(fileURLWithPath: path))
    do { return try Project.load(from: URL(fileURLWithPath: path)) } catch { fail("Can't read \(path): \(error)") }
}

/// Reads the export options from the arguments now, applies them later.
func exportOverrides() -> (inout Project) -> Void {
    let fps = option("--fps"), res = option("--res"), quality = option("--quality"), duration = option("--duration")
    return { p in
        if let f = fps {
            guard let v = Int(f), ExportSettings.frameRates.contains(v) else { fail("fps must be one of \(ExportSettings.frameRates)") }
            p.export.fps = v
        }
        if let r = res {
            guard let v = ExportSettings.Resolution(rawValue: "p" + r) else { fail("Unknown resolution \(r)") }
            p.export.resolution = v
        }
        if let q = quality {
            guard let v = ExportSettings.Quality(rawValue: q) else { fail("Unknown quality \(q)") }
            p.export.quality = v
        }
        if let d = duration, let v = Double(d) { p.loop.lockedDuration = v }
    }
}

/// --no-dither, --dither CODES, --grain PX, --frame-dither (seed by frame instead of static)
func ditherOption() -> Dither {
    var d = Dither()
    if flag("--no-dither") { d.amplitude = 0 }
    if let v = option("--dither").flatMap(Double.init) { d.amplitude = v }
    if let v = option("--grain").flatMap(Double.init) { d.grain = v }
    if flag("--frame-dither") { d.isStatic = false }
    return d
}

func makeRenderer(_ format: MTLPixelFormatName = .half) -> Renderer {
    do {
        let r = try Renderer(workingFormat: format == .half ? .rgba16Float : .rgba32Float)
        r.assetFolder = assetFolder
        return r
    } catch { fail("\(error)") }
}
enum MTLPixelFormatName { case half, float }

func writePNG(_ pixels: [SIMD4<Float>], width: Int, height: Int, to url: URL) throws {
    guard let data = PNG.data(pixels, width: width, height: height) else { throw ExportError.writer("Can't encode PNG") }
    try data.write(to: url)
}

func describe(_ plan: LoopPlan, _ p: Project) -> String {
    var lines = ["Loop: \(plan.timing.frameCount) frames at \(plan.timing.fps) fps = \(String(format: "%.3f", plan.duration))s"
        + (p.loop.lockedDuration != nil ? " (length locked)" : " (\(p.loop.variety.label.lowercased())"
           + (p.loop.maxDuration.map { String(format: ", at most %gs", $0) } ?? "") + ")")
        + (p.loop.motionIntensity != 1 ? String(format: ", motion ×%.2f", p.loop.motionIntensity) : "")]
    for l in p.layers {
        guard let c = plan.cycles[l.id] else { continue }
        let change = plan.speedChange(for: l.id) * 100
        lines.append(String(format: "  %@: %d cycles, speed %+.1f%%%@", l.name, c, change, plan.isAdjusted(l.id) ? " ADJUSTED" : ""))
    }
    return lines.joined(separator: "\n")
}

guard let command = args.first else { fail(usage) }
args.removeFirst()

switch command {
case "sample":
    guard let out = args.first else { fail(usage) }
    try ProjectFile.save(Project.milestoneSample(), to: URL(fileURLWithPath: out))
    print("Wrote \(out)")

case "save":
    guard args.count == 2 else { fail(usage) }
    let p = loadProject(args[0])
    let out = URL(fileURLWithPath: args[1])
    let thumb = ProjectFile.isProjectFile(out) ? makeRenderer().thumbnailPNG(p) : nil
    let src = URL(fileURLWithPath: args[0])
    try ProjectFile.save(p, to: out, thumbnailPNG: thumb, assetsFrom: src)
    print("Wrote \(args[1]) (version \(Project.currentVersion))")

case "convert":
    // The old format: a folder package, Name.mbg/project.json, assets/ and thumbnail.png.
    let replace = flag("--replace")
    guard !args.isEmpty else { fail(usage) }
    let fm = FileManager.default
    var packages: [URL] = []
    for arg in args {
        let url = URL(fileURLWithPath: arg)
        if url.pathExtension.lowercased() == "mbg" { packages.append(url); continue }
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: nil) else { fail("No folder at \(arg)") }
        for case let u as URL in e where u.pathExtension.lowercased() == "mbg" {
            packages.append(u)
            e.skipDescendants()
        }
    }
    var failures = 0
    for pkg in packages {
        let out = pkg.deletingPathExtension().appendingPathExtension(ProjectFile.fileExtension)
        if fm.fileExists(atPath: out.path) && !replace { print("Skipped \(pkg.path): \(out.lastPathComponent) exists (--replace to overwrite)"); continue }
        do {
            let p = try ProjectFile.decode(Data(contentsOf: pkg.appending(path: "project.json")))
            let thumb = try? Data(contentsOf: pkg.appending(path: "thumbnail.png"))
            try ProjectFile.save(p, to: out, thumbnailPNG: thumb, images: pkg.appending(path: "assets"), only: nil)
            _ = try ProjectFile.load(from: out)          // reads back
            print("Wrote \(out.path)")
        } catch {
            print("Couldn't convert \(pkg.path): \(error)")
            failures += 1
        }
    }
    if packages.isEmpty { print("No .mbg packages found") }
    if failures > 0 { exit(1) }

case "plan":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    overrides(&p)
    print(describe(p.loopPlan(), p))

case "bench":
    let height = Int(option("--height") ?? "1080") ?? 1080
    let p = loadProject(args.first)
    let r = makeRenderer()
    let width = height * 16 / 9
    var gpuTimes: [Double] = []
    for i in 0..<60 {
        let cb = r.queue.makeCommandBuffer()!
        r.encode(p, phase: Double(i) / 60, plan: p.loopPlan(), width: width, height: height, into: cb)
        cb.commit()
        cb.waitUntilCompleted()
        if i >= 5 { gpuTimes.append((cb.gpuEndTime - cb.gpuStartTime) * 1000) }
    }
    gpuTimes.sort()
    print(String(format: "%d×%d on %@: median %.2f ms/frame, worst %.2f ms", width, height, r.device.name,
                 gpuTimes[gpuTimes.count / 2], gpuTimes.last!))
    // Throughput: frames queued back to back, one command buffer each, as
    // the preview does (spike/webgpu measures the same way).
    let plan = p.loopPlan()
    let n = 240
    let t0 = Date()
    var lastCB: MTLCommandBuffer?
    for i in 0..<n {
        let cb = r.queue.makeCommandBuffer()!
        r.encode(p, phase: Double(i) / Double(n), plan: plan, width: width, height: height, into: cb)
        cb.commit()
        lastCB = cb
    }
    lastCB?.waitUntilCompleted()
    print(String(format: "  queued: %.2f ms/frame over %d frames (%.0f fps)", Date().timeIntervalSince(t0) * 1000 / Double(n), n,
                 Double(n) / Date().timeIntervalSince(t0)))

case "scene":
    // WebGPU spike (spike/webgpu): the loop plan and each layer's settings by
    // name, as `ParamLayout.pack` fills them, plus 32-bit float reference
    // frames from Metal to compare the WebGPU port against.
    let height = Int(option("--height") ?? "540") ?? 540
    let phases = (option("--phases") ?? "0,0.37,0.81").split(separator: ",").compactMap { Double($0) }
    let overrides = exportOverrides()
    guard args.count == 2 else { fail(usage) }
    var p = loadProject(args[0])
    overrides(&p)
    let out = URL(fileURLWithPath: args[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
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
                // The file goes beside scene.json, for the page to load by name.
                guard let name = content.image(spec.id), let folder = assetFolder else { break }
                values[spec.id] = name
                let dst = out.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dst)
                try? FileManager.default.copyItem(at: folder.appendingPathComponent(name), to: dst)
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
    let (ew, eh) = p.export.resolution.size
    let scene: [String: Any] = [
        "name": p.name, "duration": plan.duration, "fps": plan.timing.fps, "frameCount": plan.timing.frameCount,
        "export": ["width": ew, "height": eh, "bitrate": p.export.bitrate],
        "layers": layers,
        "references": phases.map { ["phase": $0, "file": String(format: "ref-%.4f.f32", $0), "width": height * 16 / 9, "height": height] },
    ]
    try JSONSerialization.data(withJSONObject: scene, options: [.prettyPrinted, .sortedKeys])
        .write(to: out.appendingPathComponent("scene.json"))
    let r = makeRenderer(.float)
    for phase in phases {
        let px = r.renderPixels(p, phase: phase, plan: plan, width: height * 16 / 9, height: height)
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        try data.write(to: out.appendingPathComponent(String(format: "ref-%.4f.f32", phase)))
    }
    print("Wrote \(out.path)/scene.json and \(phases.count) reference frames on \(r.device.name)")

case "check-scenes":
    // Milestone S phase 1 (CheckScenes.swift). Run from the repository root (it reads Examples/).
    let images = option("--images"), height = Int(option("--height") ?? "360") ?? 360
    guard args.count == 1, let images else { fail(usage) }
    let r = makeRenderer(.float)
    try CheckScenes.write(to: URL(fileURLWithPath: args[0]), images: URL(fileURLWithPath: images), height: height, renderer: r)

case "spike-core":
    let old = option("--old").map { URL(fileURLWithPath: $0) }
    guard args.count == 1 else { fail(usage) }
    try SpikeCore.write(to: URL(fileURLWithPath: args[0]), oldFiles: old)

case "banding":
    let overrides = exportOverrides()
    let dither = ditherOption()
    let blur = Int(option("--blur") ?? "6") ?? 6
    let frames = (option("--frames") ?? "0,45,90").split(separator: ",").compactMap { Int($0) }
    guard args.count == 2 else { fail(usage) }
    var p = loadProject(args[0])
    overrides(&p)
    let r = makeRenderer(.float)
    for f in frames {
        let m = try BandingMeter.measure(url: args[1] == "-" ? nil : URL(fileURLWithPath: args[1]), project: p, frame: f, renderer: r, blurRadius: blur, dither: dither)
        print(String(format: "frame %d: banding %.3f codes RMS (raw error %.3f, mean offset %+.3f)", f, m.blurredRMS, m.rawRMS, m.mean))
    }

case "raw":
    // Writes dithered 8-bit NV12 frames, for comparing encoders.
    let count = Int(option("--count") ?? "120") ?? 120
    let dither = ditherOption()
    let overrides = exportOverrides()
    guard args.count == 2 else { fail(usage) }
    var p = loadProject(args[0])
    overrides(&p)
    let timing = p.loopPlan().timing
    let r = makeRenderer()
    let ref = try ReferenceRenderer(renderer: r, project: p, timing: timing)
    FileManager.default.createFile(atPath: args[1], contents: nil)
    let fh = try FileHandle(forWritingTo: URL(fileURLWithPath: args[1]))
    for i in 0..<min(count, timing.frameCount) {
        try fh.write(contentsOf: ref.nv12(frame: i, dither: dither))
    }
    try fh.close()
    let (w, h) = p.export.resolution.size
    print("Wrote \(count) frames of \(w)x\(h) nv12 at \(p.export.fps) fps")

case "gpu":
    for d in MTLCopyAllDevices() {
        print("\(d.name)\(d.isLowPower ? " (low power)" : "")\(d.isHeadless ? " (headless)" : "")")
    }
    print("Using: \(GPU.preferredDevice()?.name ?? "none")")

case "presets":
    let height = Int(option("--height") ?? "270") ?? 270
    guard args.count == 1 else { fail(usage) }
    let out = URL(fileURLWithPath: args[0])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let r = makeRenderer()
    var allPass = true
    for preset in Presets.builtIn {
        let p = preset.project
        let plan = p.loopPlan()
        let w = height * 16 / 9
        try writePNG(r.renderPixels(p, phase: 0.3, plan: plan, width: w, height: height), width: w, height: height,
                     to: out.appending(path: "\(preset.id).png"))
        let problems = Limits.problems(in: p)
        let c = ComfortCheck.run(renderer: r, project: p, plan: plan)
        allPass = allPass && problems.isEmpty && c.passes
        print(String(format: "%-20@ %5.1fs  brightest %.3f%@%@", preset.id as NSString, plan.duration, c.brightestMean,
                     c.passes ? "" : "  COMFORT FAIL", problems.isEmpty ? "" : "  LIMITS: " + problems.map(\.description).joined(separator: "; ")))
    }
    exit(allPass ? 0 : 2)

case "randomise":
    let strength = RandomStrength(rawValue: option("--strength") ?? "subtle") ?? .subtle
    let seed = UInt32(option("--seed") ?? "1") ?? 1
    let count = Int(option("--count") ?? "6") ?? 6
    guard args.count == 2 else { fail(usage) }
    let p = loadProject(args[0])
    let out = URL(fileURLWithPath: args[1])
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let r = makeRenderer()
    let start = Date()
    let found = SafeRandomiser.variations(of: p, count: count, strength: strength, seed: seed, renderer: r)
    for (i, v) in found.enumerated() {
        try writePNG(r.renderPixels(v.project, phase: 0.3, plan: v.project.loopPlan(), width: 480, height: 270),
                     width: 480, height: 270, to: out.appending(path: "\(i)-seed\(v.seed).png"))
        try ProjectFile.save(v.project, to: out.appending(path: "\(i)-seed\(v.seed).json"))
        print(String(format: "%d seed %u: brightest %.3f", i, v.seed, v.comfort.brightestMean))
    }
    print(String(format: "%d of %d found in %.1fs", found.count, count, Date().timeIntervalSince(start)))

case "still":
    let phase = Double(option("--phase") ?? "0") ?? 0
    let height = Int(option("--height") ?? "1080") ?? 1080
    guard args.count == 2 else { fail(usage) }
    let p = loadProject(args[0])
    let width = height * 16 / 9
    let r = makeRenderer()
    let px = r.renderPixels(p, phase: phase, plan: p.loopPlan(), width: width, height: height)
    try writePNG(px, width: width, height: height, to: URL(fileURLWithPath: args[1]))
    print("Wrote \(args[1]) (\(width)×\(height), phase \(phase)) on \(r.device.name)")

case "check":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    overrides(&p)
    let r = makeRenderer(.float)
    let plan = p.loopPlan()
    print(describe(plan, p))
    var allPass = true
    for (i, layer) in p.layers.enumerated() where layer.isVisible {
        var solo = p
        solo.layers = [layer]
        solo.layers[0].opacity = 1
        solo.layers[0].blendMode = BlendMode.normal
        let res = LoopCheck.run(renderer: r, project: solo, plan: plan)
        allPass = allPass && res.passes
        print("  \(i) \(layer.name) [\(layer.content.typeName)]: \(res)")
    }
    let res = LoopCheck.run(renderer: r, project: p, plan: plan)
    allPass = allPass && res.passes
    print("  whole project: \(res)")
    exit(allPass ? 0 : 2)

case "motion":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    overrides(&p)
    let r = makeRenderer()
    let plan = p.loopPlan()
    print(describe(plan, p))
    let start = Date()
    for (i, layer) in p.layers.enumerated() where layer.isVisible {
        let res = MotionMeasure.run(renderer: r, project: MotionMeasure.solo(p, layer: i), plan: plan)
        print("  \(i) \(layer.name) [\(layer.content.typeName)]: \(res.summary)")
    }
    print("  whole project: \(MotionMeasure.run(renderer: r, project: p, plan: plan).summary)")
    print(String(format: "(%.1fs)", Date().timeIntervalSince(start)))

case "limits":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    overrides(&p)
    let problems = Limits.problems(in: p)
    for pr in problems { print("  limit: \(pr)") }
    let start = Date()
    let res = ComfortCheck.run(renderer: makeRenderer(), project: p, plan: p.loopPlan())
    print(String(format: "Comfort: %@ (%.1fs)", res.description, Date().timeIntervalSince(start)))
    for pr in res.problems { print("  \(pr)") }
    exit(problems.isEmpty && res.passes ? 0 : 2)

case "export":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    var options = ExportOptions()
    options.overwrite = flag("--force")
    options.dither = ditherOption()
    let psnr = flag("--psnr")
    if let k = option("--keyframes") { options.keyframeInterval = k == "none" ? nil : Double(k) }
    overrides(&p)
    guard args.count == 2 else { fail(usage) }
    let url = URL(fileURLWithPath: args[1])
    let r = makeRenderer()
    let exporter = try Exporter(renderer: r)
    var lastPrint = Date.distantPast
    print("Exporting on \(r.device.name), \(p.export.resolution.label)\(p.export.fps), \(p.export.bitrate / 1000) kbps, keyframes every \(options.keyframeInterval.map { "\($0)s" } ?? "loop")")
    do {
        let result = try exporter.export(p, to: url, options: options) { f in
            if Date().timeIntervalSince(lastPrint) > 1 { print(String(format: "  %3.0f%%", f * 100)); lastPrint = Date() }
            return true
        }
        print(String(format: "Done in %.1fs (%.1f× real time) with %@", result.seconds, result.timing.duration / result.seconds, result.encoderID))
    } catch { fail("\(error)") }
    let report = try ExportVerifier.verify(url: url, project: p, renderer: r, compareToRender: psnr, dither: options.dither)
    print(report.summary)
    exit(report.sizeAndTimingOK && report.joinOK ? 0 : 2)

case "verify":
    let overrides = exportOverrides()
    let psnr = flag("--psnr")
    let dither = ditherOption()
    guard args.count == 2 else { fail(usage) }
    var p = loadProject(args[0])
    overrides(&p)
    let report = try ExportVerifier.verify(url: URL(fileURLWithPath: args[1]), project: p, renderer: psnr ? makeRenderer() : nil, compareToRender: psnr, dither: dither)
    print(report.summary)
    exit(report.sizeAndTimingOK && report.joinOK ? 0 : 2)

default:
    fail(usage)
}
