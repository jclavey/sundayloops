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
        /// Mean absolute difference from phase 0 to a quarter and half of the
        /// loop on (the larger): very slow movement whose one-frame steps are
        /// too small to measure still shows here.
        public var loopChange: Double = 0

        public var stepRatio: Double { typicalStep > 0 ? joinStep / typicalStep : 1 }
        /// One-frame steps too small to measure: continuity is judged by the join alone.
        public var isStill: Bool { typicalStep < 1e-6 }
        /// Nothing changes over the whole loop, not even slowly.
        public var isStillOverLoop: Bool { isStill && loopChange < Self.slowChangeThreshold }
        static let slowChangeThreshold = 2e-5

        public static let seamTolerance: Float = 1e-3
        public static let ratioRange = 0.75...1.33

        public var loopPasses: Bool { seamError <= Self.seamTolerance }
        public var continuityPasses: Bool {
            if isStill { return joinStep < 1e-5 }
            return Self.ratioRange.contains(stepRatio) && Self.ratioRange.contains(twoFrameRatio)
        }
        public var passes: Bool { loopPasses && continuityPasses }

        public var description: String {
            String(format: "seam error %.2e, join step %.3e, typical %.3e, ratio %.3f, two-frame ratio %.3f, change over the loop %.2e%@: %@",
                   seamError, joinStep, typicalStep, stepRatio, twoFrameRatio, loopChange,
                   isStillOverLoop ? " (still)" : isStill ? " (very slow)" : "", passes ? "pass" : "FAIL")
        }
    }

    /// Checks the project with exactly this timing (as if its length were locked to it).
    public static func run(renderer: Renderer, project: Project, timing: LoopTiming, width: Int = 192, height: Int = 108) -> Result {
        run(renderer: renderer, project: project, plan: project.loopPlan(timing: timing), width: width, height: height)
    }

    public static func run(renderer: Renderer, project: Project, plan: LoopPlan, width: Int = 192, height: Int = 108) -> Result {
        let timing = plan.timing
        let n = timing.frameCount
        func render(_ phase: Double) -> [SIMD4<Float>] {
            renderer.renderPixels(project, phase: phase, plan: plan, width: width, height: height)
        }
        func frame(_ i: Int) -> [SIMD4<Float>] { render(timing.phase(ofFrame: ((i % n) + n) % n)) }
        let p0 = render(0)
        let p1 = render(1)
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

        let loopChange = max(meanAbsDiff(p0, render(0.25)), meanAbsDiff(p0, render(0.5)))

        return Result(seamError: seam, joinStep: join, typicalStep: typical, twoFrameRatio: twoRatio, loopChange: loopChange)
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
