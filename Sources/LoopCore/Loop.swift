import Foundation

/// Loop timing. Every frame is a pure function of the project and a phase
/// from 0 to 1; frame `i` of `frameCount` renders phase `i / frameCount`.
/// Frame `frameCount` is never encoded: it would duplicate frame 0.
public struct LoopTiming: Equatable, Sendable {
    public let fps: Int
    public let frameCount: Int

    public init(fps: Int, frameCount: Int) {
        precondition(fps > 0 && frameCount > 0)
        self.fps = fps
        self.frameCount = frameCount
    }

    /// Whole frames nearest the requested duration (at least one frame).
    public init(duration: Double, fps: Int) {
        self.init(fps: fps, frameCount: max(1, Int((duration * Double(fps)).rounded())))
    }

    public var duration: Double { Double(frameCount) / Double(fps) }

    public func phase(ofFrame i: Int) -> Double { Double(i) / Double(frameCount) }

    /// Movie timescale. 600 divides exactly by every offered frame rate.
    public static let timescale: Int32 = 600

    public var ticksPerFrame: Int64 {
        precondition(600 % fps == 0, "Frame rate \(fps) does not divide 600")
        return Int64(600 / fps)
    }
}

public enum Wander {
    /// Radius of the circle traced through the two extra noise dimensions.
    /// Its circumference equals speed × duration, so apparent speed doesn't
    /// depend on the loop length.
    public static func radius(speed: Double, duration: Double) -> Double {
        speed * duration / (2 * .pi)
    }
}
