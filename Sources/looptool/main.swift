import Foundation
import ImageIO
import Metal
import LoopCore
import LoopExport
import LoopRender
import UniformTypeIdentifiers

// Command-line render and loop check, for testing.

let usage = """
usage:
  looptool sample <project.json>                     write the milestone sample project
  looptool still <project.json> <out.png> [--phase P] [--height H]
  looptool check <project.json> [--fps F]            loop and continuity checks, per layer
  looptool export <project.json> <out.mp4> [options] export, then verify
      --fps F  --res 1080|900|720|540  --quality standard|high|maximum
      --duration S  --keyframes SECONDS|none  --force  --psnr  [dither options]
  looptool verify <project.json> <file.mp4> [--psnr] [dither options]
  looptool bench <project.json> [--height H]         GPU time per frame
  looptool banding <project.json> <file.mp4|-> [--frames 0,45] [--blur R] [dither options]
                                                     low-frequency error vs ideal ("-": before encoding)
  looptool raw <project.json> <out.yuv> [--count N] [dither options]   NV12 frames, to compare encoders
  looptool gpu                                       show the GPUs and which one is used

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

func loadProject(_ path: String?) -> Project {
    guard let path else { fail(usage) }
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
        if let d = duration, let v = Double(d) { p.duration = v }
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
    do { return try Renderer(workingFormat: format == .half ? .rgba16Float : .rgba32Float) } catch { fail("\(error)") }
}
enum MTLPixelFormatName { case half, float }

func writePNG(_ pixels: [SIMD4<Float>], width: Int, height: Int, to url: URL) throws {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for (i, p) in pixels.enumerated() {
        bytes[i * 4] = UInt8((min(max(p.x, 0), 1) * 255).rounded())
        bytes[i * 4 + 1] = UInt8((min(max(p.y, 0), 1) * 255).rounded())
        bytes[i * 4 + 2] = UInt8((min(max(p.z, 0), 1) * 255).rounded())
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw ExportError.writer("Can't write \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw ExportError.writer("Can't write \(url.path)") }
}

guard let command = args.first else { fail(usage) }
args.removeFirst()

switch command {
case "sample":
    guard let out = args.first else { fail(usage) }
    try Project.milestoneSample().jsonData().write(to: URL(fileURLWithPath: out))
    print("Wrote \(out)")

case "bench":
    let height = Int(option("--height") ?? "1080") ?? 1080
    let p = loadProject(args.first)
    let r = makeRenderer()
    let width = height * 16 / 9
    var gpuTimes: [Double] = []
    for i in 0..<60 {
        let cb = r.queue.makeCommandBuffer()!
        r.encode(p, phase: Double(i) / 60, duration: p.duration, width: width, height: height, into: cb)
        cb.commit()
        cb.waitUntilCompleted()
        if i >= 5 { gpuTimes.append((cb.gpuEndTime - cb.gpuStartTime) * 1000) }
    }
    gpuTimes.sort()
    print(String(format: "%d×%d on %@: median %.2f ms/frame, worst %.2f ms", width, height, r.device.name,
                 gpuTimes[gpuTimes.count / 2], gpuTimes.last!))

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
    let timing = LoopTiming(duration: p.duration, fps: p.export.fps)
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

case "still":
    let phase = Double(option("--phase") ?? "0") ?? 0
    let height = Int(option("--height") ?? "1080") ?? 1080
    guard args.count == 2 else { fail(usage) }
    let p = loadProject(args[0])
    let width = height * 16 / 9
    let r = makeRenderer()
    let px = r.renderPixels(p, phase: phase, duration: LoopTiming(duration: p.duration, fps: p.export.fps).duration, width: width, height: height)
    try writePNG(px, width: width, height: height, to: URL(fileURLWithPath: args[1]))
    print("Wrote \(args[1]) (\(width)×\(height), phase \(phase)) on \(r.device.name)")

case "check":
    let overrides = exportOverrides()
    var p = loadProject(args.first)
    overrides(&p)
    let r = makeRenderer(.float)
    let timing = LoopTiming(duration: p.duration, fps: p.export.fps)
    print("Loop: \(timing.frameCount) frames at \(timing.fps) fps = \(String(format: "%.3f", timing.duration))s")
    var allPass = true
    for (i, layer) in p.layers.enumerated() where layer.isVisible {
        var solo = p
        solo.layers = [layer]
        solo.layers[0].opacity = 1
        solo.layers[0].blendMode = BlendMode.normal
        let res = LoopCheck.run(renderer: r, project: solo, timing: timing)
        allPass = allPass && res.passes
        print("  \(i) \(layer.name) [\(layer.content.typeName)]: \(res)")
    }
    let res = LoopCheck.run(renderer: r, project: p, timing: timing)
    allPass = allPass && res.passes
    print("  whole project: \(res)")
    exit(allPass ? 0 : 2)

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
    let report = try ExportVerifier.verify(url: URL(fileURLWithPath: args[1]), project: p, compareToRender: psnr, dither: dither)
    print(report.summary)
    exit(report.sizeAndTimingOK && report.joinOK ? 0 : 2)

default:
    fail(usage)
}
