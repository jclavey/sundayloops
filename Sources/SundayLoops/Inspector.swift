import AppKit
import LoopCore
import SwiftUI

struct Inspector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ScrollView {
            if let i = model.selectedIndex {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Name", text: $model.project.layers[i].name)
                        .font(.headline)
                        .textFieldStyle(.plain)
                    Text(model.project.layers[i].content.typeName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.project.layers[i].isLocked {
                        Label("Locked. Unlock it in the layer list to edit.", systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.lightGold)
                    }

                    Section("Layer") {
                        if i == 0 {
                            Picker("Type", selection: Binding(
                                get: { model.project.layers[0].content.type.id },
                                set: { model.setBackgroundType($0) })) {
                                ForEach(LayerTypes.all.filter(\.canBeBackground)) { Text($0.name).tag($0.id) }
                            }
                        }
                        if i > 0 {
                            LabeledSlider("Opacity", value: $model.project.layers[i].opacity, range: 0...1)
                            Picker("Blend", selection: $model.project.layers[i].blendMode) {
                                ForEach(BlendMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                        }
                        HStack {
                            Text(verbatim: "Seed \(model.project.layers[i].seed)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("New seed") { model.newSeed(for: i) }
                        }
                    }

                    LayerSettings(content: $model.project.layers[i].content, layerID: model.project.layers[i].id)
                }
                .disabled(model.project.layers[i].isLocked)
                .padding(14)
            } else {
                Text("Select a layer")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }
}

struct Section<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .padding(.top, 4)
    }
}

struct LabeledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format = "%.2f"

    init(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, format: String = "%.2f") {
        self.label = label
        _value = value
        self.range = range
        self.format = format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: format, value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}

struct PaletteEditor: View {
    @Binding var colors: [RGB]
    var minCount = 2
    var maxCount = 4

    var body: some View {
        HStack {
            ForEach(colors.indices, id: \.self) { i in
                ColorPicker("", selection: Binding(
                    get: { Color(.sRGB, red: colors[i].r, green: colors[i].g, blue: colors[i].b) },
                    set: { c in
                        if let ns = NSColor(c).usingColorSpace(.sRGB) {
                            colors[i] = RGB(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
                        }
                    }), supportsOpacity: false)
                    .labelsHidden()
            }
            Spacer()
            Button { colors.removeLast() } label: { Image(systemName: "minus") }
                .disabled(colors.count <= minCount)
            Button { colors.append(colors.last ?? RGB(0, 0, 0)) } label: { Image(systemName: "plus") }
                .disabled(colors.count >= maxCount)
        }
    }
}

/// A layer type's settings panel, generated from its declaration: one section
/// per settings group, one control per setting.
struct LayerSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var content: LayerContent
    let layerID: UUID

    var body: some View {
        let type = content.type
        ForEach(type.groups, id: \.self) { group in
            let specs = type.params.filter { $0.group == group && content.isVisible($0) }
            if !specs.isEmpty {
                Section(group) {
                    ForEach(specs, id: \.id) { spec in
                        ParamControl(spec: spec, content: $content)
                    }
                    if specs.contains(where: { $0.id == type.motion.speedParamID }) {
                        motionCaption
                    }
                }
            }
        }
    }

    @ViewBuilder private var motionCaption: some View {
        let type = content.type
        if case .continuous(_, _, let noun) = type.motion, content.motion != .still {
            let n = model.plan.cycles(for: layerID)
            let change = model.plan.speedChange(for: layerID) * 100
            Text(String(format: "%d %@ per loop (speed %+.1f%% to fit). %@", n, n == 1 ? noun : noun + "s", change, type.motionNote))
                .font(.caption)
                .foregroundStyle(model.plan.isAdjusted(layerID) ? .orange : .secondary)
        } else if !type.motionNote.isEmpty, content.motion != .still {
            Text(type.motionNote).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// An image setting: the chosen file, and buttons to choose or clear it.
/// Works for any layer type's image settings.
struct ImagePicker: View {
    @Environment(AppModel.self) private var model
    let spec: ParamSpec
    @Binding var content: LayerContent

    var body: some View {
        let name = content.image(spec.id)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(spec.label)
                Spacer()
                if name != nil {
                    Button("Clear") { content.set(spec.id, "") }
                }
                Button(name == nil ? "Choose…" : "Replace…") {
                    if let file = model.chooseImage() { content.set(spec.id, file) }
                }
            }
            if let name {
                Text(ImageAssets.displayName(name))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if !model.hasImage(name) {
                    Text("Missing from this project's assets.").font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text("No image chosen").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The control for one setting, chosen by its kind.
struct ParamControl: View {
    let spec: ParamSpec
    @Binding var content: LayerContent

    private var number: Binding<Double> {
        Binding(get: { content.number(spec.id) }, set: { content.set(spec.id, $0) })
    }

    var body: some View {
        switch spec.kind {
        case .number(let range, let format):
            LabeledSlider(spec.label, value: number, range: range, format: format)

        case .signedSpeed(let range, let format, let directions):
            let v = content.number(spec.id)
            Picker(spec.label, selection: Binding(
                get: { v == 0 ? 0 : (v > 0 ? 1 : -1) },
                set: { (d: Int) in
                    let magnitude = v != 0 ? abs(v) : range.lowerBound + (range.upperBound - range.lowerBound) / 5
                    content.set(spec.id, Double(d) * magnitude)
                })) {
                Text("Still").tag(0)
                Text(directions.0).tag(1)
                Text(directions.1).tag(-1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            if v != 0 {
                LabeledSlider(spec.label, value: Binding(
                    get: { abs(content.number(spec.id)) },
                    set: { content.set(spec.id, (content.number(spec.id) < 0 ? -1 : 1) * $0) }),
                              range: range, format: format)
            }

        case .choice(let choices):
            let picker = Picker(spec.label, selection: Binding(get: { content.choice(spec.id) }, set: { content.set(spec.id, $0) })) {
                ForEach(choices, id: \.id) { Text($0.label).tag($0.id) }
            }
            if choices.count <= 3 { picker.pickerStyle(.segmented) } else { picker.pickerStyle(.menu) }

        case .colors(let lo, let hi):
            PaletteEditor(colors: Binding(get: { content.colors(spec.id) }, set: { content.set(spec.id, $0) }),
                          minCount: lo, maxCount: hi)

        case .toggle:
            Toggle(spec.label, isOn: Binding(get: { content.toggle(spec.id) }, set: { content.set(spec.id, $0) }))

        case .image:
            ImagePicker(spec: spec, content: $content)
        }
    }
}
