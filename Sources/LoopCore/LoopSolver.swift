import Foundation

/// How long loops should be. The loop solver aims for the target and stays in
/// the range when every layer's speed can be kept within tolerance.
public enum Variety: String, Codable, CaseIterable, Sendable {
    case shorter, balanced, longer

    public var target: Double {
        switch self {
        case .shorter: 10
        case .balanced: 20
        case .longer: 30
        }
    }

    /// Target ± 20%.
    public var range: ClosedRange<Double> { (target * 0.8)...(target * 1.2) }

    public var label: String {
        switch self {
        case .shorter: "Shorter"
        case .balanced: "Balanced"
        case .longer: "Longer"
        }
    }
}

public struct LoopSettings: Equatable, Sendable {
    public var variety: Variety = .balanced
    /// Length lock: when set, the loop is this long (to the nearest frame)
    /// and the layers' speeds are adjusted to fit. Wins over `maxDuration`.
    public var lockedDuration: Double?
    /// Longest the loop may be ("no longer than 20s"): the solver searches
    /// only up to here, aiming under it if the variety's range is longer.
    public var maxDuration: Double?
    /// Scales every layer's speed setting (each kept within its own range),
    /// so the whole design is calmer or livelier. Feeds the loop solver. At 0
    /// each layer is at its slowest: still where its speed can be 0 (snow and
    /// streaks keep their slowest, and lifetimes keep running).
    public var motionIntensity: Double = 1

    public static let motionIntensityRange = 0.0...2.0

    public init(variety: Variety = .balanced, lockedDuration: Double? = nil, maxDuration: Double? = nil,
                motionIntensity: Double = 1) {
        self.variety = variety
        self.lockedDuration = lockedDuration
        self.maxDuration = maxDuration
        self.motionIntensity = motionIntensity
    }
}

// Missing values take their defaults, so no format change. Intensity 1 isn't
// written, so files that don't use it save as before.
extension LoopSettings: Codable {
    private enum Keys: String, CodingKey { case variety, lockedDuration, maxDuration, motionIntensity }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        variety = try c.decodeIfPresent(Variety.self, forKey: .variety) ?? .balanced
        lockedDuration = try c.decodeIfPresent(Double.self, forKey: .lockedDuration)
        maxDuration = try c.decodeIfPresent(Double.self, forKey: .maxDuration)
        motionIntensity = try c.decodeIfPresent(Double.self, forKey: .motionIntensity) ?? 1
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(variety, forKey: .variety)
        try c.encodeIfPresent(lockedDuration, forKey: .lockedDuration)
        try c.encodeIfPresent(maxDuration, forKey: .maxDuration)
        if motionIntensity != 1 { try c.encode(motionIntensity, forKey: .motionIntensity) }
    }
}

/// Finds a loop length, in whole frames, and a whole number of cycles per
/// loop for each layer with cyclic motion (continuous or there-and-back).
/// It aims for the variety's target, keeps speeds within 5% where it can, and
/// never goes past 60s. No UI or GPU code, so it can be
/// tested alone.
public enum LoopSolver {
    /// Largest speed change, as a fraction, that counts as a fit.
    public static let tolerance = 0.05
    public static let maxDuration = 60.0
    public static let minDuration = 1.0

    public struct Solution: Equatable, Sendable {
        public var frameCount: Int
        /// Whole cycles per loop, one per period given.
        public var cycles: [Int]
        /// Actual speed over preferred speed, one per period given.
        public var speedRatios: [Double]

        public var worstError: Double { speedRatios.map { abs($0 - 1) }.max() ?? 0 }
    }

    /// `periods`: each cyclic layer's preferred cycle time in seconds, from its speed.
    /// `longest`: the most the loop may be (a maximum length), if less than 60s.
    public static func solve(periods: [Double], fps: Int, variety: Variety = .balanced, lockedDuration: Double? = nil,
                             longest: Double? = nil) -> Solution {
        precondition(fps > 0)
        let periods = periods.map { $0.isFinite && $0 > 0 ? $0 : maxDuration }
        let minFrames = max(1, Int((minDuration * Double(fps)).rounded(.up)))
        let hardMax = Int(maxDuration * Double(fps))
        func clampFrames(_ seconds: Double, _ top: Int) -> Int { min(max(Int((seconds * Double(fps)).rounded()), minFrames), top) }

        if let lock = lockedDuration {
            return evaluate(periods, frameCount: clampFrames(lock, hardMax), fps: fps)
        }
        // A maximum length lowers the hard limit. If the variety's whole
        // range is longer, aim just under the maximum instead (its top 20%,
        // as for a variety's range).
        let maxFrames = longest.map { clampFrames($0, hardMax) } ?? hardMax
        func frames(_ seconds: Double) -> Int { clampFrames(seconds, maxFrames) }
        var lo = frames(variety.range.lowerBound), hi = frames(variety.range.upperBound)
        if let longest, variety.range.lowerBound * Double(fps) > Double(maxFrames) {
            lo = frames(longest * 0.8); hi = maxFrames
        }
        let target = min(frames(variety.target), hi)
        if periods.isEmpty {
            return evaluate(periods, frameCount: target, fps: fps)
        }

        func fits(_ s: Solution) -> Bool { s.worstError <= tolerance + 1e-9 }

        // The first lengths that fit all share the same cycle counts. Of
        // those, take the one closest to the layers' own speeds (e.g. exactly
        // 20s for a 20s cycle, not 19.05s at the edge of the tolerance).
        func firstFit(_ range: ClosedRange<Int>) -> Solution? {
            var best: Solution?
            for n in range {
                let s = evaluate(periods, frameCount: n, fps: fps)
                if let b = best {
                    guard fits(s), s.cycles == b.cycles else { return b }
                    if s.worstError < b.worstError - 1e-12 { best = s }
                } else if fits(s) {
                    best = s
                }
            }
            return best
        }
        // 1-2. Shortest fit in the range.
        if let s = firstFit(lo...hi) { return s }
        // 3. Longer, up to the hard limit.
        if hi < maxFrames, let s = firstFit((hi + 1)...maxFrames) { return s }
        // 4. Closest overall fit; ties go to the length nearest the target.
        var best = evaluate(periods, frameCount: target, fps: fps)
        for n in lo...maxFrames {
            let s = evaluate(periods, frameCount: n, fps: fps)
            let e = s.worstError, be = best.worstError
            if e < be - 1e-12 || (abs(e - be) <= 1e-12 && abs(n - target) < abs(best.frameCount - target)) {
                best = s
            }
        }
        return best
    }

    static func evaluate(_ periods: [Double], frameCount n: Int, fps: Int) -> Solution {
        let d = Double(n) / Double(fps)
        var cycles: [Int] = [], ratios: [Double] = []
        for t in periods {
            let c = max(1, Int((d / t).rounded()))
            cycles.append(c)
            // Actual period d/c; speed scales by t / (d/c).
            ratios.append(Double(c) * t / d)
        }
        return Solution(frameCount: n, cycles: cycles, speedRatios: ratios)
    }
}

/// The loop length and per-layer cycle counts for a project at a frame rate.
/// Derived from the project, so frames stay a pure function of the project and phase.
public struct LoopPlan: Equatable, Sendable {
    public var timing: LoopTiming
    /// Whole cycles per loop for each layer with cyclic motion.
    public var cycles: [UUID: Int]
    /// Actual speed over preferred speed, for each layer with cyclic motion.
    public var speedRatios: [UUID: Double]

    public var duration: Double { timing.duration }

    public func cycles(for id: UUID) -> Int { cycles[id] ?? 0 }

    /// Speed change as a signed fraction, e.g. 0.07 for 7% faster.
    public func speedChange(for id: UUID) -> Double { (speedRatios[id] ?? 1) - 1 }

    /// True when the layer's speed had to change by more than the tolerance.
    public func isAdjusted(_ id: UUID) -> Bool { abs(speedChange(for: id)) > LoopSolver.tolerance + 1e-9 }

    /// Speed changes past this factor either way (at least 25% faster, or
    /// 20% slower) change the look noticeably, so they're warned about, not
    /// just noted.
    public static let largeChangeFactor = 1.25

    /// True when the layer's speed changed noticeably: by `largeChangeFactor` or more, either way.
    public func isLargelyAdjusted(_ id: UUID) -> Bool {
        let r = speedRatios[id] ?? 1
        return r > 0 && max(r, 1 / r) >= Self.largeChangeFactor - 1e-9
    }
}

public enum LayerMotion: Equatable, Sendable {
    case still
    /// Repeats every `period` seconds at the preferred speed: continuous or there-and-back.
    case cyclic(period: Double)
    /// Organic drift on a closed noise path. Fits any length.
    case wander
    /// Particles with a whole number of lifetimes per loop. Fits any length.
    case lifetimes
}

extension Project {
    /// Solves the loop at the export frame rate (or `fps`).
    public func loopPlan(fps: Int? = nil) -> LoopPlan {
        plan(fps: fps ?? export.fps, lockedDuration: loop.lockedDuration)
    }

    /// A plan with exactly this timing, as if the length were locked to it.
    public func loopPlan(timing: LoopTiming) -> LoopPlan {
        plan(fps: timing.fps, lockedFrames: timing.frameCount)
    }

    private func cyclicLayers() -> [(UUID, Double)] {
        // Hidden layers count too, so showing or hiding one doesn't change the length.
        // Speeds are as they render, with the motion intensity applied.
        layers.compactMap { l in
            if case .cyclic(let p) = l.content.scaledMotion(by: loop.motionIntensity).motion { return (l.id, p) }
            return nil
        }
    }

    private func plan(fps: Int, lockedDuration: Double?) -> LoopPlan {
        let cyc = cyclicLayers()
        let s = LoopSolver.solve(periods: cyc.map(\.1), fps: fps, variety: loop.variety, lockedDuration: lockedDuration,
                                 longest: loop.maxDuration)
        return makePlan(cyc, s, fps: fps)
    }

    private func plan(fps: Int, lockedFrames: Int) -> LoopPlan {
        let cyc = cyclicLayers()
        let s = LoopSolver.evaluate(cyc.map(\.1), frameCount: lockedFrames, fps: fps)
        return makePlan(cyc, s, fps: fps)
    }

    private func makePlan(_ cyc: [(UUID, Double)], _ s: LoopSolver.Solution, fps: Int) -> LoopPlan {
        var cycles: [UUID: Int] = [:], ratios: [UUID: Double] = [:]
        for (i, (id, _)) in cyc.enumerated() {
            cycles[id] = s.cycles[i]
            ratios[id] = s.speedRatios[i]
        }
        return LoopPlan(timing: LoopTiming(fps: fps, frameCount: s.frameCount), cycles: cycles, speedRatios: ratios)
    }
}
