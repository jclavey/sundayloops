import AppKit
import Foundation
import LoopCore
import LoopExport
import LoopRender
import Observation
import QuartzCore

@MainActor @Observable
final class AppModel {
    var project = Project.milestoneSample()
    var selectedLayerID: UUID?

    // Playback
    var isPlaying = true
    var checkSeam = false
    /// Phase shown while paused, and where playback resumes from.
    var pausedPhase = 0.0
    @ObservationIgnored private var playStart = CACurrentMediaTime()
    @ObservationIgnored private var playStartPhase = 0.0
    var previewHeight = 540

    // Export
    var showExport = false
    var export = ExportState()

    let renderer: Renderer?
    let setupError: String?

    init() {
        do {
            renderer = try Renderer()
            setupError = nil
        } catch {
            renderer = nil
            setupError = "\(error)"
        }
        selectedLayerID = project.layers.last?.id
    }

    var timing: LoopTiming { LoopTiming(duration: project.duration, fps: project.export.fps) }

    var gpuWarning: String? {
        guard let d = renderer?.device else { return nil }
        return GPU.isSlowGPU(d) ? "Using \(d.name), the slower integrated GPU. Preview and export will be slow." : nil
    }

    // MARK: Phase

    /// The phase to show now. Pure function of the clock: nothing accumulates.
    func currentPhase(now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let d = timing.duration
        guard isPlaying else { return pausedPhase }
        let elapsed = now - playStart
        if checkSeam {
            // Last second, then first second, repeated.
            let window = min(1.0, d / 2)
            let t = elapsed.truncatingRemainder(dividingBy: 2 * window) - window
            return (t / d + 1).truncatingRemainder(dividingBy: 1)
        }
        return (playStartPhase + elapsed / d).truncatingRemainder(dividingBy: 1)
    }

    func togglePlay() {
        if isPlaying {
            pausedPhase = currentPhase()
            isPlaying = false
        } else {
            playStartPhase = pausedPhase
            playStart = CACurrentMediaTime()
            isPlaying = true
        }
    }

    func scrub(to phase: Double) {
        isPlaying = false
        checkSeam = false
        pausedPhase = phase
    }

    func setCheckSeam(_ on: Bool) {
        checkSeam = on
        if on && !isPlaying { togglePlay() }
        playStart = CACurrentMediaTime()
        playStartPhase = pausedPhase
    }

    // MARK: Layers

    var selectedIndex: Int? { project.layers.firstIndex { $0.id == selectedLayerID } }

    func newSeed(for index: Int) {
        project.layers[index].seed = UInt32.random(in: 1...UInt32.max)
    }

    // MARK: Export

    var suggestedFileName: String {
        project.export.fileName(projectName: project.name, duration: timing.duration)
    }

    var sizeEstimate: String {
        let mb = Double(project.export.estimatedBytes(duration: timing.duration)) / 1_000_000
        return String(format: "about %.0f MB", mb)
    }

    func chooseDestinationAndExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = suggestedFileName
        if let dir = UserDefaults.standard.url(forKey: "exportFolder") { panel.directoryURL = dir }
        // The save panel asks before replacing a file, so overwriting is never silent.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: "exportFolder")
        startExport(to: url)
    }

    func startExport(to url: URL) {
        let project = self.project
        let state = export
        state.begin(url: url)
        let cancel = state.cancel
        Task.detached(priority: .userInitiated) {
            do {
                // A separate renderer, so the preview keeps running.
                let exporter = try Exporter(renderer: try Renderer())
                var options = ExportOptions()
                options.overwrite = true  // confirmed in the save panel
                let result = try exporter.export(project, to: url, options: options) { fraction in
                    Task { @MainActor in state.progress = fraction }
                    return !cancel.isSet
                }
                await MainActor.run { state.phase = .checking }
                let report = try ExportVerifier.verify(url: url, project: project)
                await MainActor.run { state.finish(result: result, report: report) }
            } catch {
                await MainActor.run { state.fail(error) }
            }
        }
    }
}

@MainActor @Observable
final class ExportState {
    enum Phase { case idle, exporting, checking, done, failed }
    var phase: Phase = .idle
    var progress = 0.0
    var url: URL?
    var message = ""
    var report: ExportReport?
    var started = Date()
    /// Read from the export thread.
    @ObservationIgnored let cancel = CancelFlag()

    var isBusy: Bool { phase == .exporting || phase == .checking }

    var timeRemaining: String? {
        guard phase == .exporting, progress > 0.02 else { return nil }
        let elapsed = Date().timeIntervalSince(started)
        let left = elapsed / progress * (1 - progress)
        return left < 60 ? "\(Int(left.rounded()))s left" : "\(Int(left / 60)) min \(Int(left) % 60)s left"
    }

    func begin(url: URL) {
        self.url = url
        phase = .exporting
        progress = 0
        report = nil
        message = ""
        started = Date()
        cancel.reset()
    }

    func finish(result: ExportResult, report: ExportReport) {
        self.report = report
        progress = 1
        phase = .done
        let ok = report.sizeAndTimingOK && report.joinOK
        message = (ok ? "Exported and checked" : "Exported, but the check found a problem")
            + String(format: " in %.0fs.", result.seconds)
    }

    func fail(_ error: Error) {
        phase = .failed
        if case ExportError.cancelled = error { message = "Export cancelled." } else { message = "Export failed: \(error)" }
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
    func reset() { lock.withLock { value = false } }
}
