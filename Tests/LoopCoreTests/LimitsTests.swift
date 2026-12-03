import Foundation
import Testing
@testable import LoopCore

// Limits for the AI assistant's tools and Randomise: values outside the
// declared ranges are refused with a reason, and a change is judged by the
// problems it adds.

@Suite struct LimitsTests {
    func stack(_ overlays: [Layer] = [], background: LayerContent = LayerContent(.gradient)) -> Project {
        Project(name: "T", layers: [Layer(name: "Background", content: background)] + overlays)
    }

    @Test func numbersOutsideTheirRangeAreRefusedWithTheRange() throws {
        let p = try #require(LayerType.snow.param("speed"))
        #expect(p.problem(with: .number(0.1)) == nil)
        #expect(p.problem(with: .number(0.02)) == nil)
        #expect(p.problem(with: .number(0.5)) == nil)
        let msg = try #require(p.problem(with: .number(2)))
        #expect(msg.contains("0.02") && msg.contains("0.50") && msg.contains("2.00"), "\(msg)")
        #expect(p.problem(with: .number(.nan)) != nil)
        #expect(p.problem(with: .number(.infinity)) != nil)
    }

    @Test func signedSpeedsAllowZeroOrEitherWayWithinTheRange() throws {
        let p = try #require(LayerType.gradient.param("rotationSpeed"))
        for ok in [0.0, 6, 36, -6, -36, 12.5] { #expect(p.problem(with: .number(ok)) == nil, "\(ok)") }
        for bad in [3.0, -3, 40, -40] {
            let msg = try #require(p.problem(with: .number(bad)), "\(bad)")
            #expect(msg.contains("anticlockwise"), "\(msg)")
        }
    }

    @Test func choicesColoursAndKindsAreChecked() throws {
        let g = LayerType.gradient
        #expect(Limits.problem(type: g, setting: "kind", value: .choice("radial")) == nil)
        let bad = try #require(Limits.problem(type: g, setting: "kind", value: .choice("conic")))
        #expect(bad.contains("\"linear\"") && bad.contains("\"radial\""), "\(bad)")

        let one = [RGB(0, 0, 0)]
        #expect(Limits.problem(type: g, setting: "colors", value: .colors(one + one)) == nil)
        #expect(Limits.problem(type: g, setting: "colors", value: .colors(one))?.contains("2 to 4") == true)
        #expect(Limits.problem(type: g, setting: "colors", value: .colors(Array(repeating: one[0], count: 5))) != nil)
        #expect(Limits.problem(type: .image, setting: "tint", value: .colors(one + one))?.contains("exactly 1 colour;") == true)

        #expect(Limits.problem(type: g, setting: "angle", value: .choice("up"))?.contains("a number") == true)
        #expect(Limits.problem(type: g, setting: "kind", value: .number(1)) != nil)
        let unknown = try #require(Limits.problem(type: g, setting: "sparkle", value: .number(1)))
        #expect(unknown.contains("rotationSpeed"), "lists the type's settings: \(unknown)")
    }

    @Test func everyDefaultIsWithinLimits() {
        for t in LayerTypes.all {
            for spec in t.params {
                #expect(spec.problem(with: spec.defaultValue) == nil, "\(t.id).\(spec.id)")
            }
        }
        #expect(Limits.problems(in: .starter()).isEmpty)
    }

    @Test func layersMustSuitTheirPlaceInTheStack() {
        let snowBackground = stack(background: LayerContent(.snow))
        #expect(Limits.problems(in: snowBackground).contains { $0.message.contains("can't be the background") })
        let meshOverlay = stack([Layer(.mesh)])
        #expect(Limits.problems(in: meshOverlay).contains { $0.message.contains("can only be the background") })
        #expect(Limits.problems(in: stack([Layer(.solid)])).isEmpty, "solid colour can be either")
        #expect(Limits.problems(in: Project(name: "T", layers: [])).count == 1)
    }

    @Test func opacityLayerCountAndLockedLength() {
        var l = Layer(.snow); l.opacity = 1.2
        #expect(Limits.problems(in: stack([l])).map(\.path) == ["layer 1 (Snow) › opacity"])

        let full = stack((0..<Limits.maxOverlays).map { _ in Layer(.dust) })
        #expect(Limits.problems(in: full).isEmpty)
        #expect(Limits.problems(in: stack((0...Limits.maxOverlays).map { _ in Layer(.dust) })).count == 1)

        var p = stack()
        for ok in [1.0, 20, 60] { p.loop.lockedDuration = ok; #expect(Limits.problems(in: p).isEmpty, "\(ok)") }
        for bad in [0.5, 61, .nan] { p.loop.lockedDuration = bad; #expect(Limits.problems(in: p).count == 1, "\(bad)") }
    }

    @Test func speedsRaisedPastTheirRangeByTheLoopAreProblems() {
        var g = LayerContent(.gradient)
        g.set("rotationSpeed", 36.0) // a 10s turn
        var p = stack(background: g)
        p.loop.lockedDuration = 10
        #expect(Limits.problems(in: p).isEmpty)
        p.loop.lockedDuration = 9.6 // 37.5°/s: within 5% of the top
        #expect(Limits.problems(in: p).isEmpty)
        p.loop.lockedDuration = 9.4 // 38.3°/s
        let problems = Limits.problems(in: p)
        #expect(problems.count == 1 && problems[0].path.hasSuffix("› rotationSpeed"), "\(problems)")
        p.loop.lockedDuration = 14 // slowed to 25.7°/s: fine
        #expect(Limits.problems(in: p).isEmpty)
    }

    @Test func changesAreJudgedByTheProblemsTheyAdd() {
        // The user's own file has snow faster than the tools may set.
        var snow = Layer(.snow, name: "Snow")
        snow.content.set("speed", 0.9)
        let before = stack([snow, Layer(.dust, name: "Dust")])
        #expect(Limits.problems(in: before).count == 1)

        // An unrelated change, and moving the layer, add nothing.
        var after = before
        after.layers[2].opacity = 0.5
        #expect(Limits.newProblems(from: before, to: after).isEmpty)
        after.moveLayer(snow.id, by: 1)
        #expect(Limits.newProblems(from: before, to: after).isEmpty)

        // A new bad value is reported, once.
        after.layers[1].content.set("density", 9999.0)
        let added = Limits.newProblems(from: before, to: after)
        #expect(added.count == 1 && added[0].path == "layer 1 (Dust) › density", "\(added)")
    }
}
