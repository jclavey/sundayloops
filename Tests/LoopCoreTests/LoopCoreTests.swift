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
