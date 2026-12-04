import AppKit
import LoopCore
import SwiftUI

/// The project's palette, motion intensity, final grade and text-safe dimming.
struct ProjectInspector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            Section("Palette") {
                PaletteEditor(colors: $model.project.palette, minCount: Palettes.count.lowerBound,
                              maxCount: Palettes.count.upperBound)
                HStack(spacing: 8) {
                    Menu("Presets") {
                        ForEach(["General", "Church seasons"], id: \.self) { group in
                            SwiftUI.Section(group) {
                                ForEach(Palettes.builtIn.filter { $0.group == group }) { p in
                                    Button(p.name) { model.setPalette(p.colors, action: "Palette: \(p.name)") }
                                }
                            }
                        }
                    }
                    Menu("Random") {
                        Button("Any") { model.randomPalette(nil) }
                        ForEach(Palettes.Scheme.allCases, id: \.self) { s in
                            Button(s.rawValue.capitalized) { model.randomPalette(s) }
                        }
                    }
                }
                Button("From Image…") { model.paletteFromImage() }
                Text(followingText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Motion") {
                LabeledSlider("Intensity", value: $model.project.loop.motionIntensity,
                              range: LoopSettings.motionIntensityRange, format: "×%.2f")
                HStack {
                    Text("Scales every layer's speed. Each stays within its own range.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") { model.perform("Reset Motion Intensity") { $0.loop.motionIntensity = 1 } }
                        .disabled(model.project.loop.motionIntensity == 1)
                }
            }

            Section("Grade") {
                ForEach(Grade.settings, id: \.id) { s in
                    LabeledSlider(s.label, value: $model.project.grade[dynamicMember: s.keyPath], range: s.range, format: s.format)
                }
                HStack {
                    Text("Tint colour")
                    Spacer()
                    ColorWell(color: $model.project.grade.tint)
                }
                Button("Reset Grade") {
                    // Text-safe dimming has its own section, so it's kept.
                    model.perform("Reset Grade") { p in
                        var g = Grade()
                        g.textSafe = p.grade.textSafe
                        g.textSafeAmount = p.grade.textSafeAmount
                        p.grade = g
                    }
                }
                .disabled(Grade.settings.allSatisfy { model.project.grade[keyPath: $0.keyPath] == 0 })
            }

            Section("Text safe") {
                Picker("Dim", selection: $model.project.grade.textSafe) {
                    ForEach(TextSafeArea.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if model.project.grade.textSafe != .off {
                    LabeledSlider("Amount", value: $model.project.grade.textSafeAmount, range: Grade.textSafeAmountRange)
                }
                Text("Darkens where the lyrics go. Turn on Lyrics below the preview to see sample text there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }

    private var followingText: String {
        let names = model.project.layers.filter { l in l.content.type.params.contains { l.content.isLinked($0.id) } }.map(\.name)
        return names.isEmpty
            ? "No layer follows the palette. Turn on Palette by a layer's colours to use it."
            : "Followed by: " + names.joined(separator: ", ")
    }
}

extension Binding where Value == Grade {
    subscript(dynamicMember keyPath: WritableKeyPath<Grade, Double>) -> Binding<Double> {
        Binding<Double>(get: { wrappedValue[keyPath: keyPath] }, set: { wrappedValue[keyPath: keyPath] = $0 })
    }
}

/// One colour, edited with the system colour panel.
struct ColorWell: View {
    @Binding var color: RGB

    var body: some View {
        ColorPicker("", selection: Binding(
            get: { Color(.sRGB, red: color.r, green: color.g, blue: color.b) },
            set: { c in
                if let ns = NSColor(c).usingColorSpace(.sRGB) {
                    color = RGB(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
                }
            }), supportsOpacity: false)
            .labelsHidden()
    }
}

extension AppModel {
    func setPalette(_ colors: [RGB], action: String) {
        perform(action) { $0.palette = colors }
    }

    func randomPalette(_ scheme: Palettes.Scheme?) {
        setPalette(Palettes.random(seed: UInt32.random(in: 1...UInt32.max), scheme: scheme), action: "Random Palette")
    }

    func paletteFromImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose an image to take the palette's colours from."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            setPalette(try Palettes.extract(from: url), action: "Palette from Image")
            fileError = nil
        } catch {
            fileError = "Couldn't read colours from \(url.lastPathComponent): \(error)"
        }
    }
}
