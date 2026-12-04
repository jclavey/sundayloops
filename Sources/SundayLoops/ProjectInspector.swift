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
                        let _ = model.presetsChanged
                        let yours = model.userPalettes.list()
                        ForEach(["General", "Church seasons"], id: \.self) { group in
                            SwiftUI.Section(group) {
                                ForEach(Palettes.builtIn.filter { $0.group == group }) { p in
                                    Button(p.name) { model.setPalette(p.colors, action: "Palette: \(p.name)") }
                                }
                            }
                        }
                        if !yours.isEmpty {
                            SwiftUI.Section(UserPalettes.group) {
                                ForEach(yours) { p in
                                    Button(p.name) { model.setPalette(p.colors, action: "Palette: \(p.name)") }
                                }
                            }
                        }
                        Divider()
                        Menu("New Projects Start With") {
                            let chosen = model.userPalettes.newProjectPalette?.id ?? Palettes.standard.id
                            ForEach(model.userPalettes.all()) { p in
                                Toggle(p.name, isOn: Binding(get: { p.id == chosen },
                                                             set: { _ in model.setNewProjectPalette(p) }))
                            }
                        }
                        if !yours.isEmpty {
                            Menu("Move to Trash") {
                                ForEach(yours) { p in Button(p.name) { model.deletePalette(p) } }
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
                HStack(spacing: 8) {
                    Button("From Image…") { model.paletteFromImage() }
                    Button("Save Palette…") { model.savePalette() }
                        .help("Save these colours under a name, to use again from Presets")
                }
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
                HStack {
                    Text("Vignette colour")
                    Spacer()
                    Text("Palette").foregroundStyle(.secondary)
                    Toggle("Palette", isOn: Binding(
                        get: { model.project.grade.vignetteColor == .palette },
                        set: { on in
                            let current = model.project.grade.vignetteRGB(palette: model.project.palette)
                            model.perform(on ? "Vignette Follows Palette" : "Vignette Colour") {
                                $0.grade.vignetteColor = on ? .palette : .color(current)
                            }
                        }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .help("Fade towards the palette's darkest colour")
                    ColorWell(color: Binding(
                        get: { model.project.grade.vignetteRGB(palette: model.project.palette) },
                        set: { model.project.grade.vignetteColor = .color($0) }))
                        .disabled(model.project.grade.vignetteColor == .palette)
                        .help("What the vignette fades towards (black by default)")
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
                .disabled(Grade.settings.allSatisfy { model.project.grade[keyPath: $0.keyPath] == 0 }
                          && model.project.grade.vignetteColor == .black)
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
    var userPalettes: UserPalettes { .standard }

    /// Saves the project's palette under a name, offering to replace one with the same name.
    func savePalette() {
        let alert = NSAlert()
        alert.messageText = "Save Palette"
        alert.informativeText = "Saved palettes are in the palette Presets menu, and the AI assistant can use them by name."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            try userPalettes.save(name: name, colors: project.palette)
            fileError = nil
        } catch let e as PresetError where e.description.contains("already") {
            let confirm = NSAlert()
            confirm.messageText = "Replace the palette “\(name)”?"
            confirm.informativeText = "There's already a saved palette with that name."
            confirm.addButton(withTitle: "Replace")
            confirm.addButton(withTitle: "Cancel")
            guard confirm.runModal() == .alertFirstButtonReturn else { return }
            do { try userPalettes.save(name: name, colors: project.palette, replace: true) }
            catch { fileError = "Couldn't save the palette: \(error)" }
        } catch {
            fileError = "Couldn't save the palette: \(error)"
        }
        presetsChanged += 1
    }

    func deletePalette(_ palette: NamedPalette) {
        do { try userPalettes.delete(palette) } catch { fileError = "Couldn't delete the palette: \(error)" }
        presetsChanged += 1
    }

    /// The palette File › New starts with; the standard one clears the choice.
    func setNewProjectPalette(_ palette: NamedPalette) {
        do { try userPalettes.setNewProjectPalette(palette.id == Palettes.standard.id ? nil : palette.id) }
        catch { fileError = "Couldn't save the choice: \(error)" }
        presetsChanged += 1
    }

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
