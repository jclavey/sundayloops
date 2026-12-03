import Foundation
import Testing
@testable import LoopCore

@Suite struct ColorTests {
    @Test func hexRoundTrip() {
        let c = RGB(hex: "#CEA753")!
        #expect(c.hex == "#CEA753")
        #expect(RGB(hex: "nope") == nil)
    }

    @Test func oklabRoundTrip() {
        for hex in ["#000000", "#FFFFFF", "#CEA753", "#3374B0", "#26292E", "#0E1A2B"] {
            let c = RGB(hex: hex)!
            let back = Oklab.toRGB(Oklab.fromRGB(c))
            #expect(abs(back.r - c.r) < 1e-6 && abs(back.g - c.g) < 1e-6 && abs(back.b - c.b) < 1e-6, "\(hex)")
        }
    }
}

@Suite struct HashTests {
    @Test func knownValues() {
        // Pinned so any change to the hash (which would change every design) is noticed.
        #expect(LoopHash.mix(0) == 0)
        #expect(LoopHash.mix(1) == 0x6889_90C0)
        #expect(LoopHash.hash(1, 2, 3, 4) == 0x934A_DDD8)
        #expect(LoopHash.hash(1, 2, 3, 4) != LoopHash.hash(1, 2, 4, 3))
    }

    @Test func unitIsInRange() {
        for i in 0..<10_000 {
            let u = LoopHash.unit(LoopHash.hash(UInt32(i), 99))
            #expect(u >= 0 && u < 1)
        }
    }
}

@Suite struct TimingTests {
    @Test func wholeFrames() {
        let t = LoopTiming(duration: 18.01, fps: 60)
        #expect(t.frameCount == 1081)
        #expect(t.phase(ofFrame: 0) == 0)
        #expect(t.phase(ofFrame: t.frameCount) == 1)
    }

    @Test(arguments: ExportSettings.frameRates)
    func timescaleDividesEveryFrameRate(fps: Int) {
        #expect(600 % fps == 0)
        #expect(LoopTiming(fps: fps, frameCount: 10).ticksPerFrame * Int64(fps) == 600)
    }

    @Test func wanderRadiusKeepsSpeed() {
        let r1 = Wander.radius(speed: 0.1, duration: 10)
        let r2 = Wander.radius(speed: 0.1, duration: 20)
        #expect(abs(2 * .pi * r1 - 1.0) < 1e-12)
        #expect(abs(r2 / r1 - 2) < 1e-12)
    }
}

@Suite struct ExportSettingsTests {
    @Test func bitrates() {
        var s = ExportSettings()
        #expect(s.bitrate == 25_000_000)
        s.quality = .standard
        #expect(s.bitrate == 15_000_000)
        s.quality = .maximum
        #expect(s.bitrate == 40_000_000)
        s.quality = .high
        s.fps = 30
        #expect(s.bitrate < 25_000_000 && s.bitrate > 12_500_000)
    }

    @Test func twentySecondHighIsAbout63MB() {
        let mb = Double(ExportSettings().estimatedBytes(duration: 20)) / 1_000_000
        #expect(abs(mb - 62.5) < 1)
    }

    @Test func fileName() {
        let s = ExportSettings()
        #expect(s.fileName(projectName: "Advent Glow", duration: 18) == "Advent Glow 1080p60 18s.mp4")
        #expect(s.fileName(projectName: "A", duration: 18.5) == "A 1080p60 18.5s.mp4")
    }
}

@Suite struct ProjectTests {
    @Test func jsonRoundTrip() throws {
        let p = Project.milestoneSample()
        let back = try JSONDecoder().decode(Project.self, from: p.jsonData())
        #expect(back == p)
    }

    @Test func coloursAreHexInJSON() throws {
        let s = String(decoding: try Project.milestoneSample().jsonData(), as: UTF8.self)
        #expect(s.contains("\"#CEA753\""))
    }
}

// MARK: - Loop solver

@Suite struct SolverTests {
    @Test func oneLayerFitsTheFewestCyclesInRange() {
        // A 7s cycle: 3 cycles (2 would need 13.3 to 14.7s, below the range),
        // at 21s, which keeps its speed exactly.
        let s = LoopSolver.solve(periods: [7], fps: 60)
        #expect(s.frameCount == 1260)
        #expect(s.cycles == [3])
        #expect(abs(s.speedRatios[0] - 1) < 1e-12)
    }

    @Test func exactFitBeatsTheEdgeOfTolerance() {
        // A 20s cycle: 19.05s would fit at +5%, but 20s fits exactly.
        let s = LoopSolver.solve(periods: [20], fps: 60)
        #expect(s.frameCount == 1200 && s.cycles == [1])
    }

    @Test(arguments: Variety.allCases, ExportSettings.frameRates)
    func commonSpeedsFitInRange(variety: Variety, fps: Int) {
        let lo = Int((variety.range.lowerBound * Double(fps)).rounded())
        let hi = Int((variety.range.upperBound * Double(fps)).rounded())
        for period in stride(from: 1.5, through: 12, by: 0.37) {
            let s = LoopSolver.solve(periods: [period], fps: fps, variety: variety)
            #expect(s.worstError <= LoopSolver.tolerance + 1e-9, "period \(period)")
            #expect(s.frameCount >= lo, "period \(period)")
            if s.frameCount > hi {
                // Only allowed when nothing in the range fits (e.g. 6.3-7.6s cycles for Shorter).
                let anyInRange = (lo...hi).contains { LoopSolver.evaluate([period], frameCount: $0, fps: fps).worstError <= LoopSolver.tolerance + 1e-9 }
                #expect(!anyInRange, "period \(period): skipped a fit in range")
            } else {
                // The fewest cycles that fit in the range.
                let fewest = (lo...hi).map { LoopSolver.evaluate([period], frameCount: $0, fps: fps) }
                    .first { $0.worstError <= LoopSolver.tolerance + 1e-9 }
                #expect(s.cycles == fewest?.cycles, "period \(period)")
            }
        }
    }

    @Test func conflictingSpeedsStillFit() {
        let s = LoopSolver.solve(periods: [7, 11, 4.3], fps: 30)
        #expect(s.worstError <= LoopSolver.tolerance + 1e-9, "\(s)")
        #expect(s.frameCount <= 60 * 30)
    }

    @Test func noFitInRangeSearchesLonger() {
        // 9s and 23s: nothing in 16-24s keeps both within 5%; 2 x 23 = 46 ≈ 5 x 9 does.
        let s = LoopSolver.solve(periods: [9, 23], fps: 60)
        let d = Double(s.frameCount) / 60
        #expect(d > Variety.balanced.range.upperBound && d <= 46)
        #expect(s.cycles == [5, 2])
        #expect(s.worstError <= LoopSolver.tolerance + 1e-9, "\(s)")
    }

    @Test func verySlowSpeedUsesClosestFitAndIsMarked() {
        let s = LoopSolver.solve(periods: [200], fps: 60)
        #expect(s.frameCount == 3600)  // the longest allowed is closest
        #expect(s.cycles == [1])
        #expect(s.worstError > LoopSolver.tolerance)
    }

    @Test func neverPassesTheHardLimit() {
        var state: UInt32 = 1
        for _ in 0..<200 {
            let periods = (0..<3).map { _ -> Double in
                state = LoopHash.mix(state &+ 1)
                return 0.5 + LoopHash.unit(state) * 70
            }
            let s = LoopSolver.solve(periods: periods, fps: 25, variety: .longer)
            #expect(s.frameCount <= 60 * 25 && s.frameCount >= 25)
            #expect(s.cycles.allSatisfy { $0 >= 1 })
        }
    }

    @Test func lockedLengthIsKeptAndSpeedsAdjusted() {
        let s = LoopSolver.solve(periods: [7], fps: 60, lockedDuration: 18)
        #expect(s.frameCount == 1080)
        #expect(s.cycles == [3])  // 18 / 7 = 2.57
        #expect(abs(s.speedRatios[0] - 21.0 / 18.0) < 1e-12)
        #expect(LoopSolver.solve(periods: [], fps: 30, lockedDuration: 12.34).frameCount == 370)
        #expect(LoopSolver.solve(periods: [], fps: 30, lockedDuration: 600).frameCount == 1800)
    }

    @Test(arguments: Variety.allCases)
    func wanderOnlyOrStillUsesTarget(variety: Variety) {
        var p = Project.milestoneSample()  // still gradient + wander morph
        p.loop.variety = variety
        #expect(p.loopPlan().duration == variety.target)
        #expect(p.loopPlan().cycles.isEmpty)
    }

    @Test func planMarksAdjustedLayers() {
        var p = Project.milestoneSample()
        var g = LayerContent(.gradient)
        g.set("rotationSpeed", 1)  // 360s per turn: far too slow for 60s
        p.layers[0].content = g
        let plan = p.loopPlan()
        #expect(plan.isAdjusted(p.layers[0].id))
        #expect(!plan.isAdjusted(p.layers[1].id))
        #expect(plan.cycles(for: p.layers[0].id) == 1)
    }

    @Test func hiddenLayersStillCount() {
        var p = Project.milestoneSample()
        var g = LayerContent(.gradient)
        g.set("rotationSpeed", 360.0 / 7)
        p.layers[0].content = g
        let before = p.loopPlan()
        p.layers[0].isVisible = false
        #expect(p.loopPlan() == before)
    }
}

// MARK: - Project files

@Suite struct ProjectFileTests {
    static let version1JSON = """
    {
      "duration" : 10,
      "export" : { "fps" : 60, "quality" : "high", "resolution" : "p1080" },
      "layers" : [
        { "blendMode" : "normal",
          "content" : { "gradient" : { "_0" : { "angle" : 90, "centerX" : 0, "centerY" : 0,
            "colors" : [ "#0E1A2B", "#020305" ], "kind" : "radial", "radius" : 0.9, "turns" : -2 } } },
          "id" : "FDF8B7F4-DE98-413B-B04F-662C819093FD", "isVisible" : true, "name" : "Background", "opacity" : 1, "seed" : 1 },
        { "blendMode" : "screen",
          "content" : { "morph" : { "_0" : { "colors" : [ "#000000", "#355979", "#CEA753" ],
            "contrast" : 1, "scale" : 1.6, "speed" : 0.05, "warp" : 0.8 } } },
          "id" : "9B71859A-916E-477E-9355-F146D5A5E15F", "isVisible" : true, "name" : "Morphing colour", "opacity" : 0.55, "seed" : 7 }
      ],
      "name" : "Milestone 1 sample",
      "version" : 1
    }
    """

    func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appending(path: "LoopCoreTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func version1Upgrades() throws {
        let p = try ProjectFile.decode(Data(Self.version1JSON.utf8))
        #expect(p.version == Project.currentVersion)
        #expect(p.name == "Milestone 1 sample")
        #expect(p.loop.lockedDuration == 10)
        #expect(p.layers.count == 2)
        #expect(p.layers.allSatisfy { !$0.isLocked })
        let g = p.layers[0].content, m = p.layers[1].content
        #expect(g.type.id == "gradient" && m.type.id == "morph")
        #expect(g.choice("kind") == "radial" && g.number("rotationSpeed") == -72)
        #expect(m.number("speed") == 0.05 && m.colors("colors").count == 3)
        #expect(p.layers[1].blendMode == .screen && p.layers[1].opacity == 0.55 && p.layers[1].seed == 7)
        // Same motion as before: exactly 2 turns in the 10s loop.
        let plan = p.loopPlan()
        #expect(plan.timing.frameCount == 600)
        #expect(plan.cycles(for: p.layers[0].id) == 2)
        #expect(!plan.isAdjusted(p.layers[0].id))
    }

    @Test func newerVersionIsRefused() {
        #expect(throws: ProjectFileError.tooNew(99)) {
            try ProjectFile.decode(Data(#"{"version": 99}"#.utf8))
        }
    }

    @Test func packageRoundTrip() throws {
        var p = Project.milestoneSample()
        p.layers[1].isLocked = true
        p.loop = LoopSettings(variety: .longer, lockedDuration: nil)
        let url = tempDir().appending(path: "Advent Glow.mbg")
        try ProjectFile.save(p, to: url, thumbnailPNG: Data([1, 2, 3]))
        #expect(try ProjectFile.load(from: url) == p)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue)
        #expect(FileManager.default.fileExists(atPath: url.appending(path: "assets").path))
        #expect(try Data(contentsOf: url.appending(path: "thumbnail.png")) == Data([1, 2, 3]))
    }

    @Test func savingAgainKeepsAssetsAndLeavesNoStagingFiles() throws {
        let dir = tempDir()
        let url = dir.appending(path: "P.mbg")
        var p = Project.milestoneSample()
        try ProjectFile.save(p, to: url)
        try Data("img".utf8).write(to: url.appending(path: "assets/a.png"))
        p.name = "Changed"
        try ProjectFile.save(p, to: url, assetsFrom: url)
        #expect(try ProjectFile.load(from: url).name == "Changed")
        #expect(try Data(contentsOf: url.appending(path: "assets/a.png")) == Data("img".utf8))
        // Save As elsewhere carries the assets.
        let copy = dir.appending(path: "Q.mbg")
        try ProjectFile.save(p, to: copy, assetsFrom: url)
        #expect(FileManager.default.fileExists(atPath: copy.appending(path: "assets/a.png").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["P.mbg", "Q.mbg"])
    }

    @Test func bareJSONRoundTrip() throws {
        let url = tempDir().appending(path: "p.json")
        let p = Project.milestoneSample()
        try ProjectFile.save(p, to: url)
        #expect(try ProjectFile.load(from: url) == p)
    }

    @Test func layerContentIsTaggedInJSON() throws {
        let s = String(decoding: try Project.milestoneSample().jsonData(), as: UTF8.self)
        #expect(s.contains("\"type\" : \"morph\""))
        #expect(!s.contains("_0"))
    }
}

// MARK: - Layer stack

@Suite struct LayerStackTests {
    func stack(_ n: Int) -> Project {
        var p = Project(name: "S", layers: [Layer(name: "BG", content: LayerContent(.gradient))])
        for i in 1...n { p.layers.append(Layer(name: "L\(i)", content: LayerContent(.morph))) }
        return p
    }
    func names(_ p: Project) -> [String] { p.layers.map(\.name) }

    @Test func addGoesAboveSelectionOrOnTop() {
        var p = stack(2)
        p.addLayer(Layer(name: "A", content: LayerContent(.morph)), above: p.layers[1].id)
        #expect(names(p) == ["BG", "L1", "A", "L2"])
        p.addLayer(Layer(name: "B", content: LayerContent(.morph)))
        #expect(names(p) == ["BG", "L1", "A", "L2", "B"])
        p.addLayer(Layer(name: "C", content: LayerContent(.morph)), above: p.layers[0].id)
        #expect(names(p) == ["BG", "C", "L1", "A", "L2", "B"])
    }

    @Test func backgroundCantBeRemovedOrMoved() {
        var p = stack(2)
        #expect(p.removeLayer(p.layers[0].id) == nil)
        p.moveLayer(p.layers[0].id, by: 1)
        p.moveLayer(p.layers[1].id, by: -1)
        #expect(names(p) == ["BG", "L1", "L2"])
        #expect(p.duplicateLayer(p.layers[0].id) == nil)
        #expect(!p.canMove(p.layers[1].id, by: -1) && p.canMove(p.layers[1].id, by: 1))
    }

    @Test func removeSelectsTheLayerBelow() {
        var p = stack(3)
        let next = p.removeLayer(p.layers[2].id)
        #expect(next == p.layers[1].id)
        #expect(names(p) == ["BG", "L1", "L3"])
    }

    @Test func duplicateGetsANewIdAbove() {
        var p = stack(2)
        let id = p.duplicateLayer(p.layers[1].id)
        #expect(names(p) == ["BG", "L1", "L1 copy", "L2"])
        #expect(id == p.layers[2].id && id != p.layers[1].id)
        #expect(p.layers[2].content == p.layers[1].content)
    }

    @Test func moveClampsAboveBackground() {
        var p = stack(3)
        p.moveLayer(p.layers[3].id, by: -10)
        #expect(names(p) == ["BG", "L3", "L1", "L2"])
        p.moveLayer(p.layers[1].id, by: 10)
        #expect(names(p) == ["BG", "L1", "L2", "L3"])
    }

    @Test func dragInTopDownListMapsToStack() {
        // The list shows L3, L2, L1 (top first); the background isn't a row.
        var p = stack(3)
        p.moveLayers(fromTopDownOffsets: [0], toTopDownOffset: 3)  // L3 to the bottom row
        #expect(names(p) == ["BG", "L3", "L1", "L2"])
        p.moveLayers(fromTopDownOffsets: [2], toTopDownOffset: 0)  // bottom row (L3) to the top
        #expect(names(p) == ["BG", "L1", "L2", "L3"])
        p.moveLayers(fromTopDownOffsets: [1], toTopDownOffset: 1)  // no change
        #expect(names(p) == ["BG", "L1", "L2", "L3"])
        p.moveLayers(fromTopDownOffsets: [0, 1], toTopDownOffset: 3)  // L3, L2 below L1
        #expect(names(p) == ["BG", "L2", "L3", "L1"])
    }
}

// MARK: - Undo

@Suite struct UndoTests {
    final class Box { var value = 0 }

    func make() -> (Box, SnapshotUndo<Int>, UndoManager) {
        let box = Box()
        let um = UndoManager()
        um.groupsByEvent = false
        let u = SnapshotUndo(undoManager: um, read: { box.value }, write: { box.value = $0 })
        return (box, u, um)
    }

    func set(_ box: Box, _ u: SnapshotUndo<Int>, _ v: Int, at t: Double) {
        let old = box.value
        box.value = v
        u.didChange(from: old, now: Date(timeIntervalSinceReferenceDate: t))
    }

    @Test func rapidChangesMergeIntoOneStep() {
        let (box, u, um) = make()
        for (i, v) in [1, 2, 3, 4].enumerated() { set(box, u, v, at: Double(i) * 0.1) }
        set(box, u, 10, at: 5)
        um.undo()
        #expect(box.value == 4)
        um.undo()
        #expect(box.value == 0)
        #expect(!um.canUndo)
        um.redo()
        #expect(box.value == 4)
        um.redo()
        #expect(box.value == 10)
    }

    @Test func breakMergeStartsANewStep() {
        let (box, u, um) = make()
        set(box, u, 1, at: 0)
        u.breakMerge()
        set(box, u, 2, at: 0.1)
        um.undo()
        #expect(box.value == 1)
    }

    @Test func undoIsNotRecordedAsAChange() {
        let (box, u, um) = make()
        set(box, u, 1, at: 0)
        set(box, u, 2, at: 10)
        um.undo()
        #expect(box.value == 1)
        // A new change after undo clears redo and is its own step.
        set(box, u, 5, at: 10.1)
        #expect(!um.canRedo)
        um.undo()
        #expect(box.value == 1)
        um.undo()
        #expect(box.value == 0)
    }
}

// MARK: - Layer type declarations

@Suite struct LayerTypeTests {
    @Test func idsAreUnique() {
        let ids = LayerTypes.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(LayerTypes.all.map(\.shader)).count == ids.count)
    }

    @Test(arguments: LayerTypes.all.map(\.id))
    func declarationIsConsistent(id: String) throws {
        let type = try #require(LayerTypes.find(id))
        #expect(Set(type.params.map(\.id)).count == type.params.count, "duplicate setting ids")
        for p in type.params {
            #expect(p.conform(p.defaultValue) == p.defaultValue, "\(p.id): default has the wrong kind")
            #expect(p.clamp(p.defaultValue) == p.defaultValue, "\(p.id): default is outside its range")
            if let w = p.visibleWhen {
                let dep = try #require(type.param(w.param), "\(p.id) depends on missing \(w.param)")
                guard case .choice(let choices) = dep.kind else { Issue.record("\(w.param) isn't a choice"); continue }
                #expect(w.values.allSatisfy { v in choices.contains { $0.id == v } }, "\(p.id): unknown choice value")
            }
        }
        if let speed = type.motion.speedParamID {
            let spec = try #require(type.param(speed), "motion speed \(speed) isn't a setting")
            switch spec.kind {
            case .number, .signedSpeed: break
            default: Issue.record("motion speed \(speed) isn't a number")
            }
        }
        #expect(type.canBeBackground || type.canBeOverlay)
    }

    @Test func atLeastOneBackgroundType() {
        #expect(LayerTypes.all.contains { $0.canBeBackground })
    }
}

@Suite struct LayerContentTests {
    func decode(_ json: String) throws -> LayerContent {
        try JSONDecoder().decode(LayerContent.self, from: Data(json.utf8))
    }

    @Test func missingSettingsTakeDefaultsAndUnknownOnesAreDropped() throws {
        let c = try decode(#"{"type": "morph", "settings": {"scale": 2.5, "sparkle": 9}}"#)
        #expect(c.number("scale") == 2.5)
        #expect(c.number("warp") == LayerContent(.morph).number("warp"))
        #expect(c["sparkle"] == nil)
    }

    @Test func wrongKindFallsBackToDefault() throws {
        let c = try decode(##"{"type": "gradient", "settings": {"kind": "spiral", "angle": "steep", "colors": ["#FFFFFF"]}}"##)
        #expect(c.choice("kind") == "linear")
        #expect(c.number("angle") == 90)
        #expect(c.colors("colors").count == 2)  // padded to the minimum
    }

    @Test func numbersFromFilesArentClamped() throws {
        let c = try decode(#"{"type": "gradient", "settings": {"rotationSpeed": -72}}"#)
        #expect(c.number("rotationSpeed") == -72)
    }

    @Test func unknownTypeIsAnError() {
        #expect(throws: DecodingError.self) { try decode(#"{"type": "hologram"}"#) }
    }

    @Test func clampKeepsToRanges() throws {
        let speed = try #require(LayerType.gradient.param("rotationSpeed"))
        #expect(speed.clamp(.number(100)) == .number(36))
        #expect(speed.clamp(.number(-2)) == .number(-6))
        #expect(speed.clamp(.number(0)) == .number(0))
        let colors = try #require(LayerType.morph.param("colors"))
        #expect(colors.clamp(.colors(Array(repeating: RGB(1, 1, 1), count: 6))) == .colors(Array(repeating: RGB(1, 1, 1), count: 4)))
    }

    @Test func motionFollowsTheDeclaration() {
        var g = LayerContent(.gradient)
        #expect(g.motion == .still)
        g.set("rotationSpeed", -18)
        #expect(g.motion == .cyclic(period: 20))
        #expect(g.signedCycles(3) == -3)
        var m = LayerContent(.morph)
        #expect(m.motion == .wander)
        m.set("speed", 0)
        #expect(m.motion == .still)
        // Lifetimes keep running at speed 0, and fit any length.
        var e = LayerContent(.embers)
        #expect(e.motion == .lifetimes && LayerType.embers.motion.loopStyle == .lifetimes)
        e.set("speed", 0)
        #expect(e.motion == .lifetimes)
        #expect(e.signedCycles(3) == 0)
    }

    @Test func lifetimeLayersDontSetTheLength() {
        // Snow's speed sets whole frame heights per loop; embers don't count.
        var p = Project(name: "P", layers: [Layer(name: "BG", content: LayerContent(.solid))])
        p.layers.append(Layer(name: "Embers", content: LayerContent(.embers)))
        #expect(p.loopPlan(fps: 30).cycles.isEmpty)
        var snow = LayerContent(.snow)
        snow.set("speed", 0.15)
        p.layers.append(Layer(name: "Snow", content: snow))
        let plan = p.loopPlan(fps: 30)
        #expect(plan.cycles.count == 1)
        #expect(Double(plan.cycles(for: p.layers[2].id)) == (0.15 * plan.duration).rounded())
    }

    @Test func particleSettingsSaveAndReload() throws {
        var p = Project(name: "P", layers: [Layer(name: "BG", content: LayerContent(.solid))])
        var e = LayerContent(.embers)
        e.set("lifetime", 5.5)
        e.set("twinkle", 0.9)
        p.layers.append(Layer(name: "Embers", content: e))
        p.layers.append(Layer(name: "Snow", content: LayerContent(.snow)))
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        #expect(back == p)
    }

    @Test func visibilityFollowsChoices() throws {
        var g = LayerContent(.gradient)
        let angle = try #require(LayerType.gradient.param("angle")), radius = try #require(LayerType.gradient.param("radius"))
        #expect(g.isVisible(angle) && !g.isVisible(radius))
        g.set("kind", "radial")
        #expect(!g.isVisible(angle) && g.isVisible(radius))
    }
}
