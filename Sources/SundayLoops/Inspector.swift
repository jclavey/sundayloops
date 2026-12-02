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

                    Section("Layer") {
                        if i > 0 {
                            LabeledSlider("Opacity", value: $model.project.layers[i].opacity, range: 0...1)
                            Picker("Blend", selection: $model.project.layers[i].blendMode) {
                                ForEach(BlendMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                        }
                        HStack {
                            Text("Seed \(model.project.layers[i].seed)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("New seed") { model.newSeed(for: i) }
                        }
                    }

                    switch model.project.layers[i].content {
                    case .gradient:
                        GradientInspector(settings: gradientBinding(i))
                    case .morph:
                        MorphInspector(settings: morphBinding(i))
                    }
                }
                .padding(14)
            } else {
                Text("Select a layer")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    private func gradientBinding(_ i: Int) -> Binding<GradientSettings> {
        Binding(
            get: {
                if case .gradient(let g) = model.project.layers[i].content { return g }
                return GradientSettings()
            },
            set: { model.project.layers[i].content = .gradient($0) })
    }

    private func morphBinding(_ i: Int) -> Binding<MorphSettings> {
        Binding(
            get: {
                if case .morph(let m) = model.project.layers[i].content { return m }
                return MorphSettings()
            },
            set: { model.project.layers[i].content = .morph($0) })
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
                .disabled(colors.count <= 2)
            Button { colors.append(colors.last ?? RGB(0, 0, 0)) } label: { Image(systemName: "plus") }
                .disabled(colors.count >= 4)
        }
    }
}

struct GradientInspector: View {
    @Binding var settings: GradientSettings

    var body: some View {
        Section("Gradient") {
            Picker("Kind", selection: $settings.kind) {
                Text("Linear").tag(GradientSettings.Kind.linear)
                Text("Radial").tag(GradientSettings.Kind.radial)
            }
            .pickerStyle(.segmented)
            PaletteEditor(colors: $settings.colors)
            if settings.kind == .linear {
                LabeledSlider("Angle", value: $settings.angle, range: 0...360, format: "%.0f°")
            } else {
                LabeledSlider("Centre across", value: $settings.centerX, range: -0.9...0.9)
                LabeledSlider("Centre up", value: $settings.centerY, range: -0.5...0.5)
                LabeledSlider("Radius", value: $settings.radius, range: 0.2...2)
            }
        }
        Section("Motion: continuous") {
            Stepper(value: $settings.turns, in: -3...3) {
                Text(settings.turns == 0 ? "Still" : "\(settings.turns) \(abs(settings.turns) == 1 ? "turn" : "turns") per loop")
            }
            Text(settings.kind == .linear ? "The gradient rotates." : "The centre circles.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct MorphInspector: View {
    @Binding var settings: MorphSettings

    var body: some View {
        Section("Colours") {
            PaletteEditor(colors: $settings.colors)
        }
        Section("Shape") {
            LabeledSlider("Scale", value: $settings.scale, range: MorphSettings.scaleRange)
            LabeledSlider("Warp", value: $settings.warp, range: MorphSettings.warpRange)
            LabeledSlider("Contrast", value: $settings.contrast, range: MorphSettings.contrastRange)
        }
        Section("Motion: wander") {
            LabeledSlider("Speed", value: $settings.speed, range: MorphSettings.speedRange, format: "%.3f")
            Text("Drifts and returns by another route. Fits any loop length.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
