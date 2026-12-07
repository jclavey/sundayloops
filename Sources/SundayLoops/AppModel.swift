import AppKit
import Foundation
import LoopCore
import LoopExport
import LoopRender
import Observation
import QuartzCore

@MainActor @Observable
final class AppModel {
    var project: Project {
        didSet {
            guard project != oldValue else { return }
            plan = project.loopPlan()
            guard !isLoading else { return }
            history?.didChange(from: oldValue, actionName: pendingActionName)
            isEdited = true
            scheduleAutosave()
        }
    }
    /// Loop length and cycle counts, re-solved whenever the project changes.
    private(set) var plan: LoopPlan
    var selectedLayerID: UUID?

    // Document
    /// False at launch, until a project is opened or started: the window shows
    /// the start screen, and `project` is a placeholder that's never saved.
    private(set) var hasSession = false
    /// Saved projects opened or saved lately, most recent first (only ones that still exist).
    var recentProjects: [URL] = []
    /// The project file being edited; nil while untitled (autosaved to Application Support).
    var fileURL: URL? {
        didSet { renderer?.assetFolder = assetFolder }
    }
    /// Where this project's images are: its file's working folder, or the untitled autosave's.
    var assetFolder: URL { ImageAssets.folder(forProjectAt: fileURL ?? Self.untitledURL) }
    /// Changed since it was last saved by the user (untitled) or opened.
    var isEdited = false
    var fileError: String?
    let undoManager = UndoManager()
    private(set) var undoTitle = "Undo"
    private(set) var redoTitle = "Redo"
    @ObservationIgnored private var history: SnapshotUndo<Project>?
    @ObservationIgnored private var pendingActionName: String?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    /// Set while loading or renaming: changes aren't undoable and don't count as edits.
    @ObservationIgnored private var isLoading = false

    func withoutRecording(_ change: () -> Void) {
        isLoading = true
        change()
        isLoading = false
    }

    func autosaveTaskCancel() { autosaveTask?.cancel(); autosaveTask = nil }
    func setAutosaveTask(_ t: Task<Void, Never>) { autosaveTask = t }

    // Playback
    var isPlaying = true
    var checkSeam = false
    /// Phase shown while paused, and where playback resumes from.
    var pausedPhase = 0.0
    @ObservationIgnored private var playStart = CACurrentMediaTime()
    @ObservationIgnored private var playStartPhase = 0.0
    var previewHeight = 540

    // Presets and Randomise
    var showPresets = false
    var showRandomise = false
    let randomise = RandomiseState()
    /// Bumped when the user's presets change, so lists of them refresh.
    var presetsChanged = 0

    // Export
    var showExport = false
    var export = ExportState()

    let renderer: Renderer?
    let setupError: String?
    /// AI assistant control over the local socket.
    @ObservationIgnored private(set) var assistant: AppAssistant?

    init() {
        do {
            renderer = try Renderer()
            setupError = nil
        } catch {
            renderer = nil
            setupError = "\(error)"
        }
        // No project until the user picks one on the start screen (or Finder opens one).
        let placeholder = Project.starter()
        project = placeholder
        plan = placeholder.loopPlan()
        fileURL = nil
        renderer?.assetFolder = assetFolder
        recentProjects = Self.loadRecentProjects()
        history = SnapshotUndo(
            undoManager: undoManager,
            read: { [unowned self] in self.project },
            write: { [unowned self] in
                self.project = $0
                self.keepSelectionValid()
            })
        // Undo groups close after the event that made them, so the titles are refreshed then.
        for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange,
                     .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(forName: name, object: undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUndoTitles() }
            }
        }
        assistant = AppAssistant(model: self)
        assistant?.start()
        if CommandLine.arguments.contains(Self.newSessionArgument) {
            // After launch, so a save prompt (for an untitled project with changes) can show.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.hasSession else { return }
                self.newProject()
            }
        }
    }

    /// `--new` at launch starts a new untitled project instead of showing the start screen.
    static let newSessionArgument = "--new"

    /// Called by `replace(with:url:)`, the one way a project becomes the open one.
    func beginSession() { hasSession = true }

    var timing: LoopTiming { plan.timing }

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

    var selectedIndex: Int? { selectedLayerID.flatMap(project.index(of:)) }
    var selectedLayer: Layer? { selectedIndex.map { project.layers[$0] } }

    /// Applies a named change as its own undo step.
    func perform(_ actionName: String, _ change: (inout Project) -> Void) {
        history?.breakMerge()
        pendingActionName = actionName
        change(&project)
        pendingActionName = nil
        history?.breakMerge()
    }

    func addLayer(_ type: LayerType) {
        let layer = Layer(type, seed: UInt32.random(in: 1...UInt32.max), followingPalette: true)
        perform("Add Layer") { $0.addLayer(layer, above: selectedLayerID) }
        selectedLayerID = layer.id
    }

    func deleteSelectedLayer() {
        guard let id = selectedLayerID, (selectedIndex ?? 0) > 0 else { return }
        var next: UUID?
        perform("Delete Layer") { next = $0.removeLayer(id) }
        selectedLayerID = next
    }

    func duplicateSelectedLayer() {
        guard let id = selectedLayerID else { return }
        var copy: UUID?
        perform("Duplicate Layer") { copy = $0.duplicateLayer(id) }
        if let copy { selectedLayerID = copy }
    }

    func moveSelectedLayer(by delta: Int) {
        guard let id = selectedLayerID else { return }
        perform(delta > 0 ? "Move Layer Up" : "Move Layer Down") { $0.moveLayer(id, by: delta) }
    }

    func canMoveSelected(by delta: Int) -> Bool {
        selectedLayerID.map { project.canMove($0, by: delta) } ?? false
    }

    /// For drag-and-drop in the layer list, which shows the stack top first.
    func moveLayers(fromDisplayOffsets source: IndexSet, toDisplayOffset destination: Int) {
        perform("Move Layer") { $0.moveLayers(fromTopDownOffsets: source, toTopDownOffset: destination) }
    }

    func toggleVisible(_ id: UUID) {
        guard let i = project.index(of: id) else { return }
        perform(project.layers[i].isVisible ? "Hide Layer" : "Show Layer") { $0.layers[i].isVisible.toggle() }
    }

    func toggleLocked(_ id: UUID) {
        guard let i = project.index(of: id) else { return }
        perform(project.layers[i].isLocked ? "Unlock Layer" : "Lock Layer") { $0.layers[i].isLocked.toggle() }
    }

    func newSeed(for index: Int) {
        perform("New Seed") { $0.layers[index].seed = UInt32.random(in: 1...UInt32.max) }
    }

    /// Changes the background's type, keeping the settings both types share (its colours, say).
    func setBackgroundType(_ id: String) {
        guard let type = LayerTypes.find(id), type.canBeBackground, let bg = project.layers.first,
              bg.content.type.id != id else { return }
        perform("Change Background") {
            $0.layers[0].content = bg.content.converted(to: type)
            if bg.name == bg.content.typeName { $0.layers[0].name = type.name }
        }
    }

    // MARK: Images

    /// Asks for an image and copies it into the project's assets. Returns its file name.
    func chooseImage() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .svg]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an image. A copy is kept in the project."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let name = try ImageAssets.importImage(from: url, into: assetFolder, rasterized: Self.rasterize)
            fileError = nil
            return name
        } catch {
            fileError = "Couldn't add \(url.lastPathComponent): \(error)"
            return nil
        }
    }

    func hasImage(_ name: String) -> Bool { renderer?.hasImage(name) ?? false }

    /// Draws formats ImageIO can't read (SVG) with AppKit, at most `maxPixels` on the longest side.
    nonisolated static func rasterize(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let img = NSImage(contentsOf: url), img.size.width > 0, img.size.height > 0 else { return nil }
        let scale = Double(maxPixels) / max(img.size.width, img.size.height)
        let w = Int(img.size.width * scale), h = Int(img.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    func keepSelectionValid() {
        if selectedIndex == nil { selectedLayerID = project.layers.last?.id }
    }

    // MARK: Loop length

    var isLengthLocked: Bool { project.loop.lockedDuration != nil }

    func setLengthLocked(_ locked: Bool) {
        perform(locked ? "Lock Length" : "Unlock Length") {
            $0.loop.lockedDuration = locked ? plan.duration : nil
        }
    }

    var adjustedLayers: [Layer] { project.layers.filter { plan.isAdjusted($0.id) } }

    // MARK: Undo

    func undo() { if undoManager.canUndo { undoManager.undo() }; refreshUndoTitles() }
    func redo() { if undoManager.canRedo { undoManager.redo() }; refreshUndoTitles() }

    /// "Undo Add Layer", "Redo Claude: Add Snow": for the Edit menu.
    func refreshUndoTitles() {
        undoTitle = undoManager.canUndo ? undoManager.undoMenuItemTitle : "Undo"
        redoTitle = undoManager.canRedo ? undoManager.redoMenuItemTitle : "Redo"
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
        let folder = assetFolder
        let state = export
        state.begin(url: url)
        let cancel = state.cancel
        Task.detached(priority: .userInitiated) {
            do {
                // A separate renderer, so the preview keeps running.
                let r = try Renderer()
                r.assetFolder = folder
                let exporter = try Exporter(renderer: r)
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
