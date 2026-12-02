import Accelerate
import AVFoundation
import CoreVideo
import Foundation
import LoopCore
import LoopRender
import Metal

/// Checks an exported file: size, frame count, timing and the join.
public struct ExportReport: Sendable {
    public var width = 0
    public var height = 0
    public var frameCount = 0
    public var expectedFrames = 0
    public var timingOK = false
    public var durationSeconds = 0.0
    public var fileBytes = 0
    public var keyframes: [Int] = []
    public var frameBytes: [Int] = []
    /// Luma PSNR of each decoded frame against a fresh render (only with `compareToRender`).
    public var psnr: [Double] = []
    /// Mean absolute luma change (in 8-bit codes) from each decoded frame to the next; the last wraps to frame 0.
    public var steps: [Double] = []

    public var joinStep: Double { steps.last ?? 0 }
    public var typicalStep: Double {
        let n = steps.count
        guard n >= 6 else { return 0 }
        let s = [steps[n - 4], steps[n - 3], steps[n - 2], steps[0], steps[1], steps[2]].sorted()
        return (s[2] + s[3]) / 2
    }
    public var joinRatio: Double { typicalStep > 0 ? joinStep / typicalStep : 1 }

    /// Median step into a keyframe other than frame 0. A keyframe resets the
    /// coding error, so it always steps a little; the join is a keyframe too,
    /// so it's compared against these as well as its neighbours.
    public var keyframeStep: Double? {
        let s = keyframes.filter { $0 > 0 }.map { steps[$0 - 1] }.sorted()
        return s.isEmpty ? nil : s[s.count / 2]
    }

    public var sizeAndTimingOK: Bool { frameCount == expectedFrames && timingOK }
    /// The join passes if its step is in line with its neighbours, or no
    /// bigger than the step into the clip's other keyframes (frame 0 is
    /// always a keyframe). With no other keyframes, a keyframe allowance of
    /// half a code is used.
    public var joinOK: Bool {
        if typicalStep < 0.05 ? joinStep < 0.1 : (0.7...1.4).contains(joinRatio) { return true }
        if joinStep < typicalStep * 0.7 { return false }  // a pause at the join
        return joinStep <= (keyframeStep.map { $0 * 1.3 } ?? typicalStep + 0.5)
    }

    public var summary: String {
        var lines: [String] = []
        lines.append("Size: \(width)×\(height), \(String(format: "%.1f", Double(fileBytes) / 1_000_000)) MB, "
            + String(format: "%.2f", durationSeconds) + "s")
        lines.append("Frames: \(frameCount) of \(expectedFrames) expected, timing \(timingOK ? "even" : "UNEVEN")")
        lines.append("Keyframes at: \(keyframes.prefix(12).map(String.init).joined(separator: ", "))\(keyframes.count > 12 ? "…" : "")")
        lines.append(String(format: "Join: step %.3f vs neighbours %.3f (ratio %.2f)%@: %@", joinStep, typicalStep, joinRatio,
                            keyframeStep.map { String(format: ", vs other keyframes %.3f", $0) } ?? "", joinOK ? "ok" : "JUMP"))
        if !psnr.isEmpty {
            let n = psnr.count
            let mean = psnr.reduce(0, +) / Double(n)
            let kf = keyframes.map { psnr[$0] }
            let nonKf = psnr.enumerated().filter { !keyframes.contains($0.offset) }.map(\.element)
            lines.append(String(format: "Luma PSNR: mean %.2f dB, min %.2f, max %.2f", mean, psnr.min()!, psnr.max()!))
            lines.append(String(format: "  keyframes mean %.2f dB, other frames mean %.2f dB",
                                kf.reduce(0, +) / Double(max(kf.count, 1)), nonKf.reduce(0, +) / Double(max(nonKf.count, 1))))
            let around = (max(0, n - 4)..<n).map { ("\($0 - n)", psnr[$0]) } + (0..<min(4, n)).map { ("\($0)", psnr[$0]) }
            lines.append("  around the join: " + around.map { String(format: "%@: %.2f", $0.0, $0.1) }.joined(separator: ", "))
            lines.append(String(format: "  pulse at join (frame 0 minus last frame): %+.2f dB", pulse))
        }
        return lines.joined(separator: "\n")
    }

    public var pulse: Double { psnr.count > 1 ? psnr[0] - psnr[psnr.count - 1] : 0 }
}

public enum ExportVerifier {
    public static func verify(
        url: URL, project: Project, renderer: Renderer? = nil, compareToRender: Bool = false, dither: Dither = Dither()
    ) throws -> ExportReport {
        let timing = LoopTiming(duration: project.duration, fps: project.export.fps)
        var report = ExportReport()
        report.expectedFrames = timing.frameCount
        report.fileBytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0

        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var track: AVAssetTrack?
        nonisolated(unsafe) var loadError: Error?
        Task {
            do { track = try await asset.loadTracks(withMediaType: .video).first } catch { loadError = error }
            sem.signal()
        }
        sem.wait()
        if let loadError { throw loadError }
        guard let track else { throw ExportError.writer("No video track") }

        // Pass 1: compressed samples for timing, keyframes and sizes.
        let reader1 = try AVAssetReader(asset: asset)
        let raw = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader1.add(raw)
        reader1.startReading()
        var times: [CMTime] = []
        while let s = raw.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(s) > 0 else { continue }
            times.append(CMSampleBufferGetPresentationTimeStamp(s))
            report.frameBytes.append(CMSampleBufferGetTotalSampleSize(s))
            let attachments = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[CFString: Any]]
            let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
            if !notSync { report.keyframes.append(times.count - 1) }
        }
        report.frameCount = times.count
        let tick = CMTime(value: timing.ticksPerFrame, timescale: LoopTiming.timescale)
        report.timingOK = times.enumerated().allSatisfy { i, t in
            CMTimeCompare(t, CMTimeMultiply(tick, multiplier: Int32(i))) == 0
        }
        report.durationSeconds = Double(times.count) / Double(timing.fps)

        // Pass 2: decoded luma for the join and, optionally, quality.
        let reader2 = try AVAssetReader(asset: asset)
        let decoded = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader2.add(decoded)
        reader2.startReading()

        let reference = compareToRender ? try ReferenceRenderer(renderer: renderer ?? Renderer(), project: project, timing: timing) : nil
        var first: [UInt8]?
        var previous: [UInt8]?
        var index = 0
        while let s = decoded.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            let luma = Luma.read(pb)
            report.width = CVPixelBufferGetWidth(pb)
            report.height = CVPixelBufferGetHeight(pb)
            if let previous { report.steps.append(Luma.meanAbsDiff(previous, luma)) }
            if first == nil { first = luma }
            if let reference {
                report.psnr.append(Luma.psnr(luma, try reference.luma(frame: index, dither: dither)))
            }
            previous = luma
            index += 1
        }
        if let previous, let first { report.steps.append(Luma.meanAbsDiff(previous, first)) }
        if reader2.status == .failed { throw reader2.error ?? ExportError.writer("Decoding failed") }
        return report
    }
}

/// Renders frames through the export pipeline into CPU-readable buffers.
public final class ReferenceRenderer {
    let renderer: Renderer
    let exporter: Exporter
    let project: Project
    let timing: LoopTiming
    let pool: CVPixelBufferPool

    public init(renderer: Renderer, project: Project, timing: LoopTiming) throws {
        self.renderer = renderer
        self.project = project
        self.timing = timing
        exporter = try Exporter(renderer: renderer)
        let (w, h) = project.export.resolution.size
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ] as CFDictionary, &pool)
        guard let pool else { throw ExportError.writer("No reference pool") }
        self.pool = pool
    }

    func luma(frame i: Int, dither: Dither) throws -> [UInt8] {
        Luma.read(try render(frame: i, dither: dither))
    }

    /// Both planes, tightly packed (NV12).
    public func nv12(frame i: Int, dither: Dither) throws -> Data {
        let pb = try render(frame: i, dither: dither)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        var d = Data()
        for plane in 0..<2 {
            let rowBytes = CVPixelBufferGetWidthOfPlane(pb, plane) * (plane == 0 ? 1 : 2)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
            let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane)!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<CVPixelBufferGetHeightOfPlane(pb, plane) { d.append(base + row * stride, count: rowBytes) }
        }
        return d
    }

    func render(frame i: Int, dither: Dither) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pb else { throw ExportError.writer("No reference buffer") }
        let (y, c, refs) = try exporter.planeTextures(pb)
        let (w, h) = project.export.resolution.size
        let cb = renderer.queue.makeCommandBuffer()!
        let tex = renderer.encode(project, phase: timing.phase(ofFrame: i), duration: timing.duration, width: w, height: h, into: cb)
        renderer.encodeYUV(source: tex, luma: y, chroma: c, frameIndex: dither.seed(frame: i), dither: dither.amplitude, grain: dither.grain, into: cb)
        cb.commit()
        cb.waitUntilCompleted()
        withExtendedLifetime(refs) {}
        return pb
    }
}

public enum Luma {
    public static func read(_ pb: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { o in
            for row in 0..<h { (o.baseAddress! + row * w).update(from: base + row * stride, count: w) }
        }
        return out
    }

    /// Mean absolute difference, in 8-bit codes.
    public static func meanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let d = difference(a, b)
        return Double(vDSP.mean(vDSP.absolute(d)))
    }

    /// PSNR over the video range (219 codes of luma).
    public static func psnr(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let mse = Double(vDSP.meanSquare(difference(a, b)))
        return mse == 0 ? 99 : 10 * log10(219.0 * 219.0 / mse)
    }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> [Float] {
        let n = min(a.count, b.count)
        let fa = vDSP.integerToFloatingPoint(a[0..<n], floatingPointType: Float.self)
        let fb = vDSP.integerToFloatingPoint(b[0..<n], floatingPointType: Float.self)
        return vDSP.subtract(fa, fb)
    }
}

/// Measures banding: decoded luma against the ideal (unquantised) luma, after
/// a box blur that averages away dither noise. What's left is low-frequency
/// error such as contour steps. Result is RMS error in 8-bit codes.
public enum BandingMeter {
    public static func measure(url: URL?, project: Project, frame: Int, renderer: Renderer, blurRadius: Int = 6, dither: Dither = Dither()) throws -> (blurredRMS: Double, rawRMS: Double, mean: Double) {
        guard let url else {
            // Baseline: the dithered frame before encoding.
            let timing = LoopTiming(duration: project.duration, fps: project.export.fps)
            let ref = try ReferenceRenderer(renderer: renderer, project: project, timing: timing)
            let (w, h) = project.export.resolution.size
            return try compare(luma: ref.luma(frame: frame, dither: dither), w: w, h: h, project: project, frame: frame, renderer: renderer, blurRadius: blurRadius)
        }
        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var track: AVAssetTrack?
        Task { track = try? await asset.loadTracks(withMediaType: .video).first; sem.signal() }
        sem.wait()
        guard let track else { throw ExportError.writer("No video track") }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(out)
        reader.startReading()
        var luma: [UInt8]?
        var w = 0, h = 0, i = 0
        while let s = out.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
            if i == frame { luma = Luma.read(pb); w = CVPixelBufferGetWidth(pb); h = CVPixelBufferGetHeight(pb); break }
            i += 1
        }
        reader.cancelReading()
        guard let luma else { throw ExportError.writer("Frame \(frame) not found") }
        return compare(luma: luma, w: w, h: h, project: project, frame: frame, renderer: renderer, blurRadius: blurRadius)
    }

    static func compare(luma: [UInt8], w: Int, h: Int, project: Project, frame: Int, renderer: Renderer, blurRadius: Int) -> (blurredRMS: Double, rawRMS: Double, mean: Double) {
        let timing = LoopTiming(duration: project.duration, fps: project.export.fps)
        let px = renderer.renderPixels(project, phase: timing.phase(ofFrame: frame), duration: timing.duration, width: w, height: h)
        let ideal = px.map { p -> Double in
            let rgb = SIMD3<Double>(Double(min(max(p.x, 0), 1)), Double(min(max(p.y, 0), 1)), Double(min(max(p.z, 0), 1)))
            return 16 + 219 * (0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z)
        }
        var err = zip(luma, ideal).map { Double($0) - $1 }
        let mean = err.reduce(0, +) / Double(err.count)
        err = err.map { $0 - mean }
        let raw = (err.reduce(0) { $0 + $1 * $1 } / Double(err.count)).squareRoot()
        let blurred = boxBlur(err, w: w, h: h, r: blurRadius)
        // Ignore the border, where the blur is partial.
        var sum = 0.0, n = 0
        for y in blurRadius..<(h - blurRadius) { for x in blurRadius..<(w - blurRadius) { let e = blurred[y * w + x]; sum += e * e; n += 1 } }
        return ((sum / Double(n)).squareRoot(), raw, mean)
    }

    static func boxBlur(_ v: [Double], w: Int, h: Int, r: Int) -> [Double] {
        var tmp = [Double](repeating: 0, count: v.count), out = tmp
        let k = Double(2 * r + 1)
        for y in 0..<h {
            var acc = 0.0
            for x in -r...r { acc += v[y * w + min(max(x, 0), w - 1)] }
            for x in 0..<w {
                tmp[y * w + x] = acc / k
                acc += v[y * w + min(x + r + 1, w - 1)] - v[y * w + max(x - r, 0)]
            }
        }
        for x in 0..<w {
            var acc = 0.0
            for y in -r...r { acc += tmp[min(max(y, 0), h - 1) * w + x] }
            for y in 0..<h {
                out[y * w + x] = acc / k
                acc += tmp[min(y + r + 1, h - 1) * w + x] - tmp[max(y - r, 0) * w + x]
            }
        }
        return out
    }
}
