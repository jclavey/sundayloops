import AVFoundation
import CoreVideo
import Foundation
import LoopCore
import LoopRender
import Metal
import VideoToolbox

public enum ExportError: Error, CustomStringConvertible {
    case fileExists(URL)
    case writer(String)
    case cancelled

    public var description: String {
        switch self {
        case .fileExists(let u): "\(u.lastPathComponent) already exists"
        case .writer(let s): s
        case .cancelled: "Export cancelled"
        }
    }
}

public struct ExportOptions: Sendable {
    /// Seconds between keyframes. `nil` puts a keyframe only on frame 0.
    public var keyframeInterval: Double? = 2
    public var dither = Dither()
    /// Replace an existing file. Off by default: never overwrite silently.
    public var overwrite = false
    /// Seconds of the loop's end encoded before frame 0 and then dropped, so
    /// the encoder's rate control has settled by frame 0. Without this, the
    /// first frames are visibly softer and the loop point pulses. Frame 0 is
    /// an IDR keyframe, so nothing kept refers to the dropped frames.
    public var primerSeconds = 1.0

    public init() {}
}

/// Dither applied when converting to 8-bit.
///
/// Milestone 1 found that Apple's hardware H.264 encoder (and x264 at the
/// same bitrate) removes fine per-pixel dither, so dark gradients band. Smooth
/// grain about 3 pixels across, the same on every frame, survives encoding and
/// hides the bands; being static, it costs bits only in keyframes and can't
/// change at the loop point.
public struct Dither: Sendable {
    /// Amplitude in 8-bit codes. 0 turns dither off.
    public var amplitude = 1.0
    /// Grain size in pixels. 1 is per-pixel noise.
    public var grain = 3.0
    /// Same pattern on every frame. If false, it's seeded by frame number.
    public var isStatic = true

    public init() {}
    public static let off: Dither = { var d = Dither(); d.amplitude = 0; return d }()

    func seed(frame: Int) -> Int { isStatic ? 0 : frame }
}

public struct ExportResult: Sendable {
    public var url: URL
    public var timing: LoopTiming
    public var bitrate: Int
    public var seconds: Double
    public var encoderID: String
}

/// Encoded frames, in order, from the encoder's thread to the writer.
final class SampleQueue: @unchecked Sendable {
    private var samples: [CMSampleBuffer] = []
    private let lock = NSLock()
    private(set) var error: OSStatus?
    private var popped = 0
    var taken: Int { lock.withLock { popped } }

    func push(_ s: CMSampleBuffer?, status: OSStatus) {
        lock.withLock {
            if status != noErr { error = status }
            // Negative timestamps are primer frames: drop them.
            if let s, CMSampleBufferGetPresentationTimeStamp(s).value >= 0 { samples.append(s) }
        }
    }
    func peek() -> CMSampleBuffer? { lock.withLock { samples.first } }
    func pop() { lock.withLock { samples.removeFirst(); popped += 1 } }
}

/// Renders a project and encodes it as H.264 mp4 with Apple's hardware encoder.
///
/// Pipeline: render in 16-bit float -> dither and convert to 8-bit 4:2:0
/// video-range Rec. 709 in a shader, straight into the encoder's pixel buffer
/// -> hardware H.264 -> mp4.
public final class Exporter {
    let renderer: Renderer
    private var textureCache: CVMetalTextureCache?

    public init(renderer: Renderer) throws {
        self.renderer = renderer
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, renderer.device, nil, &cache)
        guard let cache else { throw ExportError.writer("Couldn't create texture cache") }
        textureCache = cache
    }

    /// Encoder properties for VideoToolbox.
    static func encoderProperties(_ s: ExportSettings, timing: LoopTiming, options: ExportOptions) -> [CFString: Any] {
        let keyframeFrames = options.keyframeInterval.map { max(1, Int(($0 * Double(timing.fps)).rounded())) } ?? timing.frameCount
        let p: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_H264EntropyMode: kVTH264EntropyMode_CABAC,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: timing.fps,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: keyframeFrames,
            kVTCompressionPropertyKey_AverageBitRate: s.bitrate,
            // Peak limit: no more than 1.5x the average over any one second.
            kVTCompressionPropertyKey_DataRateLimits: [Int(Double(s.bitrate) * 1.5 / 8), 1] as CFArray,
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        return p
    }

    /// Exports synchronously; call from a background thread.
    /// `progress` gets the fraction done; return `false` from it to cancel.
    @discardableResult
    public func export(
        _ project: Project, to url: URL, options: ExportOptions = ExportOptions(),
        progress: (Double) -> Bool = { _ in true }
    ) throws -> ExportResult {
        let start = Date()
        let settings = project.export
        let timing = LoopTiming(duration: project.duration, fps: settings.fps)
        let (w, h) = settings.resolution.size

        if FileManager.default.fileExists(atPath: url.path) {
            guard options.overwrite else { throw ExportError.fileExists(url) }
            try FileManager.default.removeItem(at: url)
        }

        // Encoder: Apple's hardware H.264, required.
        var sessionOut: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264,
            encoderSpecification: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary,
            imageBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: w,
                kCVPixelBufferHeightKey: h,
                kCVPixelBufferMetalCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ] as CFDictionary,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &sessionOut)
        guard status == noErr, let session = sessionOut else {
            throw ExportError.writer("The hardware H.264 encoder isn't available (\(status))")
        }
        defer { VTCompressionSessionInvalidate(session) }
        for (key, value) in Self.encoderProperties(settings, timing: timing, options: options) {
            let st = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
            guard st == noErr else { throw ExportError.writer("Encoder rejected \(key) (\(st))") }
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
        encoderID = Self.stringProperty(session, kVTCompressionPropertyKey_EncoderID)

        // Encoded samples are collected here and written in order.
        let queue = SampleQueue()
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieTimeScale = LoopTiming.timescale
        var input: AVAssetWriterInput?

        func drain(waitForAll count: Int? = nil) throws {
            while true {
                guard let sample = queue.peek() else {
                    if let count, queue.taken < count {
                        if let e = queue.error { throw ExportError.writer("Encoder error \(e)") }
                        usleep(500); continue
                    }
                    return
                }
                if input == nil {
                    // The first sample gives the format; start writing then.
                    let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil,
                                               sourceFormatHint: CMSampleBufferGetFormatDescription(sample))
                    i.expectsMediaDataInRealTime = false
                    i.mediaTimeScale = LoopTiming.timescale
                    guard writer.canAdd(i) else { throw ExportError.writer("Can't add video input") }
                    writer.add(i)
                    guard writer.startWriting() else {
                        throw ExportError.writer(writer.error?.localizedDescription ?? "Couldn't start writing")
                    }
                    writer.startSession(atSourceTime: .zero)
                    input = i
                }
                guard let input else { return }
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw ExportError.writer(writer.error?.localizedDescription ?? "Writer failed") }
                    usleep(500)
                }
                guard input.append(sample) else {
                    throw ExportError.writer(writer.error?.localizedDescription ?? "Couldn't write a frame")
                }
                queue.pop()
            }
        }

        // Primer frames have negative indices and timestamps; the queue drops them.
        let primer = min(timing.frameCount, Int((options.primerSeconds * Double(timing.fps)).rounded()))

        struct Pending { var cb: MTLCommandBuffer; var buffer: CVPixelBuffer; var textures: [CVMetalTexture]; var index: Int }
        var pending: Pending?

        func encode(_ p: Pending) throws {
            p.cb.waitUntilCompleted()
            if let e = p.cb.error { throw ExportError.writer("GPU error: \(e.localizedDescription)") }
            let pts = CMTime(value: Int64(p.index) * timing.ticksPerFrame, timescale: LoopTiming.timescale)
            let dur = CMTime(value: timing.ticksPerFrame, timescale: LoopTiming.timescale)
            let props: CFDictionary? = p.index == 0 ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
            let st = VTCompressionSessionEncodeFrame(
                session, imageBuffer: p.buffer, presentationTimeStamp: pts, duration: dur,
                frameProperties: props, infoFlagsOut: nil
            ) { status, _, sample in
                queue.push(sample, status: status)
            }
            guard st == noErr else { throw ExportError.writer("Couldn't encode frame \(p.index) (\(st))") }
            try drain()
        }

        do {
            guard let pool = VTCompressionSessionGetPixelBufferPool(session) else { throw ExportError.writer("No pixel buffer pool") }
            for i in -primer..<timing.frameCount {
                if !progress(Double(i + primer) / Double(timing.frameCount + primer)) { throw ExportError.cancelled }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let pb else { throw ExportError.writer("Couldn't get a pixel buffer") }
                Self.tagRec709(pb)
                let (luma, chroma, refs) = try planeTextures(pb)

                guard let cb = renderer.queue.makeCommandBuffer() else { throw ExportError.writer("No command buffer") }
                let wrapped = (i + timing.frameCount) % timing.frameCount
                let composite = renderer.encode(project, phase: timing.phase(ofFrame: wrapped), duration: timing.duration,
                                                width: w, height: h, into: cb)
                renderer.encodeYUV(source: composite, luma: luma, chroma: chroma, frameIndex: options.dither.seed(frame: wrapped),
                                   dither: options.dither.amplitude, grain: options.dither.grain, into: cb)
                cb.commit()
                // Keep one frame in flight: encode the previous one while this renders.
                if let p = pending { try encode(p) }
                pending = Pending(cb: cb, buffer: pb, textures: refs, index: i)
            }
            if let p = pending { try encode(p) }
            pending = nil
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            try drain(waitForAll: timing.frameCount)
        } catch {
            pending?.cb.waitUntilCompleted()
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        input?.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw ExportError.writer(writer.error?.localizedDescription ?? "Writing failed")
        }
        _ = progress(1)
        return ExportResult(url: url, timing: timing, bitrate: settings.bitrate, seconds: Date().timeIntervalSince(start),
                            encoderID: encoderID ?? "unknown")
    }

    /// The VideoToolbox encoder used by the last export.
    public private(set) var encoderID: String?

    static func stringProperty(_ session: VTCompressionSession, _ key: CFString) -> String? {
        var v: CFTypeRef?
        _ = withUnsafeMutablePointer(to: &v) { VTSessionCopyProperty(session, key: key, allocator: nil, valueOut: $0) }
        return v as? String
    }

    func planeTextures(_ pb: CVPixelBuffer) throws -> (MTLTexture, MTLTexture, [CVMetalTexture]) {
        guard let cache = textureCache else { throw ExportError.writer("No texture cache") }
        func plane(_ i: Int, _ format: MTLPixelFormat) throws -> CVMetalTexture {
            var t: CVMetalTexture?
            let w = CVPixelBufferGetWidthOfPlane(pb, i), h = CVPixelBufferGetHeightOfPlane(pb, i)
            let r = CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, format, w, h, i, &t)
            guard r == kCVReturnSuccess, let t else { throw ExportError.writer("Couldn't map plane \(i) (\(r))") }
            return t
        }
        let y = try plane(0, .r8Unorm), c = try plane(1, .rg8Unorm)
        guard let yt = CVMetalTextureGetTexture(y), let ct = CVMetalTextureGetTexture(c) else {
            throw ExportError.writer("Couldn't get plane textures")
        }
        return (yt, ct, [y, c])
    }

    static func tagRec709(_ pb: CVPixelBuffer) {
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}
