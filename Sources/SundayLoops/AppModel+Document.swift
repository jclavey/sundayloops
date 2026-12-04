import AppKit
import Foundation
import LoopCore
import UniformTypeIdentifiers

/// Project files. There is one window and one project at a time.
///
/// - At launch no project is open: the start screen offers New, Open and the
///   recent projects (`--new` skips it and starts a new project).
/// - A saved project autosaves to its `.mbg` package a moment after each change.
/// - An untitled project autosaves to Application Support, so nothing is lost
///   on quit; if it has changes it's offered on the start screen, and
///   replacing it (New, a preset, importing JSON) first offers to save it.
extension AppModel {
    private enum Defaults {
        static let recentProjects = "recentProjects"
        /// Before the start screen, only the last project was kept, to reopen at launch.
        static let lastProject = "lastProjectPath"
        static let untitledEdited = "untitledEdited"
        static let projectFolder = "projectFolder"
    }

    static let maxRecentProjects = 10

    static var untitledURL: URL {
        let dir = URL.applicationSupportDirectory.appending(path: AppInfo.name)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "Untitled.\(ProjectFile.fileExtension)")
    }

    static var projectType: UTType {
        UTType(ProjectFile.typeIdentifier) ?? UTType(filenameExtension: ProjectFile.fileExtension, conformingTo: .package) ?? .package
    }

    // MARK: Recent projects

    static func loadRecentProjects() -> [URL] {
        let d = UserDefaults.standard
        var paths = d.stringArray(forKey: Defaults.recentProjects) ?? []
        if let last = d.string(forKey: Defaults.lastProject) {
            if paths.isEmpty { paths = [last]; d.set(paths, forKey: Defaults.recentProjects) }
            d.removeObject(forKey: Defaults.lastProject)
        }
        return paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func noteRecent(_ url: URL) {
        let url = url.standardizedFileURL
        recentProjects.removeAll { $0.standardizedFileURL == url }
        recentProjects.insert(url, at: 0)
        recentProjects = Array(recentProjects.prefix(Self.maxRecentProjects))
        saveRecentProjects()
    }

    func clearRecentProjects() {
        recentProjects = []
        saveRecentProjects()
    }

    /// Drops recent projects that have been moved or deleted.
    func refreshRecentProjects() {
        let existing = recentProjects.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing != recentProjects { recentProjects = existing; saveRecentProjects() }
    }

    private func saveRecentProjects() {
        UserDefaults.standard.set(recentProjects.map(\.path), forKey: Defaults.recentProjects)
    }

    // MARK: The untitled autosave

    /// The untitled project in Application Support has changes not saved by the user.
    var untitledHasChanges: Bool {
        UserDefaults.standard.bool(forKey: Defaults.untitledEdited)
            && FileManager.default.fileExists(atPath: Self.untitledURL.path)
    }

    /// Opens the untitled project kept in Application Support.
    func resumeUntitled() {
        do {
            let p = try ProjectFile.load(from: Self.untitledURL)
            replace(with: p, url: nil)
            isEdited = UserDefaults.standard.bool(forKey: Defaults.untitledEdited)
        } catch {
            fileError = "Couldn't open the untitled project: \(error)"
        }
    }

    /// Deletes images in the project's assets that no layer uses. Only safe
    /// with no undo history, which could bring back a layer that used one:
    /// so it runs at launch and when a project is opened, never on save.
    func removeUnusedImages() {
        guard !undoManager.canUndo && !undoManager.canRedo else { return }
        ImageAssets.removeUnused(in: assetFolder, keeping: project)
    }

    var displayName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    // MARK: Saving

    func scheduleAutosave() {
        autosaveTaskCancel()
        setAutosaveTask(Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.autosave()
        })
    }

    /// Writes the project now: to its package, or to the untitled autosave.
    func autosave() {
        autosaveTaskCancel()
        // The start screen's placeholder is never written.
        guard hasSession else { return }
        if let url = fileURL {
            if write(to: url, assetsFrom: url) { markSaved() }
        } else {
            _ = write(to: Self.untitledURL, assetsFrom: Self.untitledURL)
            UserDefaults.standard.set(isEdited, forKey: Defaults.untitledEdited)
        }
    }

    @discardableResult
    private func write(to url: URL, assetsFrom: URL?) -> Bool {
        do {
            let thumb = renderer?.thumbnailPNG(project)
            try ProjectFile.save(project, to: url, thumbnailPNG: thumb, assetsFrom: assetsFrom)
            fileError = nil
            return true
        } catch {
            fileError = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)"
            return false
        }
    }

    /// Save: an untitled project asks where to save; a saved one writes now.
    func save() {
        guard hasSession else { return }
        if fileURL == nil { saveAs() } else { autosave() }
    }

    @discardableResult
    func saveAs() -> Bool {
        guard hasSession else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.projectType]
        panel.nameFieldStringValue = project.name
        if let dir = UserDefaults.standard.url(forKey: Defaults.projectFolder) { panel.directoryURL = dir }
        // The panel asks before replacing an existing project.
        guard panel.runModal() == .OK, var url = panel.url else { return false }
        if url.pathExtension.lowercased() != ProjectFile.fileExtension {
            url = url.appendingPathExtension(ProjectFile.fileExtension)
        }
        let source = fileURL ?? Self.untitledURL
        let wasUntitled = fileURL == nil
        let name = url.deletingPathExtension().lastPathComponent
        // Naming the file names the project (used for export file names), without an undo step.
        withoutRecording { project.name = name }
        guard write(to: url, assetsFrom: source) else { return false }
        fileURL = url
        UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: Defaults.projectFolder)
        markSaved()
        noteRecent(url)
        if wasUntitled {
            try? FileManager.default.removeItem(at: Self.untitledURL)
            UserDefaults.standard.set(false, forKey: Defaults.untitledEdited)
        }
        return true
    }

    private func markSaved() {
        isEdited = false
    }

    // MARK: New and open

    /// Before replacing the open project, offers to save an untitled one with
    /// changes. `replacingAutosave`: the next project will be untitled too, so
    /// it takes the place of the untitled project kept in Application Support;
    /// if that has changes (from before the start screen, say), it's opened
    /// first, so the user can see what they're deciding about.
    /// Returns false if the user cancels.
    func confirmDiscardUntitled(replacingAutosave: Bool) -> Bool {
        if hasSession && fileURL == nil {
            guard isEdited else {
                autosave()
                return true
            }
            return askToSaveUntitled()
        }
        if hasSession { autosave() }
        guard replacingAutosave, untitledHasChanges else { return true }
        resumeUntitled()
        guard hasSession, fileURL == nil else { return true }  // couldn't be read: nothing to save
        return askToSaveUntitled()
    }

    /// Whether opening `url` would put up the save prompt (which the assistant mustn't do).
    func wouldAskToSave(opening url: URL) -> Bool {
        if hasSession && fileURL == nil { return isEdited }
        return url.pathExtension.lowercased() == "json" && untitledHasChanges
    }

    private func askToSaveUntitled() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes to “\(project.name)”?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveAs()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func newProject() {
        guard confirmDiscardUntitled(replacingAutosave: true) else { return }
        replace(with: Project.starter(palette: userPalettes.newProjectPalette?.colors), url: nil)
        autosave()
    }

    func openProject() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        // Outside the .app, macOS doesn't know .mbg is a package, so it's a folder to choose.
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        let filter = OpenFilter()
        panel.delegate = filter
        panel.message = "Choose a \(AppInfo.name) project (.\(ProjectFile.fileExtension)) or project JSON"
        if let dir = UserDefaults.standard.url(forKey: Defaults.projectFolder) { panel.directoryURL = dir }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    func open(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ext == ProjectFile.fileExtension || ext == "json" else {
            fileError = "\(url.lastPathComponent) isn't a \(AppInfo.name) project."
            return
        }
        guard url != fileURL, confirmDiscardUntitled(replacingAutosave: ext == "json") else { return }
        do {
            let p = try ProjectFile.load(from: url)
            if ext == "json" {
                // Its images are in an assets folder beside it: bring the ones
                // it uses into the untitled package, before anything renders.
                try ImageAssets.bringImages(of: p, from: ImageAssets.folder(forProjectAt: url),
                                            to: ImageAssets.folder(forProjectAt: Self.untitledURL))
                // Imported: becomes an untitled project, saved as a package when the user saves.
                replace(with: p, url: nil)
                isEdited = true
                autosave()
            } else {
                replace(with: p, url: url)
                markSaved()
                noteRecent(url)
            }
            UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: Defaults.projectFolder)
        } catch {
            fileError = "Couldn't open \(url.lastPathComponent): \(error)"
        }
    }

    func replace(with p: Project, url: URL?) {
        beginSession()
        withoutRecording { project = p }
        fileURL = url
        isEdited = false
        undoManager.removeAllActions()
        refreshUndoTitles()
        removeUnusedImages()
        selectedLayerID = p.layers.last?.id
        scrub(to: 0)
        togglePlay()
    }
}

/// Lets the open panel pick `.mbg` packages (folders when run outside the
/// .app) and project JSON, and browse other folders.
final class OpenFilter: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == ProjectFile.fileExtension || ext == "json" { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    func panel(_ sender: Any, validate url: URL) throws {
        let ext = url.pathExtension.lowercased()
        guard ext == ProjectFile.fileExtension || ext == "json" else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [
                NSLocalizedDescriptionKey: "Choose a .\(ProjectFile.fileExtension) project or a project JSON file."])
        }
    }
}
