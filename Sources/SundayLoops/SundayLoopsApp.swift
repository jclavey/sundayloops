import AppKit
import LoopCore
import SwiftUI

@main
struct SundayLoopsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.blue)
                .frame(minWidth: 1100, minHeight: 640)
                .onAppear { delegate.model = model }
        }
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New") { model.newProject() }
                .keyboardShortcut("n")
            Button("New from Preset…") { model.showPresets = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Open…") { model.openProject() }
                .keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recentProjects, id: \.self) { url in
                    Button(url.deletingPathExtension().lastPathComponent) { model.open(url) }
                }
                Divider()
                Button("Clear Menu") { model.clearRecentProjects() }
                    .disabled(model.recentProjects.isEmpty)
            }
        }
        CommandGroup(replacing: .saveItem) {
            Group {
                Button("Save") { model.save() }
                    .keyboardShortcut("s")
                Button("Save As…") { model.saveAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Save Project as Preset…") { model.saveProjectAsPreset() }
            }
            .disabled(!model.hasSession)
        }
        // Undo covers the whole project, including names typed into fields.
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitle) { model.undo() }
                .keyboardShortcut("z")
            Button(model.redoTitle) { model.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandMenu("Layer") {
            Group { layerItems }.disabled(!model.hasSession)
        }
    }

    @ViewBuilder private var layerItems: some View {
            Menu("Add") {
                AddLayerItems().environment(model)
            }
            Button("Duplicate") { model.duplicateSelectedLayer() }
                .keyboardShortcut("d")
                .disabled((model.selectedIndex ?? 0) == 0)
            Button("Delete") { model.deleteSelectedLayer() }
                .keyboardShortcut(.delete)
                .disabled((model.selectedIndex ?? 0) == 0)
            Divider()
            Button("Move Up") { model.moveSelectedLayer(by: 1) }
                .keyboardShortcut("]")
                .disabled(!model.canMoveSelected(by: 1))
            Button("Move Down") { model.moveSelectedLayer(by: -1) }
                .keyboardShortcut("[")
                .disabled(!model.canMoveSelected(by: -1))
            Divider()
            Button(model.selectedLayer?.isVisible == false ? "Show Layer" : "Hide Layer") {
                if let id = model.selectedLayerID { model.toggleVisible(id) }
            }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button(model.selectedLayer?.isLocked == true ? "Unlock Layer" : "Lock Layer") {
                if let id = model.selectedLayerID { model.toggleLocked(id) }
            }
                .keyboardShortcut("l")
            Divider()
            Button("Save Layer as Preset…") { model.saveSelectedLayerAsPreset() }
                .disabled((model.selectedIndex ?? 0) == 0)
            Button("Randomise…") { model.showRandomise = true }
                .keyboardShortcut("r", modifiers: [.command, .option])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run with `swift run` rather than from the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Double-clicked .mbg packages in Finder.
    @MainActor
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { model?.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        // Write any change still waiting for autosave.
        model?.autosave()
        model?.assistant?.stop()
    }
}
