import Foundation
import LoopCore

/// Randomise with the limits applied: variations that break a setting limit
/// or speed limit the project didn't already break, or that are too bright
/// for lyrics or flash, are thrown away and another seed is tried. A check
/// the original already failed only rules a variation out if it's worse.
public enum SafeRandomiser {
    public struct Variation: Sendable {
        public var project: Project
        /// Reproduces it: `Randomiser.variation(of:seed:strength:scope:)` with the same original.
        public var seed: UInt32
        public var comfort: ComfortCheck.Result
    }

    /// Up to `count` variations, from seeds derived from `seed`. Tries at most
    /// `count * 4` seeds; returns fewer if too many fail the checks.
    /// `onFound` is called as each is found (for a grid that fills in), and
    /// `keepGoing` is checked between tries.
    public static func variations(
        of project: Project, count: Int, strength: RandomStrength, scope: RandomScope = .project,
        seed: UInt32, renderer: Renderer,
        onFound: (Variation) -> Void = { _ in }, keepGoing: () -> Bool = { true }
    ) -> [Variation] {
        var found: [Variation] = []
        var before: ComfortCheck.Result?
        for attempt in 0..<UInt32(count * 4) {
            guard found.count < count, keepGoing() else { break }
            let s = attempt == 0 ? seed : max(1, LoopHash.hash(seed, attempt, 0x7E57))
            let candidate = Randomiser.variation(of: project, seed: s, strength: strength, scope: scope)
            guard candidate != project, Limits.newProblems(from: project, to: candidate).isEmpty else { continue }
            let c = ComfortCheck.run(renderer: renderer, project: candidate, plan: candidate.loopPlan())
            if !c.passes {
                if before == nil { before = ComfortCheck.run(renderer: renderer, project: project, plan: project.loopPlan()) }
                guard acceptable(c, comparedWith: before!) else { continue }
            }
            let v = Variation(project: candidate, seed: s, comfort: c)
            found.append(v)
            onFound(v)
        }
        return found
    }

    /// A failing check is only allowed if the original failed it too and this isn't worse.
    static func acceptable(_ c: ComfortCheck.Result, comparedWith b: ComfortCheck.Result) -> Bool {
        let slack = 0.005
        if !c.brightnessPasses && (b.brightnessPasses || c.brightestMean > b.brightestMean + slack) { return false }
        let maxArea = ComfortCheck.Result.maxFlashArea
        if c.flashArea > maxArea && (b.flashArea <= maxArea || c.flashArea > b.flashArea + slack) { return false }
        if c.redFlashArea > maxArea && (b.redFlashArea <= maxArea || c.redFlashArea > b.redFlashArea + slack) { return false }
        return true
    }
}
