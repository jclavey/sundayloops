import CoreGraphics
import CoreText
import Foundation
import Testing
import LoopCore
@testable import LoopRender

// Measured motion (`MotionMeasure`), and what's drawn over frames for people
// and the assistant to look at (`Annotate`): sample lyrics and filmstrips.

@Suite struct MotionMeasureTests {
    /// A smooth, textured pattern, sampled at a fractional offset.
    static func pattern(dx: Double = 0, dy: Double = 0) -> [Float] {
        let w = MotionMeasure.width, h = MotionMeasure.height
        var a = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let u = Double(x) - dx, v = Double(y) - dy
                a[y * w + x] = Float(0.5 + 0.2 * sin(u * 0.41 + 0.3 * sin(v * 0.17)) * cos(v * 0.37) + 0.1 * sin((u + v) * 0.23))
            }
        }
        return a
    }

    @Test func matchFindsAShift() throws {
        let a = Self.pattern()
        let whole = try #require(MotionMeasure.match(a, Self.pattern(dx: 3, dy: -2), 100, 60, around: SIMD2(0, 0)))
        #expect(abs(whole.x - 3) < 0.05 && abs(whole.y + 2) < 0.05, "\(whole)")
        let part = try #require(MotionMeasure.match(a, Self.pattern(dx: 0.4, dy: 0.25), 100, 60, around: SIMD2(0, 0)))
        #expect(abs(part.x - 0.4) < 0.15 && abs(part.y - 0.25) < 0.15, "\(part)")
        // Searching around a prediction finds shifts past the search radius.
        let far = try #require(MotionMeasure.match(a, Self.pattern(dx: 14, dy: 0), 100, 60, around: SIMD2(12, 0)))
        #expect(abs(far.x - 14) < 0.05, "\(far)")
        // Nothing alike: no match.
        let flat = [Float](repeating: 0.5, count: a.count)
        #expect(MotionMeasure.match(a, flat, 100, 60, around: SIMD2(0, 0)) == nil)
    }

    @Test(arguments: [(270.0, "down"), (0.0, "right"), (135.0, "up and left")])
    func snowFallsAtItsSpeed(angle: Double, direction: String) {
        // One depth and no sway, so every flake moves at the setting's speed:
        // two frame heights in 20s is 0.1 frame heights a second.
        let speed = continuousSpeed(.snow, cycles: 2, duration: 20)
        let s = LayerContent(.snow, ["speed": .number(speed), "depth": .number(0), "sway": .number(0),
                                     "angle": .number(angle), "size": .number(0.025), "density": .number(150)])
        let p = onBlack(s, seed: 7, blend: .normal)
        let m = MotionMeasure.run(renderer: renderer, project: MotionMeasure.solo(p, layer: 1), plan: plan(p, 20))
        #expect(m.travels, "\(m.summary)")
        #expect(abs(m.typical - speed) < speed * 0.15, "\(m.summary)")
        #expect(m.fastest < speed * 1.3, "no false matches: \(m.summary)")
        #expect(m.directionText == direction, "\(m.summary)")
        #expect(abs(m.largestStep * 60 - m.fastest) < 1e-9, "the largest step is the fastest parts' movement in one frame")
    }

    @Test func slowDustIsMeasuredPrecisely() {
        // Dust drifts at 0.02 frame heights a second: under a pixel a frame
        // at 144 high, measured over half a second.
        let p = onBlack(LayerContent(.dust, [:]), seed: 3, blend: .normal)
        let m = MotionMeasure.run(renderer: renderer, project: MotionMeasure.solo(p, layer: 1), plan: plan(p, 20))
        #expect(m.travels, "\(m.summary)")
        #expect(m.typical > 0.01 && m.typical < 0.04, "\(m.summary)")
        #expect(m.fastest < 0.15, "\(m.summary)")
    }

    @Test func aSolidIsStillAndMorphingChanges() {
        let solid = onBlack(LayerContent(.solid, ["colors": .colors([RGB(0.2, 0.3, 0.4)])]), blend: .normal)
        let still = MotionMeasure.run(renderer: renderer, project: MotionMeasure.solo(solid, layer: 1), plan: plan(solid, 20))
        #expect(still.isStill && still.summary.hasPrefix("still"), "\(still.summary)")

        let morph = onBlack(LayerContent(.morph, ["speed": .number(0.3)]), blend: .normal)
        let m = MotionMeasure.run(renderer: renderer, project: MotionMeasure.solo(morph, layer: 1), plan: plan(morph, 20))
        #expect(!m.isStill && m.change > 0.002, "\(m.summary)")
        #expect(m.summary.contains("over 0.5s the picture changes"), "\(m.summary)")
    }
}

@Suite struct AnnotateTests {
    @Test func lyricsFontsAreFoundByFamilyOrPostScriptName() throws {
        let system = try #require(Annotate.lyricsFont(nil, size: 40))
        #expect(CTFontGetSize(system) == 40)
        let family = try #require(Annotate.lyricsFont("helvetica neue", size: 40))
        #expect(CTFontCopyFamilyName(family) as String == "Helvetica Neue")
        let bold = (CTFontCopyTraits(family) as NSDictionary)[kCTFontWeightTrait] as? Double ?? 0
        #expect(bold > 0.1, "a heavier weight than regular, as the preview's semibold: \(Annotate.fontName(family))")
        let exact = try #require(Annotate.lyricsFont("Helvetica-Oblique", size: 40))
        #expect(CTFontCopyPostScriptName(exact) as String == "Helvetica-Oblique")
        #expect(Annotate.lyricsFont("No Such Font 123", size: 40) == nil)
    }

    @Test(arguments: [TextSafeArea.centre, .lowerThird])
    func lyricsGoWhereTheTextSafeAreaIs(area: TextSafeArea) throws {
        let w = 320, h = 180
        let ctx = try #require(Annotate.context(width: w, height: h))
        Annotate.drawLyrics(LyricsLayout.text, font: try #require(Annotate.lyricsFont(nil, size: CGFloat(h) * 0.06)),
                            centreY: LyricsLayout.centreY(area), in: ctx, width: w, height: h)
        let img = try #require(ctx.makeImage())
        // The brightest rows (rows from the top) are around the area's middle.
        let data = try #require(img.dataProvider?.data as Data?)
        var rows = [Double](repeating: 0, count: h)
        for y in 0..<h { for x in 0..<w { rows[y] += Double(data[y * img.bytesPerRow + x * 4]) } }
        let lit = rows.indices.filter { rows[$0] > 255 * 3 }
        let middle = Double(lit.first! + lit.last!) / 2 / Double(h)
        #expect(abs(middle - LyricsLayout.centreY(area)) < 0.04, "middle of the text at \(middle)")
        #expect(Double(lit.count) / Double(h) < 0.25, "two lines")
    }

    @Test func filmstripsAreGrids() throws {
        let tile = try #require(PNG.image([SIMD4<Float>](repeating: SIMD4(0.2, 0.3, 0.4, 1), count: 160 * 90), width: 160, height: 90))
        let six = try #require(Annotate.filmstrip((1...6).map { (tile, "\($0)") }, columns: 4))
        #expect(six.width == 4 * 160 + 3 * 2 && six.height == 2 * 90 + 2)
        let two = try #require(Annotate.filmstrip([(tile, "a"), (tile, "b")], columns: 4))
        #expect(two.width == 2 * 160 + 2 && two.height == 90)
    }
}
