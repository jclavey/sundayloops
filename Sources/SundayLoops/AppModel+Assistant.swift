import Foundation
import LoopAssistant
import LoopCore

// AI assistant control of the running app. The app listens on a local socket
// (`AssistantSocketServer`); `sundayloops-mcp` passes tool calls to it while
// the app is running. Tools run on the socket's queue, with their own
// renderer for checks, so the window stays responsive; the model is read and
// changed only on the main thread, through `perform`, so each request is one
// undo step and shows at once in the preview.

/// Starts and stops the socket, and holds the tools.
final class AppAssistant {
    let tools: AssistantTools
    let server: AssistantSocketServer
    private(set) var error: String?

    @MainActor
    init(model: AppModel) {
        let session = AppSession(model: model)
        tools = AssistantTools(session: session)
        tools.openFile = { url in
            try session.open(url)
            return session
        }
        tools.openCopy = { url, original in
            try session.open(url, copyOf: original)
            return session
        }
        server = AssistantSocketServer(tools: tools)
    }

    func start() {
        do {
            try server.start()
        } catch {
            self.error = "\(error)"
            FileHandle.standardError.write(Data("AI assistant control is off: \(error)\n".utf8))
        }
    }

    func stop() { server.stop() }
}

/// The project open in the app, as the tools see it.
final class AppSession: ProjectSession, @unchecked Sendable {
    unowned let model: AppModel

    init(model: AppModel) { self.model = model }

    /// Runs on the main thread, waiting for it.
    private func onMain<T: Sendable>(_ f: @MainActor () throws -> T) throws -> T {
        if Thread.isMainThread { return try MainActor.assumeIsolated(f) }
        return try DispatchQueue.main.sync { try MainActor.assumeIsolated(f) }
    }

    var fileURL: URL? { (try? onMain { model.fileURL }) ?? nil }
    var assetFolder: URL? { (try? onMain { model.hasSession ? model.assetFolder : nil }) ?? nil }

    func current() throws -> Project {
        try onMain {
            guard model.hasSession else { throw Self.noProject }
            return model.project
        }
    }

    static let noProject = ToolError("No project is open in the app: it's showing its start screen. Use open_project or create_project, or ask the user to open one.")

    func commit(_ project: Project, replacing before: Project?, action: String) throws {
        try onMain {
            guard model.hasSession else { throw Self.noProject }
            // The user may have changed something while the change was checked.
            if let before, model.project != before { throw ToolError.changedMeanwhile }
            model.applyAssistantChange(project, action: "Claude: " + action)
        }
    }

    func importImage(_ url: URL) throws -> String {
        guard let folder = assetFolder else { throw try onMain { model.hasSession } ? ToolError("The project has no assets folder") : Self.noProject }
        return try ImageAssets.importImage(from: url, into: folder, rasterized: AppModel.rasterize)
    }

    /// Opens a project in the app's window, in place of the one open now.
    /// `copyOf` is the project as it was when a copy of it was saved at
    /// `url`: an untitled project still like that is safe in the copy, so it
    /// gives way without asking to save it.
    func open(_ url: URL, copyOf original: Project? = nil) throws {
        try onMain {
            if model.fileURL?.standardizedFileURL == url.standardizedFileURL { return }
            if model.fileURL == nil && model.isEdited && original != nil && model.project == original {
                model.isEdited = false
            }
            if model.wouldAskToSave(opening: url) {
                // Opening would ask the user whether to save it; don't put that dialog up for them.
                throw ToolError("The app has an untitled project with unsaved changes. Ask the user to save it (File › Save) or start a new one before opening another project.")
            }
            model.fileError = nil
            model.open(url)
            if let e = model.fileError { throw ToolError(e) }
        }
    }
}

extension AppModel {
    /// A change from the assistant, as one named undo step. A layer it adds is selected.
    func applyAssistantChange(_ new: Project, action: String) {
        let before = Set(project.layers.map(\.id))
        // Undo groups normally close after the next keyboard or mouse event,
        // and the assistant's changes arrive with none in between, so they
        // would pile into one step. Group this one explicitly instead.
        let byEvent = undoManager.groupsByEvent
        undoManager.groupsByEvent = false
        perform(action) { $0 = new }
        undoManager.groupsByEvent = byEvent
        refreshUndoTitles()
        if let added = new.layers.last(where: { !before.contains($0.id) }) {
            selectedLayerID = added.id
        } else {
            keepSelectionValid()
        }
    }
}
