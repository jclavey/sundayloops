import LoopCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.hasSession {
            EditorView()
        } else {
            StartView()
        }
    }
}

/// The window with a project open.
struct EditorView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showSampleLyrics") private var showLyrics = false
    @AppStorage("sampleLyricsFont") private var lyricsFont = ""

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if let warning = model.gpuWarning ?? model.setupError {
                Banner(text: warning)
            }
            if let error = model.fileError {
                Banner(text: error) { model.fileError = nil }
            }
            HStack(spacing: 0) {
                LayerList()
                    .frame(width: 210)
                    .background(Theme.panel)
                PreviewView(model: model)
                    .background(Color.black)
                    .overlay { if showLyrics { SampleLyrics(area: model.project.grade.textSafe, font: lyricsFont) } }
                Inspector()
                    .frame(width: 290)
                    .background(Theme.panel)
            }
            Divider()
            TransportBar()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Theme.panel)
        }
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.showPresets = true } label: { Label("Presets", systemImage: "square.grid.2x2") }
                    .help("Start a new project from a preset")
            }
            ToolbarItem(placement: .navigation) {
                TextField("Project name", text: $model.project.name)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    // Keep the text and its selection inside the field's capsule.
                    .padding(.horizontal, 12)
                    .frame(width: 240)
            }
            if #available(macOS 26, *) {
                ToolbarSpacer(.flexible)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showRandomise.toggle() } label: { Label("Randomise", systemImage: "dice") }
                    .help("Variations of the design that keep to the brightness and flash limits")
                    .popover(isPresented: $model.showRandomise, arrowEdge: .bottom) {
                        RandomisePopover().environment(model)
                    }
            }
            ToolbarItem(placement: .primaryAction) {
                // Text only: the share icon's arrow rises above the text and
                // throws the label off centre.
                Button("Export…") {
                    model.showExport = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.gold)
            }
        }
        // A solid bar, so the preview isn't drawn behind the controls.
        .toolbarBackground(Theme.panel, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .sheet(isPresented: $model.showExport) {
            ExportSheet()
        }
        .sheet(isPresented: $model.showPresets) {
            PresetGallery()
        }
        // The title stays for the Window menu, but the toolbar shows the editable
        // project name instead, so the name doesn't appear twice.
        .navigationTitle(model.displayName)
        .toolbar(removing: .title)
    }
}

struct Banner: View {
    let text: String
    var dismiss: (() -> Void)?

    var body: some View {
        HStack {
            Text(text).font(.callout)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(Color.orange.opacity(0.3))
    }
}

// MARK: - Layers

struct LayerList: View {
    @Environment(AppModel.self) private var model

    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        // After the list has taken the new rows.
        DispatchQueue.main.async { proxy.scrollTo(id) }
    }

    var body: some View {
        @Bindable var model = model
        let layers = model.project.layers
        VStack(alignment: .leading, spacing: 0) {
            Text("Layers")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 12)
                .padding(.bottom, 6)
            ScrollViewReader { proxy in
                List(selection: $model.selectedLayerID) {
                    // Top of the stack first; the background is always last and can't move.
                    ForEach(layers.dropFirst().reversed()) { layer in
                        LayerRow(layer: layer)
                            .tag(layer.id)
                            .contextMenu { LayerMenuItems(id: layer.id) }
                    }
                    .onMove { source, destination in
                        model.moveLayers(fromDisplayOffsets: source, toDisplayOffset: destination)
                    }
                    if let bg = layers.first {
                        LayerRow(layer: bg, isBackground: true)
                            .tag(bg.id)
                            .contextMenu { LayerMenuItems(id: bg.id) }
                            .moveDisabled(true)
                    }
                }
                .scrollContentBackground(.hidden)
                .onDeleteCommand { model.deleteSelectedLayer() }
                // New layers go in at the top, and the list keeps its scroll
                // position when rows are inserted above it, so after deleting
                // and adding, rows could end up out of view above the top.
                // Keep the selected layer (a new layer is selected) in view.
                .onChange(of: model.selectedLayerID) { reveal(model.selectedLayerID, proxy) }
                .onChange(of: layers.count) { reveal(model.selectedLayerID, proxy) }
            }

            if model.project.overLayerLimit {
                Text("More than \(Project.softLayerLimit) layers: the preview may stutter. Export is unaffected.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
            }
            Divider()
            HStack(spacing: 12) {
                Menu {
                    AddLayerItems()
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Add a layer above the selected one")
                Spacer()
                Button { model.duplicateSelectedLayer() } label: { Image(systemName: "plus.square.on.square") }
                    .help("Duplicate layer")
                    .disabled((model.selectedIndex ?? 0) == 0)
                Button { model.deleteSelectedLayer() } label: { Image(systemName: "trash") }
                    .help("Delete layer")
                    .disabled((model.selectedIndex ?? 0) == 0)
            }
            .buttonStyle(.borderless)
            .padding(10)
        }
    }
}

struct LayerRow: View {
    @Environment(AppModel.self) private var model
    let layer: Layer
    var isBackground = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.toggleVisible(layer.id)
            } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .foregroundStyle(layer.isVisible ? Theme.blue : .secondary)
                    .frame(width: 18)
            }
            .buttonStyle(.plain)
            .help(layer.isVisible ? "Hide" : "Show")
            VStack(alignment: .leading, spacing: 1) {
                Text(layer.name).lineLimit(1)
                Text(isBackground ? "Background · \(layer.content.typeName)" : layer.content.typeName)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if model.plan.isAdjusted(layer.id) {
                    // Orange is hard to read on the blue selection.
                    Text(String(format: "Speed %+.0f%% to fit the loop", model.plan.speedChange(for: layer.id) * 100))
                        .font(.caption)
                        .foregroundStyle(model.selectedLayerID == layer.id ? Theme.lightGold : .orange)
                }
            }
            Spacer(minLength: 0)
            Button {
                model.toggleLocked(layer.id)
            } label: {
                Image(systemName: layer.isLocked ? "lock.fill" : "lock.open")
                    .foregroundStyle(layer.isLocked ? Theme.lightGold : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help(layer.isLocked ? "Unlock" : "Lock: no edits, and Randomise leaves it alone")
        }
        .opacity(layer.isVisible ? 1 : 0.6)
    }
}

/// Layer commands, shared by the context menu and the Layer menu.
struct LayerMenuItems: View {
    @Environment(AppModel.self) private var model
    let id: UUID

    var body: some View {
        let index = model.project.index(of: id) ?? 0
        let layer = model.project.layers[index]
        Button("Duplicate") { model.selectedLayerID = id; model.duplicateSelectedLayer() }
            .disabled(index == 0)
        Button("Delete") { model.selectedLayerID = id; model.deleteSelectedLayer() }
            .disabled(index == 0)
        Divider()
        Button("Move Up") { model.selectedLayerID = id; model.moveSelectedLayer(by: 1) }
            .disabled(!model.project.canMove(id, by: 1))
        Button("Move Down") { model.selectedLayerID = id; model.moveSelectedLayer(by: -1) }
            .disabled(!model.project.canMove(id, by: -1))
        Divider()
        Button(layer.isVisible ? "Hide" : "Show") { model.toggleVisible(id) }
        Button(layer.isLocked ? "Unlock" : "Lock") { model.toggleLocked(id) }
    }
}

/// Layer types in a section per category, then the user's layer presets:
/// for the Add menus.
struct AddLayerItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.presetsChanged
        let overlays = LayerTypes.all.filter(\.canBeOverlay)
        ForEach(LayerType.Category.allCases, id: \.self) { category in
            let types = overlays.filter { $0.category == category }
            if !types.isEmpty {
                SwiftUI.Section(category.title) {
                    ForEach(types) { type in
                        Button(type.name) { model.addLayer(type) }
                    }
                }
            }
        }
        let presets = model.userPresets.list().filter { $0.kind == .layer }
        if !presets.isEmpty {
            Divider()
            SwiftUI.Section("Your layer presets") {
                ForEach(presets) { p in Button(p.name) { model.addLayer(from: p) } }
            }
        }
    }
}

// MARK: - Transport

struct TransportBar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showSampleLyrics") private var showLyrics = false
    @AppStorage("sampleLyricsFont") private var lyricsFont = ""

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .trailing, spacing: 8) {
            previewRow
            // Loop length and size: what the export will be.
            HStack {
                Spacer()
                LoopLengthControls()
            }
        }
    }

    /// Play, scrub and the preview's own options.
    private var previewRow: some View {
        @Bindable var model = model
        return HStack(spacing: 14) {
            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            .keyboardShortcut(.space, modifiers: [])

            TimelineView(.animation(paused: !model.isPlaying)) { context in
                Slider(value: Binding(
                    get: { model.currentPhase(now: CACurrentMediaTime()) },
                    set: { model.scrub(to: $0) }), in: 0...0.9999)
            }

            Toggle("Check seam", isOn: Binding(get: { model.checkSeam }, set: { model.setCheckSeam($0) }))
                .toggleStyle(.button)
                .help("Plays the last second and the first second, repeatedly")

            Toggle("Lyrics", isOn: $showLyrics)
                .toggleStyle(.button)
                .help("Sample lyrics over the preview, where the text-safe area is. Never exported.")
            if showLyrics {
                LyricsFontMenu(font: $lyricsFont)
            }

            Picker("Preview", selection: $model.previewHeight) {
                Text("360p").tag(360)
                Text("540p").tag(540)
                Text("720p").tag(720)
            }
            .frame(width: 140)
        }
    }
}

/// Loop length: chosen by the loop solver from the variety and the layers'
/// speeds, or locked.
struct LoopLengthControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            if let locked = model.project.loop.lockedDuration {
                Stepper(value: Binding(
                    get: { locked },
                    set: { model.project.loop.lockedDuration = min(max($0, 1), LoopSolver.maxDuration) }),
                        in: 1...LoopSolver.maxDuration, step: 0.5) {
                    loopLabel
                }
            } else {
                Picker("Length", selection: $model.project.loop.variety) {
                    ForEach(Variety.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 100)
                .help("Shorter about 10s, Balanced about 20s, Longer about 30s")
                Picker("At most", selection: $model.project.loop.maxDuration) {
                    Text("No max").tag(Double?.none)
                    ForEach(maxChoices, id: \.self) { Text(String(format: "Max %gs", $0)).tag(Double?.some($0)) }
                }
                .labelsHidden()
                .frame(width: 96)
                .help("Keeps the loop at or under this length (smaller files); speeds are adjusted to fit if needed")
                loopLabel
            }
            Toggle(isOn: Binding(get: { model.isLengthLocked }, set: { model.setLengthLocked($0) })) {
                Image(systemName: model.isLengthLocked ? "lock.fill" : "lock.open")
            }
            .toggleStyle(.button)
            .help(model.isLengthLocked ? "Unlock the loop length" : "Lock the loop length while editing")
        }
    }

    /// The offered maximums, plus the project's own if it's another value (set by the assistant, say).
    private var maxChoices: [Double] {
        var cs: [Double] = [10, 15, 20, 30, 45]
        if let m = model.project.loop.maxDuration, !cs.contains(m) { cs.append(m); cs.sort() }
        return cs
    }

    private var loopLabel: some View {
        let adjusted = model.adjustedLayers
        let variety = model.project.loop.variety
        let longest = model.project.loop.maxDuration
        let outside = !model.isLengthLocked && longest == nil && !variety.range.contains(model.timing.duration)
        return HStack(spacing: 4) {
            Text(String(format: "Loop: %.1fs, %@", model.timing.duration, model.sizeEstimate))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            if outside {
                Text("(longer, to fit the speeds)")
                    .foregroundStyle(.secondary)
                    .help(String(format: "No length in the %@ range (%.0f–%.0fs) fits every layer's speed, so the loop is longer. Speed up the slow layers or lock the length.",
                                 variety.label, variety.range.lowerBound, variety.range.upperBound))
            }
            if !adjusted.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Speed changed by more than 5% to fit the loop: " + adjusted.map(\.name).joined(separator: ", "))
            }
        }
    }
}
