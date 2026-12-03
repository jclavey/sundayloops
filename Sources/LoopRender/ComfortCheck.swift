import Foundation
import LoopCore
import simd

/// Brightness and flash checks on rendered frames, for changes made by the
/// AI assistant's tools and by Randomise (the setting checks are `Limits`
/// in LoopCore).
///
/// - **Brightness:** the brightest frame's average relative luminance, so
///   white lyrics stay readable on top.
/// - **Flashing:** WCAG 2's general and red flash thresholds. A transition
///   is a swing in relative luminance of at least 0.1 with the darker side
///   below 0.8 (for red: a swing of 20 in saturated red, `(R − G − B) × 320`
///   where `R / (R + G + B) ≥ 0.8`). More than three flashes (six
///   transitions) in any one second fails, over more than a tenth of the
///   frame at once (WCAG's quarter of a 10° field at a typical distance).
///
/// The whole loop is rendered at the plan's frame rate, small, and averaged
/// into cells, so small moving particles count by the area they cover rather
/// than flickering as they cross pixel centres. Windows wrap round the join.
public struct ComfortCheck {
    public struct Result: CustomStringConvertible, Sendable {
        /// Average relative luminance (linear, 0–1) of the brightest frame.
        public var brightestMean: Double
        public var brightestFrame: Int
        /// Largest fraction of the frame flashing at once, over any one-second window.
        public var flashArea: Double
        public var redFlashArea: Double
        public var frameRate: Int

        /// White text on this keeps WCAG's 3:1 contrast for large text:
        /// (1 + 0.05) / (0.3 + 0.05) = 3. A mid-grey frame (#808080) is 0.22.
        public static let maxMeanLuminance = 0.3
        public static let maxFlashArea = 0.1

        public var brightnessPasses: Bool { brightestMean <= Self.maxMeanLuminance }
        public var flashPasses: Bool { flashArea <= Self.maxFlashArea && redFlashArea <= Self.maxFlashArea }
        public var passes: Bool { brightnessPasses && flashPasses }

        /// Each failed check, said so that whoever made the change can fix it.
        public var problems: [String] { [brightnessProblem, flashProblem, redFlashProblem].compactMap { $0 } }

        public var brightnessProblem: String? {
            brightnessPasses ? nil : String(format: "too bright for lyrics on top: the brightest moment (at %.1fs) averages %.2f relative luminance; the limit is %.2f. Darken the background, lower opacities or intensities, or use darker colours",
                                            Double(brightestFrame) / Double(frameRate), brightestMean, Self.maxMeanLuminance)
        }

        public var flashProblem: String? {
            flashArea <= Self.maxFlashArea ? nil : String(format: "flashes: %.0f%% of the frame changes brightness more than three times a second (the limit is %.0f%%). Slow the flicker, twinkle or speed, or make it fainter",
                                                          flashArea * 100, Self.maxFlashArea * 100)
        }

        public var redFlashProblem: String? {
            redFlashArea <= Self.maxFlashArea ? nil : String(format: "red flashes: %.0f%% of the frame flashes saturated red more than three times a second (the limit is %.0f%%)",
                                                             redFlashArea * 100, Self.maxFlashArea * 100)
        }

        public var description: String {
            String(format: "brightest %.3f (frame %d), flash area %.3f, red flash area %.3f: %@",
                   brightestMean, brightestFrame, flashArea, redFlashArea, passes ? "pass" : "FAIL")
        }
    }

    /// Render size and cell size: 192×108 averaged in 4×4 blocks gives 48×27 cells.
    public static let renderSize = (width: 192, height: 108)
    static let block = 4

    public static func run(renderer: Renderer, project: Project, plan: LoopPlan) -> Result {
        let (w, h) = renderSize
        let cells = (w / block) * (h / block)
        let n = plan.timing.frameCount, fps = plan.timing.fps

        let data = renderer.comfortCells(project, plan: plan, width: w, height: h, block: block)
        let lum = data.map(\.x), red = data.map(\.y)
        var brightest = 0.0, brightestFrame = 0
        for f in 0..<n {
            var sum = 0.0
            for c in 0..<cells { sum += Double(lum[f * cells + c]) }
            let mean = sum / Double(cells)
            if mean > brightest { brightest = mean; brightestFrame = f }
        }

        let flash = flashArea(lum, frames: n, cells: cells, fps: fps, swing: 0.1, darkerBelow: 0.8)
        let redFlash = flashArea(red, frames: n, cells: cells, fps: fps, swing: 20, darkerBelow: nil)
        return Result(brightestMean: brightest, brightestFrame: brightestFrame,
                      flashArea: flash, redFlashArea: redFlash, frameRate: fps)
    }

    /// WCAG's red flash measure: `(R − G − B) × 320`, floored at 0, for saturated
    /// red only. The GPU computes it per pixel (`comfort_cells`); this copy is for tests.
    static func redValue(_ c: SIMD3<Float>) -> Float {
        let total = c.x + c.y + c.z
        guard total > 0, c.x / total >= 0.8 else { return 0 }
        return max(0, c.x - c.y - c.z) * 320
    }

    /// Largest fraction of cells with more than six transitions in the same
    /// one-second window. `values` is `frames × cells`, frame-major; the loop
    /// wraps, so the series is run twice and transitions counted in the second pass.
    static func flashArea(_ values: [Float], frames n: Int, cells: Int, fps: Int,
                          swing: Float, darkerBelow: Float?) -> Double {
        let window = fps, allowed = 6
        // failing[s]: cells flashing too often in the window starting at frame s.
        var failing = [Int](repeating: 0, count: n + 1)
        var times: [Int] = []
        for c in 0..<cells {
            times.removeAll(keepingCapacity: true)
            // Zigzag with hysteresis: a transition is confirmed when the value
            // moves `swing` back from the extreme since the last one.
            var lo = values[c], hi = values[c], ext = values[c], dir = 0
            for i in 0..<(2 * n) {
                let f = i % n
                let v = values[f * cells + c]
                var turned: (Float, Float)?
                switch dir {
                case 0:
                    lo = min(lo, v); hi = max(hi, v)
                    if v - lo >= swing { dir = 1; turned = (lo, v); ext = v }
                    else if hi - v >= swing { dir = -1; turned = (hi, v); ext = v }
                case 1:
                    if v > ext { ext = v } else if ext - v >= swing { turned = (ext, v); dir = -1; ext = v }
                default:
                    if v < ext { ext = v } else if v - ext >= swing { turned = (ext, v); dir = 1; ext = v }
                }
                if let (a, b) = turned, i >= n, darkerBelow.map({ min(a, b) < $0 }) ?? true {
                    times.append(f)
                }
            }
            guard times.count > allowed else { continue }
            // Windows [s, s + window) holding transitions k ... k + allowed.
            // Unwrapped, transition k + allowed comes `span` frames after k.
            var bad = [Bool](repeating: false, count: n)
            let m = times.count
            for k in 0..<m {
                let j = k + allowed
                let span = j < m ? times[j] - times[k] : times[j - m] + n - times[k]
                guard j < m + m, span < window, span < n else { continue }
                // Starts from times[k] - (window - 1 - span) through times[k].
                let first = times[k] - (window - 1 - span)
                for s in first...times[k] { bad[((s % n) + n) % n] = true }
            }
            for s in 0..<n where bad[s] { failing[s] += 1 }
        }
        return Double(failing.max() ?? 0) / Double(cells)
    }
}
