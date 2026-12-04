import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import simd
@testable import LoopCore

// The project palette, the colours each setting takes from it, palettes from
// presets, seeds and images, the final grade's limits, and format version 3.

@Suite struct PaletteTests {
    let palette = ["#08111F", "#1C2B44", "#355979", "#A3824C", "#F7E3B1"].map { RGB(hex: $0)! }
    func hex(_ cs: [RGB]) -> [String] { cs.map(\.hex) }

    @Test func picksTakeTheRightColours() {
        #expect(hex(PalettePick.all.colors(from: palette, min: 2, max: 4)) == ["#08111F", "#1C2B44", "#355979", "#A3824C"])
        #expect(hex(PalettePick.darkest(2).colors(from: palette, min: 2, max: 4)) == ["#1C2B44", "#08111F"])
        #expect(hex(PalettePick.lightest(2).colors(from: palette, min: 1, max: 4)) == ["#F7E3B1", "#A3824C"])
        #expect(hex(PalettePick.darkAndLight.colors(from: palette, min: 2, max: 2)) == ["#08111F", "#F7E3B1"])
        #expect(hex(PalettePick.accent.colors(from: palette, min: 1, max: 1)) == ["#A3824C"])
        // Fitted to the setting: never more than max, padded to min.
        #expect(PalettePick.lightest(3).colors(from: palette, min: 1, max: 1).count == 1)
        #expect(PalettePick.darkest(1).colors(from: palette, min: 2, max: 4).count == 2)
        // The palette's order doesn't matter for picks by lightness.
        #expect(PalettePick.darkest(1).colors(from: palette.reversed(), min: 1, max: 1) == [palette[0]])
    }

    @Test func layersFollowThePaletteAndCanLetGo() throws {
        var c = LayerContent.linked(.snow)
        #expect(c.isLinked("colors"))
        #expect(c.colors("colors").isEmpty)
        #expect(hex(c.colors("colors", palette: palette)) == ["#F7E3B1", "#A3824C"])
        #expect(hex(c.resolved(palette: palette).colors("colors")) == ["#F7E3B1", "#A3824C"])
        // Letting go keeps the palette's colours, so nothing changes on screen.
        c.link("colors", false, palette: palette)
        #expect(!c.isLinked("colors") && hex(c.colors("colors")) == ["#F7E3B1", "#A3824C"])
        // Changing the background's type keeps following.
        let bg = LayerContent.linked(.gradient).converted(to: .solid)
        #expect(bg.isLinked("colors"))
        #expect(hex(bg.colors("colors", palette: palette)) == ["#08111F"])
    }

    @Test func paletteIsStoredAsAWord() throws {
        let p = Project(name: "P", layers: [Layer(.gradient, followingPalette: true), Layer(.snow, followingPalette: true)])
        let json = String(decoding: try p.jsonData(), as: UTF8.self)
        #expect(json.contains(#""colors" : "palette""#), "\(json)")
        let back = try ProjectFile.decode(try p.jsonData())
        #expect(back == p)
        #expect(back.layers.allSatisfy { $0.content.isLinked("colors") })
    }

    @Test func everyColourSettingCanFollowThePalette() {
        for t in LayerTypes.all {
            let c = LayerContent.linked(t)
            for spec in t.params {
                guard case .colors(let lo, let hi) = spec.kind else { continue }
                let cs = c.colors(spec.id, palette: palette)
                #expect((lo...hi).contains(cs.count), "\(t.id).\(spec.id)")
                #expect(spec.problem(with: .palette) == nil)
            }
        }
    }

    @Test func version2FilesUpgradeAndLookTheSame() throws {
        let v2: [String: Any] = [
            "version": 2, "name": "Old", "loop": ["variety": "balanced"],
            "export": ["resolution": "p1080", "fps": 60, "quality": "high"],
            "layers": [["id": UUID().uuidString, "name": "Background", "isVisible": true, "opacity": 1, "blendMode": "normal",
                        "seed": 1, "isLocked": false,
                        "content": ["type": "gradient", "settings": ["colors": ["#112233", "#000000"]]]]],
        ]
        let p = try ProjectFile.decode(try JSONSerialization.data(withJSONObject: v2))
        #expect(p.version == Project.currentVersion)
        #expect(p.palette == Palettes.standard.colors)
        #expect(p.grade.isNeutral)
        #expect(hex(p.layers[0].content.colors("colors")) == ["#112233", "#000000"], "keeps its own colours")
        #expect(String(decoding: try p.jsonData(), as: UTF8.self).contains(#""version" : \#(Project.currentVersion)"#))
        // The examples (version 2) still open.
        let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Examples")
        for f in try FileManager.default.contentsOfDirectory(atPath: examples.path) where f.hasSuffix(".json") {
            #expect(throws: Never.self) { try Project.load(from: examples.appending(path: f)) }
        }
    }

    @Test func gradeValuesMissingFromAFileTakeTheirDefaults() throws {
        let g = try JSONDecoder().decode(Grade.self, from: Data(#"{"vignette": 0.4}"#.utf8))
        #expect(g.vignette == 0.4 && g.brightness == 0 && g.tint == Grade().tint)
    }

    @Test func randomPalettesAreRepeatableDarkToLightAndInRange() {
        for seed in UInt32(1)...200 {
            let p = Palettes.random(seed: seed)
            #expect(p == Palettes.random(seed: seed))
            #expect(p.count == 5)
            let l = p.map { Oklab.fromRGB($0).x }
            #expect(l == l.sorted(), "seed \(seed): dark to light")
            #expect(l[0] < 0.2, "seed \(seed): a dark end for lyrics")
            for c in p {
                // In gamut: the hex round trip changes nothing much.
                let back = RGB(hex: c.hex)!
                #expect(abs(back.r - c.r) < 0.01 && abs(back.g - c.g) < 0.01 && abs(back.b - c.b) < 0.01, "seed \(seed): \(c)")
            }
        }
        #expect(Palettes.random(seed: 1) != Palettes.random(seed: 2))
        #expect(Palettes.random(seed: 5, scheme: .monochrome) != Palettes.random(seed: 5, scheme: .complementary))
    }

    @Test func builtInPalettesAreDarkToLight() {
        for p in Palettes.builtIn {
            #expect(Palettes.count.contains(p.colors.count), "\(p.id)")
            let l = p.colors.map { Oklab.fromRGB($0).x }
            #expect(l == l.sorted(), "\(p.id)")
        }
        #expect(Set(Palettes.builtIn.map(\.id)).count == Palettes.builtIn.count)
    }

    @Test func paletteFromAnImageFindsItsColours() throws {
        let colours: [(UInt8, UInt8, UInt8)] = [(10, 12, 30), (40, 80, 120), (200, 160, 60), (240, 230, 200), (120, 20, 30)]
        let w = 50, h = 10
        var px = [UInt8]()
        for _ in 0..<h { for x in 0..<w { let c = colours[x / 10]; px += [c.0, c.1, c.2, 255] } }
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let url = FileManager.default.temporaryDirectory.appending(path: "palette-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))

        let found = try Palettes.extract(from: url)
        #expect(found.count == 5)
        let l = found.map { Oklab.fromRGB($0).x }
        #expect(l == l.sorted())
        for c in colours {
            let want = Oklab.fromRGB(RGB(Double(c.0) / 255, Double(c.1) / 255, Double(c.2) / 255))
            let nearest = found.map { simd_distance(Oklab.fromRGB($0), want) }.min()!
            #expect(nearest < 0.04, "\(c) found as \(found.map(\.hex))")
        }
    }

    @Test func paletteAndGradeLimits() {
        var p = Project(name: "P", layers: [Layer(.gradient)])
        #expect(Limits.problems(in: p).isEmpty)
        p.palette = Array(palette.prefix(2))
        p.grade.vignette = 1.5
        let problems = Limits.problems(in: p).map(\.description)
        #expect(problems.contains { $0.hasPrefix("palette") && $0.contains("3 to 5") }, "\(problems)")
        #expect(problems.contains { $0.hasPrefix("grade › vignette") && $0.contains("0 to 1") }, "\(problems)")
    }
}


@Suite struct UserPaletteTests {
    func store() -> (UserPalettes, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "palettes-\(UUID().uuidString)")
        return (UserPalettes(folder: dir), dir)
    }

    @Test func saveListFindAndDelete() throws {
        let (s, dir) = store()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(s.list().isEmpty)
        let brand = ["#140A1E", "#3A1E4A", "#B8862E", "#F4E6C8"].map { RGB(hex: $0)! }
        try s.save(name: "CCD Christmas 2026", colors: brand)
        try s.save(name: "a/b", colors: Array(brand.prefix(3)))
        #expect(s.list().map(\.name) == ["a-b", "CCD Christmas 2026"])
        #expect(s.find("user/CCD Christmas 2026")?.colors == brand)
        #expect(s.find("ccd christmas 2026")?.colors == brand)
        #expect(s.find("Advent")?.id == "advent")
        #expect(s.all().count == Palettes.builtIn.count + 2)
        #expect(throws: PresetError.self) { try s.save(name: "CCD Christmas 2026", colors: brand) }
        try s.save(name: "CCD Christmas 2026", colors: Array(brand.prefix(3)), replace: true)
        #expect(s.find("CCD Christmas 2026")?.colors.count == 3)
        #expect(throws: PresetError.self) { try s.save(name: "Lent", colors: brand) }
        #expect(throws: PresetError.self) { try s.save(name: "Two", colors: Array(brand.prefix(2))) }
        #expect(throws: PresetError.self) { try s.save(name: "  ", colors: brand) }
        try s.delete(try #require(s.find("a-b")))
        #expect(s.list().map(\.name) == ["CCD Christmas 2026"])
        #expect(throws: PresetError.self) { try s.delete(Palettes.standard) }
    }

    @Test func newProjectsStartWithTheChosenPalette() throws {
        let (s, dir) = store()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(s.newProjectPalette == nil)
        let mine = try s.save(name: "Mine", colors: ["#101010", "#405060", "#E0D0B0"].map { RGB(hex: $0)! })
        try s.setNewProjectPalette(mine.id)
        #expect(s.newProjectPalette?.colors == mine.colors)
        #expect(!s.list().contains { $0.name == "new-projects" })
        try s.setNewProjectPalette("christmas")
        #expect(s.newProjectPalette?.id == "christmas")
        // A chosen palette that's gone means the standard one.
        try s.setNewProjectPalette(mine.id)
        try s.delete(mine)
        #expect(s.newProjectPalette == nil)
        try s.setNewProjectPalette(nil)
        #expect(s.newProjectPaletteID == nil)
    }

    @Test func theStarterFollowsAGivenPalette() {
        // Without one, the same as before (layer ids are new each time).
        let plain = Project.starter(), sample = Project.milestoneSample()
        #expect(plain.layers.map(\.content) == sample.layers.map(\.content) && plain.palette == sample.palette)
        let pal = Palettes.find("christmas")!.colors
        let p = Project.starter(palette: pal)
        #expect(p.palette == pal)
        for l in p.layers {
            for spec in l.content.type.params { if case .colors = spec.kind { #expect(l.content.isLinked(spec.id)) } }
        }
    }
}

@Suite struct VignetteColourTests {
    @Test func storedOnlyWhenNotBlack() throws {
        let e = JSONEncoder()
        #expect(!String(decoding: try e.encode(Grade()), as: UTF8.self).contains("vignetteColor"))
        for c in [VignetteColor.palette, .color(RGB(hex: "#1A0A2E")!)] {
            var g = Grade()
            g.vignetteColor = c
            #expect(try JSONDecoder().decode(Grade.self, from: try e.encode(g)) == g)
        }
        // Missing or unreadable: black.
        #expect(try JSONDecoder().decode(Grade.self, from: Data(#"{"vignette": 0.5}"#.utf8)).vignetteColor == .black)
        #expect(try JSONDecoder().decode(Grade.self, from: Data(#"{"vignetteColor": "mauve"}"#.utf8)).vignetteColor == .black)
    }

    @Test func followsThePalettesDarkest() {
        var g = Grade()
        g.vignetteColor = .palette
        let pal = ["#80F0F0", "#004000", "#FFFFFF"].map { RGB(hex: $0)! }
        #expect(g.vignetteRGB(palette: pal) == pal[1])
        #expect(Grade().vignetteRGB(palette: pal) == RGB(0, 0, 0))
    }
}
