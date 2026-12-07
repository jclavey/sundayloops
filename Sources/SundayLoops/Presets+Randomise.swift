import AppKit
import LoopCore
import LoopRender
import SwiftUI

// Presets (the gallery, saving your own) and Randomise (a grid of checked
// variations) in the window.

// MARK: - Model

extension AppModel {
    var userPresets: UserPresets { .standard }

    /// Starts a new untitled project from a preset, offering to save an
    /// untitled project with changes first.
    func newProject(from preset: Preset) {
        guard preset.kind == .project, confirmDiscardUntitled(replacingAutosave: true) else { return }
        let p = preset.newProject()
        do {
            if let url = preset.url {
                try ImageAssets.bringImages(of: p, from: ImageAssets.folder(forProjectAt: url),
                                            to: ImageAssets.folder(forProjectAt: Self.untitledURL))
            }
        } catch {
            fileError = "Couldn't copy the preset's images: \(error)"
            return
        }
        replace(with: p, url: nil)
        autosave()
    }

    /// Adds a layer preset above the selected layer.
    func addLayer(from preset: Preset) {
        guard var layer = preset.newLayer() else { return }
        layer.name = preset.name
        if let url = preset.url {
            do {
                try ImageAssets.bringImages(of: preset.project, from: ImageAssets.folder(forProjectAt: url), to: assetFolder)
            } catch {
                fileError = "Couldn't copy the preset's images: \(error)"
                return
            }
        }
        perform("Add \(preset.name)") { $0.addLayer(layer, above: selectedLayerID) }
        selectedLayerID = layer.id
    }

    func saveProjectAsPreset() {
        guard let name = askPresetName("Save the project as a preset", suggested: project.name) else { return }
        savePreset(name: name) { store, replace in
            try store.save(project: project, name: name, thumbnailPNG: renderer?.thumbnailPNG(project),
                           images: assetFolder, replace: replace)
        }
    }

    func saveSelectedLayerAsPreset() {
        guard let i = selectedIndex, i > 0 else { return }
        let layer = project.layers[i]
        guard let name = askPresetName("Save “\(layer.name)” as a layer preset", suggested: layer.name) else { return }
        // The thumbnail shows the layer over plain dark blue.
        var solo = project
        solo.layers = [Layer(name: "Background", content: LayerContent(.solid, ["colors": .colors([RGB(hex: "#0B0F17")!])])), layer]
        solo.grade = Grade()
        savePreset(name: name) { store, replace in
            try store.save(layer: layer, palette: project.palette, name: name, thumbnailPNG: renderer?.thumbnailPNG(solo),
                           images: assetFolder, replace: replace)
        }
    }

    private func savePreset(name: String, _ save: (UserPresets, Bool) throws -> Preset) {
        do {
            _ = try save(userPresets, false)
            fileError = nil
        } catch let e as PresetError where e.description.contains("already") {
            let alert = NSAlert()
            alert.messageText = "Replace the preset “\(name)”?"
            alert.informativeText = "There's already a preset with that name."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do { _ = try save(userPresets, true) } catch { fileError = "Couldn't save the preset: \(error)" }
        } catch {
            fileError = "Couldn't save the preset: \(error)"
        }
        presetsChanged += 1
    }

    private func askPresetName(_ message: String, suggested: String) -> String? {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = "Your presets are in the preset gallery."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = suggested
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    func deletePreset(_ preset: Preset) {
        do { try userPresets.delete(preset) } catch { fileError = "Couldn't delete the preset: \(error)" }
        presetsChanged += 1
    }
}

/// Thumbnails for presets: the user's from their files, built-ins rendered once.
@MainActor
final class PresetThumbnails {
    static let shared = PresetThumbnails()
    private var cache: [String: NSImage] = [:]

    func image(_ preset: Preset, renderer: Renderer?) -> NSImage? {
        let key = preset.id + (preset.url.map { "@\(Self.modified($0))" } ?? "")
        if let img = cache[key] { return img }
        var img: NSImage?
        if let url = preset.url {
            img = ProjectFile.thumbnail(forProjectAt: url).flatMap(NSImage.init(data:))
        } else if let png = renderer?.thumbnailPNG(preset.project) {
            img = NSImage(data: png)
        }
        cache[key] = img
        return img
    }

    static func modified(_ url: URL) -> Double {
        ((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            .timeIntervalSince1970
    }
}

// MARK: - Gallery

struct PresetGallery: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let _ = model.presetsChanged
        let yours = model.userPresets.list()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Start from a preset").font(.title2.weight(.semibold))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Presets.groups, id: \.self) { group in
                        grid(group, Presets.builtIn.filter { $0.group == group })
                    }
                    let mine = yours.filter { $0.kind == .project }
                    if !mine.isEmpty { grid("Yours", mine) }
                    let layers = yours.filter { $0.kind == .layer }
                    if !layers.isEmpty {
                        Text("Your layer presets are in the Add menu below the layer list.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
        .frame(width: 820, height: 600)
        .background(Theme.panel)
    }

    private func grid(_ title: String, _ presets: [Preset]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(presets) { preset in
                    Button {
                        dismiss()
                        model.newProject(from: preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Thumbnail(image: PresetThumbnails.shared.image(preset, renderer: model.renderer))
                            Text(preset.name).font(.callout.weight(.medium)).lineLimit(1)
                            Text(preset.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(preset.summary)
                    .contextMenu {
                        if !preset.isBuiltIn {
                            Button("Move to Trash") { model.deletePreset(preset) }
                        }
                    }
                }
            }
        }
    }
}

struct Thumbnail: View {
    let image: NSImage?

    var body: some View {
        ZStack {
            Color.black
            if let image { Image(nsImage: image).resizable().scaledToFill() }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12)))
    }
}

// MARK: - Randomise

/// The Randomise popover's state: variations of `base`, found in the background.
@MainActor @Observable
final class RandomiseState {
    struct Item: Identifiable {
        let id: Int
        let variation: SafeRandomiser.Variation
        let image: NSImage?
    }

    var strength = RandomStrength.subtle
    var wholeProject = true
    private(set) var items: [Item] = []
    private(set) var isBusy = false
    private(set) var base: Project?
    /// The variation applied from this grid, so picking another replaces it in one undo step.
    @ObservationIgnored var applied: Project?
    @ObservationIgnored private var cancel = CancelFlag()
    @ObservationIgnored private var generation = 0

    nonisolated static let count = 6

    func start(_ model: AppModel) {
        cancel.set()
        cancel = CancelFlag()
        generation += 1
        let gen = generation, flag = cancel
        let project = model.project
        base = project
        applied = nil
        items = []
        isBusy = true
        let scope: RandomScope = wholeProject ? .project : (model.selectedLayerID.map { .layer($0) } ?? .project)
        let strength = strength, folder = model.assetFolder
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let r = try? Renderer() else { return }
            r.assetFolder = folder
            var n = 0
            _ = SafeRandomiser.variations(
                of: project, count: Self.count, strength: strength, scope: scope,
                seed: UInt32.random(in: 1...UInt32.max), renderer: r,
                onFound: { v in
                    let png = r.thumbnailPNG(v.project, width: 320, height: 180)
                    let id = n; n += 1
                    Task { @MainActor in
                        guard let self, self.generation == gen else { return }
                        self.items.append(Item(id: id, variation: v, image: png.flatMap(NSImage.init(data:))))
                    }
                },
                keepGoing: { !flag.isSet })
            await MainActor.run { [weak self] in
                if self?.generation == gen { self?.isBusy = false }
            }
        }
    }

    func stop() { cancel.set(); isBusy = false }

    func apply(_ item: Item, to model: AppModel) {
        guard let base else { return }
        if let applied, model.project == applied { model.undo() }
        guard model.project == base else {
            // Changed since the grid was made: make a new one from the project as it is.
            start(model)
            return
        }
        model.perform("Randomise") { $0 = item.variation.project }
        model.keepSelectionValid()
        applied = item.variation.project
    }
}

struct RandomisePopover: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var state = model.randomise
        let layerName = model.selectedLayer?.name
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Strength", selection: $state.strength) {
                    ForEach(RandomStrength.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                Spacer()
                Picker("Randomise", selection: $state.wholeProject) {
                    Text("Whole project").tag(true)
                    Text(layerName.map { "Layer: \($0)" } ?? "Selected layer").tag(false)
                }
                .labelsHidden()
                .frame(width: 200)
                .disabled(model.selectedLayer == nil)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(200), spacing: 10), count: 3), spacing: 10) {
                ForEach(0..<RandomiseState.count, id: \.self) { i in
                    if i < state.items.count {
                        let item = state.items[i]
                        Button { state.apply(item, to: model) } label: {
                            Thumbnail(image: item.image)
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(Theme.lightGold, lineWidth: state.applied == item.variation.project && model.project == item.variation.project ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help("Use this variation (seed \(item.variation.seed))")
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.4))
                            if state.isBusy { ProgressView().controlSize(.small) }
                        }
                        .aspectRatio(16 / 9, contentMode: .fit)
                    }
                }
            }
            HStack {
                Text(footnote).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("More") { state.start(model) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        .padding(14)
        .frame(width: 650)
        .onAppear { if state.items.isEmpty || state.base != model.project && state.applied != model.project { state.start(model) } }
        .onChange(of: state.strength) { state.start(model) }
        .onChange(of: state.wholeProject) { state.start(model) }
        .onDisappear { state.stop() }
    }

    private var footnote: String {
        let s = model.randomise
        if s.isBusy && s.items.isEmpty { return "Finding variations that keep to the brightness and flash limits…" }
        if !s.isBusy && s.items.count < RandomiseState.count {
            return s.items.isEmpty ? "No variation kept to the limits. Try a gentler strength." : "Only \(s.items.count) kept to the limits."
        }
        let locked = model.project.layers.contains(where: \.isLocked)
        return "Click one to use it; More makes variations of what you have now." + (locked ? " Locked layers are left alone." : "")
    }
}

// MARK: - Sample lyrics

/// Sample lyrics over the preview, where the text-safe area is. Drawn by
/// the window, never rendered into the export. The layout and font are the
/// ones the assistant's stills use (`LyricsLayout`, `Annotate.lyricsFont`).
struct SampleLyrics: View {
    let area: TextSafeArea
    /// A font family or PostScript name; empty for the system font.
    var font = ""

    var body: some View {
        GeometryReader { geo in
            // The preview is 16:9, fitted in the view.
            let w = min(geo.size.width, geo.size.height * 16 / 9)
            let h = w * 9 / 16
            let y = (geo.size.height - h) / 2 + h * LyricsLayout.centreY(area)
            let size = h * LyricsLayout.size
            let ctFont = Annotate.lyricsFont(font, size: size) ?? Annotate.lyricsFont(nil, size: size)!
            Text(LyricsLayout.text)
                .font(Font(ctFont))
                .lineSpacing(h * LyricsLayout.lineSpacing)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: h * 0.006, y: h * 0.003)
                .multilineTextAlignment(.center)
                .frame(maxWidth: w * LyricsLayout.maxWidth)
                .position(x: geo.size.width / 2, y: y)
        }
        .allowsHitTesting(false)
    }
}

/// The font for the sample lyrics: a few common presentation fonts that are
/// installed, then every installed family.
struct LyricsFontMenu: View {
    @Binding var font: String

    static let common = ["Helvetica Neue", "Avenir Next", "Gill Sans", "Futura", "Optima", "Montserrat", "Open Sans",
                         "Lato", "Source Sans 3", "Source Sans Pro", "Roboto", "Proxima Nova", "Gotham", "Georgia", "Palatino"]

    var body: some View {
        let installed = Annotate.installedFamilies
        Menu {
            Picker("Font", selection: $font) {
                Text("System").tag("")
                ForEach(Self.common.filter(installed.contains), id: \.self) { Text($0).tag($0) }
                if !font.isEmpty && !Self.common.contains(font) { Text(font).tag(font) }
            }
            .pickerStyle(.inline)
            Menu("All Fonts") {
                ForEach(installed, id: \.self) { f in
                    Button(f) { font = f }
                }
            }
        } label: {
            Image(systemName: "textformat")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The sample lyrics' font: \(font.isEmpty ? "System" : font). Pick the one your lyrics slides use.")
    }
}
