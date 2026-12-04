import Accelerate
import Foundation
import LoopCore

/// How fast things move in a project or a layer, measured from rendered
/// frames, for the assistant, which only sees stills. Works the same for
/// every layer type, without knowing what its settings mean.
///
/// Frames are rendered small (256×144, grey) at a few points in the loop.
/// Textured blocks are matched against the next frame and a few frames on
/// (whichever measures the movement better) to find how far they moved.
/// Blocks with no clear match (fading, morphing) count as changing rather
/// than moving; the picture's change per frame measures those.
public enum MotionMeasure {
    public struct Result: Sendable {
        /// Speed of the typical moving part (median), in frame heights per second.
        public var typical: Double
        /// Speed of the fastest parts (95th percentile), in frame heights per second.
        public var fastest: Double
        /// The largest movement from one frame to the next (the fastest parts), in frame heights.
        public var largestStep: Double
        /// Mean direction of the moving parts (x right, y down), if they mostly agree.
        public var direction: SIMD2<Double>?
        /// Share of the textured parts that move measurably.
        public var movingShare: Double
        /// Share of the textured parts that could be followed at all (not fading or morphing).
        public var trackedShare: Double
        /// Mean change in the picture over `changeSeconds`, 0–1 of full brightness (display-encoded).
        public var change: Double
        /// The most it changes over `changeSeconds`, at the points measured.
        public var largestChange: Double
        /// The time the change is measured over (half a second, or less for very short loops).
        public var changeSeconds: Double
        /// The export frame rate the per-frame figures are for.
        public var fps: Int
        /// Share of the picture that changes visibly (by more than 2 of 255)
        /// over `slowSeconds`, a quarter of the loop, at the points measured.
        /// Movement too slow to measure over half a second (a small picture
        /// pulsing once in 20s, say) still shows here.
        public var slowShare: Double = 0
        /// The time `slowShare` is measured over.
        public var slowSeconds: Double = 0

        /// Nothing moves or changes visibly, not even slowly.
        public var isStill: Bool { movingShare < 0.02 && largestChange < 0.002 && slowShare < 0.001 }
        /// Changes, but too slowly for the half-second measurements to see.
        public var isVerySlow: Bool { !isStill && movingShare < 0.02 && largestChange < 0.002 }
        /// Movement was measured (rather than only change).
        public var travels: Bool { movingShare >= 0.1 && typical > 0 }

        /// Where the moving parts go, in words.
        public var directionText: String {
            guard travels else { return "" }
            guard let d = direction else { return "in several directions" }
            let a = atan2(-d.y, d.x) * 180 / .pi  // counter-clockwise from right, y up
            let names = ["right", "up and right", "up", "up and left", "left", "down and left", "down", "down and right"]
            let i = Int(((a + 360 + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
            return names[i % 8]
        }

        /// One line for the assistant.
        public var summary: String {
            if isStill { return "still: nothing moves or changes" }
            if isVerySlow {
                return String(format: "moves or changes very slowly: too little in %.2gs to measure, but over %.3gs (a quarter of the loop) about %.1f%% of the picture changes visibly",
                              changeSeconds, slowSeconds, slowShare * 100)
            }
            var parts: [String] = []
            if travels {
                parts.append(String(format: "moves %@: typically %.3f frame heights/s, fastest parts %.3f/s; largest step between frames %.4f frame heights (%.1f px at 1080p)",
                                    directionText, typical, fastest, largestStep, largestStep * 1080))
                if movingShare < 0.5 { parts.append(String(format: "about %.0f%% of what's visible moves", movingShare * 100)) }
            } else {
                parts.append("no measurable travel")
            }
            if trackedShare < 0.6 && !isStill { parts.append("much of it changes shape, fades or twinkles rather than travelling") }
            parts.append(String(format: "over %.2gs the picture changes by %.1f%% of full brightness on average (%.1f%% at most)",
                                changeSeconds, change * 100, largestChange * 100))
            return parts.joined(separator: "; ")
        }
    }

    static let width = 256, height = 144
    static let block = 16, radius = 8

    /// Measures `project` (usually one layer alone) at `samples` points in the loop.
    ///
    /// Each textured block is followed over 1 frame, then about 0.1s, then
    /// 0.5s, each search centred where the shorter one predicts: the longer
    /// steps make slow movement precise, and a match that disagrees with the
    /// prediction (another, similar dot) stops the chain.
    public static func run(renderer: Renderer, project: Project, plan: LoopPlan, samples: Int = 4) -> Result {
        let n = plan.timing.frameCount, fps = plan.timing.fps
        func grey(_ phase: Double) -> [Float] {
            let ph = phase.truncatingRemainder(dividingBy: 1)
            return renderer.renderPixels(project, phase: ph, plan: plan, width: width, height: height).map {
                0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z
            }
        }
        let s1 = max(2, Int((0.1 * Double(fps)).rounded()))
        let steps = [s1, max(s1 + 1, Int((0.5 * Double(fps)).rounded()))].filter { $0 * 2 <= n }
        let changeStep = steps.last ?? 1
        var speeds: [Double] = []            // pixels per frame, tracked blocks
        var vectors: [SIMD2<Double>] = []     // moving blocks
        var textured = 0, tracked = 0
        var changes: [Double] = []
        var slowShares: [Double] = []
        for k in 0..<samples {
            let start = (Double(k) + 0.37) / Double(samples)
            let a = grey(start)
            let next = grey(start + 1 / Double(n))
            let later = steps.map { (step: $0, frame: grey(start + Double($0) / Double(n))) }
            let far = later.last?.frame ?? next
            changes.append(zip(a, far).reduce(0) { $0 + Double(abs($1.0 - $1.1)) } / Double(a.count))
            let quarter = grey(start + 0.25)
            slowShares.append(Double(zip(a, quarter).filter { abs($0.0 - $0.1) > 2 / 255 }.count) / Double(a.count))
            var y = radius
            while y + block + radius <= height {
                var x = radius
                while x + block + radius <= width {
                    defer { x += 20 }
                    guard texture(a, x, y) > 0.004 else { continue }
                    textured += 1
                    guard var v = match(a, next, x, y, around: SIMD2(0, 0)) else { continue }
                    // A one-frame match must be confirmed 0.1s on: one that jumped
                    // to a neighbouring dot isn't.
                    var confirmed = later.isEmpty
                    for (step, frame) in later {
                        let predicted = v * Double(step)
                        guard let d = match(a, frame, x, y, around: SIMD2(Int(predicted.x.rounded()), Int(predicted.y.rounded()))),
                              length(d - predicted) <= 1.5 + 0.1 * length(predicted) else { break }
                        v = d / Double(step)
                        confirmed = true
                    }
                    guard confirmed else { continue }
                    tracked += 1
                    speeds.append(length(v))
                    if length(v) > 0.02 { vectors.append(v) }
                }
                y += 16
            }
        }
        let moving = speeds.filter { $0 > 0.02 }.sorted()
        func pct(_ p: Double) -> Double { moving.isEmpty ? 0 : moving[min(moving.count - 1, Int(Double(moving.count - 1) * p))] }
        let perSecond = Double(fps) / Double(height)
        var direction: SIMD2<Double>?
        if !vectors.isEmpty {
            let mean = vectors.reduce(SIMD2<Double>()) { $0 + $1 / max(length($1), 1e-9) } / Double(vectors.count)
            if length(mean) > 0.6 { direction = mean / length(mean) }
        }
        return Result(typical: pct(0.5) * perSecond, fastest: pct(0.95) * perSecond, largestStep: pct(0.95) / Double(height),
                      direction: direction,
                      movingShare: textured == 0 ? 0 : Double(moving.count) / Double(textured),
                      trackedShare: textured == 0 ? 1 : Double(tracked) / Double(textured),
                      change: changes.reduce(0, +) / Double(max(changes.count, 1)),
                      largestChange: changes.max() ?? 0, changeSeconds: Double(changeStep) / Double(fps), fps: fps,
                      slowShare: slowShares.max() ?? 0, slowSeconds: plan.duration / 4)
    }

    static func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    /// Standard deviation of a block's brightness.
    static func texture(_ a: [Float], _ x: Int, _ y: Int) -> Double {
        var s = 0.0, s2 = 0.0
        for j in 0..<block {
            for i in 0..<block {
                let v = Double(a[(y + j) * width + x + i])
                s += v; s2 += v * v
            }
        }
        let n = Double(block * block)
        return max(0, s2 / n - (s / n) * (s / n)).squareRoot()
    }

    /// Where the block at (x, y) in `a` went in `b`, searching `radius`
    /// pixels around the shift `around`, to a tenth of a pixel or so; nil if
    /// there's no clear match or the search would leave the frame.
    static func match(_ a: [Float], _ b: [Float], _ x: Int, _ y: Int, around c: SIMD2<Int>) -> SIMD2<Double>? {
        guard x + c.x - radius >= 0, x + c.x + radius + block <= width,
              y + c.y - radius >= 0, y + c.y + radius + block <= height else { return nil }
        let side = 2 * radius + 1
        var sad = [Float](repeating: 0, count: side * side)
        // Accelerate does the arithmetic, so this is quick in debug builds too.
        var blockA = [Float](repeating: 0, count: block * block)
        var window = blockA, diff = blockA
        a.withUnsafeBufferPointer { pa in
            vDSP_mmov(pa.baseAddress! + y * width + x, &blockA, vDSP_Length(block), vDSP_Length(block),
                      vDSP_Length(width), vDSP_Length(block))
        }
        b.withUnsafeBufferPointer { pb in
            for dy in -radius...radius {
                for dx in -radius...radius {
                    vDSP_mmov(pb.baseAddress! + (y + c.y + dy) * width + x + c.x + dx, &window, vDSP_Length(block), vDSP_Length(block),
                              vDSP_Length(width), vDSP_Length(block))
                    vDSP_vsub(blockA, 1, window, 1, &diff, 1, vDSP_Length(block * block))
                    var total: Float = 0
                    vDSP_svemg(diff, 1, &total, vDSP_Length(block * block))
                    sad[(dy + radius) * side + dx + radius] = total
                }
            }
        }
        var best = 0
        for i in sad.indices where sad[i] < sad[best] { best = i }
        let bx = best % side, by = best / side
        let n = Float(block * block)
        // The match must be close, and clearly better than the other shifts.
        let median = sad.sorted()[sad.count / 2]
        guard sad[best] / n < 0.03, sad[best] < 0.5 * median else { return nil }
        func refine(_ lo: Float, _ mid: Float, _ hi: Float) -> Double {
            let d = lo - 2 * mid + hi
            return d > 0 ? Double(max(-0.5, min(0.5, (lo - hi) / (2 * d)))) : 0
        }
        var fx = Double(c.x + bx - radius), fy = Double(c.y + by - radius)
        if bx > 0 && bx < side - 1 { fx += refine(sad[best - 1], sad[best], sad[best + 1]) }
        if by > 0 && by < side - 1 { fy += refine(sad[best - side], sad[best], sad[best + side]) }
        return SIMD2(fx, fy)
    }

    /// A layer on its own, as the loop checks see it: opaque, normal blend.
    public static func solo(_ project: Project, layer i: Int) -> Project {
        var p = project
        p.layers = [project.layers[i]]
        p.layers[0].opacity = 1
        p.layers[0].blendMode = .normal
        p.layers[0].isVisible = true
        return p
    }
}
