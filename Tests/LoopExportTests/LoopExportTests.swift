import Foundation
import Testing
import LoopCore
import LoopRender
@testable import LoopExport

let renderer: Renderer = try! Renderer()

func tempURL(_ name: String) -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "LoopExportTests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appending(path: name)
}

func smallProject(fps: Int = 30, duration: Double = 3) -> Project {
    var p = Project.milestoneSample()
    p.duration = duration
    p.export.resolution = .p540
    p.export.fps = fps
    return p
}

@Suite(.serialized) struct ExportTests {
    @Test(arguments: [24, 25, 30, 50, 60])
    func exportHasRightFramesTimingAndJoin(fps: Int) throws {
        let p = smallProject(fps: fps, duration: 2.5)
        let url = tempURL("clip.mp4")
        let result = try Exporter(renderer: renderer).export(p, to: url)
        #expect(!result.encoderID.isEmpty)
        let r = try ExportVerifier.verify(url: url, project: p)
        #expect(r.width == 960 && r.height == 540)
        #expect(r.frameCount == LoopTiming(duration: 2.5, fps: fps).frameCount)
        #expect(r.timingOK, "\(r.summary)")
        #expect(r.keyframes.first == 0)
        #expect(r.joinOK, "\(r.summary)")
    }

    @Test func joinQualityMatchesTheRestWithPrimer() throws {
        let p = smallProject()
        let url = tempURL("clip.mp4")
        try Exporter(renderer: renderer).export(p, to: url)
        let r = try ExportVerifier.verify(url: url, project: p, renderer: renderer, compareToRender: true)
        let mean = r.psnr.reduce(0, +) / Double(r.psnr.count)
        // Frame 0 shouldn't be noticeably worse than average: no pulse at the loop point.
        #expect(r.psnr[0] > mean - 0.4, "\(r.summary)")
    }

    @Test func neverOverwritesSilently() throws {
        let url = tempURL("exists.mp4")
        try Data("keep me".utf8).write(to: url)
        #expect(throws: ExportError.self) { try Exporter(renderer: renderer).export(smallProject(), to: url) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "keep me")
    }

    @Test func cancelRemovesPartialFile() throws {
        let url = tempURL("cancel.mp4")
        #expect(throws: ExportError.self) {
            try Exporter(renderer: renderer).export(smallProject(), to: url) { $0 < 0.3 }
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func bitrateStaysNearTarget() throws {
        // Grain and motion at 540p30: size should stay at or under the bitrate budget (plus container overhead).
        let p = smallProject(duration: 4)
        let url = tempURL("size.mp4")
        try Exporter(renderer: renderer).export(p, to: url)
        let r = try ExportVerifier.verify(url: url, project: p)
        let budget = Double(p.export.bitrate) * 4 / 8
        #expect(Double(r.fileBytes) < budget * 1.1, "\(r.fileBytes) bytes vs budget \(Int(budget))")
    }
}
