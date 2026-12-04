import Foundation
import Testing
@testable import LoopCore

// Randomise (the pure part), presets and the text-safe settings.

@Suite struct RandomiserTests {
    func stack() -> Project {
        Project(name: "R", layers: [
            Layer(.mesh, name: "Background", seed: 3, followingPalette: true),
            Layer(.aurora, seed: 4, followingPalette: true),
            Layer(.snow, seed: 5),
            Layer(.streaks, seed: 6),
        ])
    }

    @Test func sameSeedSameResult() {
        let p = stack()
        for s in RandomStrength.allCases {
            #expect(Randomiser.variation(of: p, seed: 9, strength: s) == Randomiser.variation(of: p, seed: 9, strength: s))
            #expect(Randomiser.variation(of: p, seed: 9, strength: s) != Randomiser.variation(of: p, seed: 10, strength: s))
        }
    }

    @Test func lockedLayersAreLeftAlone() {
        var p = stack()
        p.layers[1].isLocked = true
        for seed in UInt32(1)...20 {
            let v = Randomiser.variation(of: p, seed: seed, strength: .bold)
            #expect(v.layers[1] == p.layers[1])
            #expect(v.layers.map(\.id) == p.layers.map(\.id))
        }
    }

    @Test func oneLayerChangesOnlyThatLayer() {
        let p = stack()
        let v = Randomiser.variation(of: p, seed: 7, strength: .bold, scope: .layer(p.layers[2].id))
        #expect(v.layers[2] != p.layers[2])
        #expect(v.palette == p.palette)
        for i in [0, 1, 3] { #expect(v.layers[i] == p.layers[i]) }
        // The layer gets the same result as it does when the whole project is randomised.
        #expect(v.layers[2] == Randomiser.variation(of: p, seed: 7, strength: .bold).layers[2])
    }

    @Test func imageSourcesAreKept() {
        // A choice that shows or hides an image (morph's source) never
        // changes, even at bold, while its other choices still can.
        var p = stack()
        p.layers.append(Layer(.morph, seed: 8))
        var withImage = p
        withImage.layers[4].content["source"] = .choice("image")
        withImage.layers[4].content["image"] = .choice("lake.jpg")
        for seed in UInt32(1)...40 {
            #expect(Randomiser.variation(of: p, seed: seed, strength: .bold).layers[4].content.choice("source") == "colors")
            let v = Randomiser.variation(of: withImage, seed: seed, strength: .bold).layers[4].content
            #expect(v.choice("source") == "image" && v.image("image") == "lake.jpg")
        }
        let picture = Project(name: "P", layers: [Layer(.mesh, name: "Background"), Layer(.picture, seed: 2)])
        let fits = Set((UInt32(1)...40).map { Randomiser.variation(of: picture, seed: $0, strength: .bold).layers[1].content.choice("fit") })
        #expect(fits.count == 2)
    }

    @Test func valuesStayInRangeAndStillStaysStill() {
        var p = stack()
        p.layers[1].content.set("speed", 0) // aurora still
        for s in RandomStrength.allCases {
            for seed in UInt32(1)...40 {
                let v = Randomiser.variation(of: p, seed: seed, strength: s)
                #expect(Limits.problems(in: v).filter { !$0.path.contains("speed") }.isEmpty, "\(s) \(seed)")
                #expect(v.layers[1].content.number("speed") == 0)
                #expect(v.layers[0].opacity == 1 && v.layers[0].blendMode == .normal)
                for l in v.layers.dropFirst() { #expect((0.25...1).contains(l.opacity)) }
                // Counts stay whole.
                #expect(v.layers[0].content.number("points").rounded() == v.layers[0].content.number("points"))
            }
        }
    }

    @Test func strongerMovesFurther() {
        let p = stack()
        func distance(_ s: RandomStrength) -> Double {
            var total = 0.0
            for seed in UInt32(1)...30 {
                let v = Randomiser.variation(of: p, seed: seed, strength: s)
                for (a, b) in zip(p.layers, v.layers) {
                    for spec in a.content.type.params {
                        guard case .number(let r, _) = spec.kind, spec.id != a.content.type.motion.speedParamID else { continue }
                        total += abs(a.content.number(spec.id) - b.content.number(spec.id)) / (r.upperBound - r.lowerBound)
                    }
                }
            }
            return total
        }
        let subtle = distance(.subtle), balanced = distance(.balanced), bold = distance(.bold)
        #expect(subtle < balanced && balanced < bold, "\(subtle) \(balanced) \(bold)")
    }

    @Test func paletteChangesWithStrength() {
        let p = stack()
        #expect(Randomiser.variation(of: p, seed: 2, strength: .subtle).palette == p.palette)
        let balanced = Randomiser.variation(of: p, seed: 2, strength: .balanced).palette
        #expect(balanced != p.palette)
        // Balanced turns hues: lightness stays close.
        for (a, b) in zip(p.palette, balanced) { #expect(abs(Oklab.fromRGB(a).x - Oklab.fromRGB(b).x) < 0.03) }
        #expect(Randomiser.variation(of: p, seed: 2, strength: .bold).palette.count == 5)
    }
}

@Suite struct PresetTests {
    @Test func builtInPresetsAreValid() {
        #expect((12...15).contains(Presets.builtIn.count))
        #expect(Set(Presets.builtIn.map(\.id)).count == Presets.builtIn.count)
        for preset in Presets.builtIn {
            let p = preset.project
            #expect(Limits.problems(in: p).isEmpty, "\(preset.id): \(Limits.problems(in: p))")
            #expect(Presets.groups.contains(preset.group))
            #expect(!preset.summary.isEmpty)
            // Everything follows the palette, so changing it recolours the preset.
            for l in p.layers {
                for spec in l.content.type.params where { if case .colors = spec.kind { true } else { false } }() {
                    #expect(l.content.isLinked(spec.id), "\(preset.id) \(l.name) \(spec.id)")
                }
            }
        }
    }

    @Test func newProjectHasNewIDsAndTheName() throws {
        let preset = try #require(Presets.find("midnight-silk"))
        let a = preset.newProject(), b = preset.newProject()
        #expect(a.name == "Midnight silk")
        #expect(Set(a.layers.map(\.id)).isDisjoint(with: b.layers.map(\.id)))
        var c = b; for i in c.layers.indices { c.layers[i].id = a.layers[i].id }
        #expect(a == c)
    }

    @Test func userPresetsSaveListAndDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "presets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UserPresets(folder: dir)
        let project = Presets.builtIn[0].newProject()
        try store.save(project: project, name: "My look", thumbnailPNG: nil, images: nil)
        try store.save(layer: project.layers[1], palette: project.palette, name: "My silk", thumbnailPNG: nil, images: nil)
        #expect(throws: PresetError.self) { try store.save(project: project, name: "My look", thumbnailPNG: nil, images: nil) }
        #expect(throws: PresetError.self) {
            try store.save(layer: Layer(.mesh), palette: project.palette, name: "bg", thumbnailPNG: nil, images: nil)
        }
        let list = store.list()
        #expect(list.map(\.id) == ["user/project/My look", "user/layer/My silk"])
        let look = try #require(store.find("user/project/My look"))
        #expect(look.newProject().layers.map(\.content) == project.layers.map(\.content))
        let layer = try #require(store.find("user/layer/My silk")?.newLayer())
        #expect(layer.content == project.layers[1].content && layer.id != project.layers[1].id)
        try store.delete(look)
        #expect(store.list().count == 1)
        #expect(UserPresets.fileName(" ../a/b:c ") == "-a-b-c")
    }
}

@Suite struct TextSafeTests {
    @Test func storedAndDefaults() throws {
        var g = Grade()
        #expect(g.isNeutral && !g.dimsText)
        g.textSafe = .lowerThird
        #expect(!g.isNeutral)
        g.textSafeAmount = 0
        #expect(g.isNeutral)
        g.textSafeAmount = 0.7
        let back = try JSONDecoder().decode(Grade.self, from: JSONEncoder().encode(g))
        #expect(back == g)
        // Older files have neither; an unknown area is off.
        let old = try JSONDecoder().decode(Grade.self, from: Data(#"{"vignette": 0.2, "textSafe": "somewhere"}"#.utf8))
        #expect(old.textSafe == .off && old.textSafeAmount == 0.5 && old.vignette == 0.2)
    }

    @Test func amountIsLimited() {
        var p = Project(name: "T", layers: [Layer(.solid)])
        p.grade.textSafeAmount = 1.5
        #expect(Limits.problems(in: p).map(\.path) == ["grade › textSafeAmount"])
    }
}
