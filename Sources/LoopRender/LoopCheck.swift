import Foundation
import LoopCore
import simd

/// Loop and continuity checks on rendered frames (before encoding).
///
/// - Loop: phase 1, rendered without wrapping, must match phase 0.
/// - Continuity: the step from the last frame to frame 0 must be in line
///   with neighbouring steps, over one and two frames. This catches jumps in
///   speed and direction as well as position.
public struct LoopCheck {
    public struct Result: CustomStringConvertible {
        /// Largest per-channel difference between phase 1 and phase 0.
        public var seamError: Float
        /// Mean absolute difference across the join (last frame to frame 0).
        public var joinStep: Double
        /// Median of the neighbouring one-frame steps.
        public var typicalStep: Double
        /// Two-frame step across the join, over its neighbours' median.
        public var twoFrameRatio: Double

        public var stepRatio: Double { typicalStep > 0 ? joinStep / typicalStep : 1 }
        public var isStill: Bool { typicalStep < 1e-6 }

        public static let seamTolerance: Float = 1e-3
        public static let ratioRange = 0.75...1.33

        public var loopPasses: Bool { seamError <= Self.seamTolerance }
        public var continuityPasses: Bool {
            if isStill { return joinStep < 1e-5 }
            return Self.ratioRange.contains(stepRatio) && Self.ratioRange.contains(twoFrameRatio)
        }
        public var passes: Bool { loopPasses && continuityPasses }

        public var description: String {
            String(format: "seam error %.2e, join step %.3e, typical %.3e, ratio %.3f, two-frame ratio %.3f: %@",
                   seamError, joinStep, typicalStep, stepRatio, twoFrameRatio, passes ? "pass" : "FAIL")
        }
    }

    public static func run(renderer: Renderer, project: Project, timing: LoopTiming, width: Int = 192, height: Int = 108) -> Result {
        let n = timing.frameCount
        let duration = timing.duration
        func frame(_ i: Int) -> [SIMD4<Float>] {
            let wrapped = ((i % n) + n) % n
            return renderer.renderPixels(project, phase: timing.phase(ofFrame: wrapped), duration: duration, width: width, height: height)
        }
        let p0 = renderer.renderPixels(project, phase: 0, duration: duration, width: width, height: height)
        let p1 = renderer.renderPixels(project, phase: 1, duration: duration, width: width, height: height)
        var seam: Float = 0
        for (a, b) in zip(p0, p1) {
            let d = abs(a - b)
            seam = max(seam, max(d.x, max(d.y, d.z)))
        }

        // Frames -3 ... 2 around the join (-1 is the last encoded frame).
        let idx = Array(-3...2)
        var frames: [Int: [SIMD4<Float>]] = [:]
        for i in idx { frames[i] = (i == 0) ? p0 : frame(i) }
        func diff(_ a: Int, _ b: Int) -> Double { meanAbsDiff(frames[a]!, frames[b]!) }

        let join = diff(-1, 0)
        let typical = median([diff(-3, -2), diff(-2, -1), diff(0, 1), diff(1, 2)])
        let twoJoin = diff(-2, 0)
        let twoTypical = median([diff(-3, -1), diff(-1, 1), diff(0, 2)])
        // diff(-1, 1) also spans the join, so it's only one of three.
        let twoRatio = twoTypical > 0 ? twoJoin / twoTypical : 1

        return Result(seamError: seam, joinStep: join, typicalStep: typical, twoFrameRatio: twoRatio)
    }

    static func meanAbsDiff(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Double {
        var sum: Double = 0
        for (x, y) in zip(a, b) {
            let d = abs(x - y)
            sum += Double(d.x + d.y + d.z)
        }
        return sum / Double(a.count * 3)
    }

    static func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
