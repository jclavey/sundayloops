import LoopCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if let warning = model.gpuWarning ?? model.setupError {
                Text(warning)
                    .font(.callout)
                    .padding(6)
                    .frame(maxWidth: .infinity)
                    .background(Color.orange.opacity(0.3))
            }
            HStack(spacing: 0) {
                LayerList()
                    .frame(width: 210)
                    .background(Theme.panel)
                PreviewView(model: model)
                    .background(Color.black)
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
                TextField("Project name", text: $model.project.name)
                    .textFieldStyle(.plain)
                    .font(.headline)
                    .frame(width: 220)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showExport = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.gold)
            }
        }
        .sheet(isPresented: $model.showExport) {
            ExportSheet()
        }
    }
}

// MARK: - Layers

struct LayerList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            Text("Layers")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 12)
                .padding(.bottom, 6)
            List(selection: $model.selectedLayerID) {
                // Top of the stack first.
                ForEach($model.project.layers.reversed()) { $layer in
                    HStack {
                        Button {
                            layer.isVisible.toggle()
                        } label: {
                            Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                                .foregroundStyle(layer.isVisible ? Theme.blue : .secondary)
                        }
                        .buttonStyle(.plain)
                        VStack(alignment: .leading) {
                            Text(layer.name)
                            Text(layer.content.typeName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(layer.id)
                }
            }
            .scrollContentBackground(.hidden)
            Text("Adding and reordering layers comes in milestone 2.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(12)
        }
    }
}

// MARK: - Transport

struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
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

            Picker("Preview", selection: $model.previewHeight) {
                Text("360p").tag(360)
                Text("540p").tag(540)
                Text("720p").tag(720)
            }
            .frame(width: 140)

            Divider().frame(height: 18)

            Stepper(value: $model.project.duration, in: 3...60, step: 0.5) {
                Text(String(format: "Loop: %.1fs, %@", model.timing.duration, model.sizeEstimate))
                    .monospacedDigit()
            }
        }
    }
}
