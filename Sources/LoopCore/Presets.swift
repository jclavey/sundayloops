import Foundation

// Presets: whole designs to start from, and single layers to add. Built-in
// presets are made in code from the layer types and palettes, with no image
// files. The user's own are saved as `.mbg` packages in Application Support.

public struct Preset: Identifiable, Sendable {
    public enum Kind: String, Sendable { case project, layer }

    /// "midnight-silk" for a built-in; "user/project/Name" or "user/layer/Name" for the user's own.
    public var id: String
    public var name: String
    public var group: String
    public var summary: String
    public var kind: Kind
    /// For a layer preset, a project holding just that layer (and the
    /// palette it was made with).
    public var project: Project
    /// The user's own: its package, which holds any images and a thumbnail.
    public var url: URL?

    public var isBuiltIn: Bool { url == nil }

    /// A new project from this preset, with new layer ids.
    public func newProject() -> Project {
        var p = project
        p.name = name
        for i in p.layers.indices { p.layers[i].id = UUID() }
        return p
    }

    /// A layer preset's layer, with a new id.
    public func newLayer() -> Layer? {
        guard kind == .layer, var l = project.layers.last else { return nil }
        l.id = UUID()
        return l
    }
}

public enum Presets {
    public static let groups = ["General", "Church seasons"]

    public static func find(_ id: String) -> Preset? { builtIn.first { $0.id == id } }

    /// A layer of `type` following the palette, with settings on top. The
    /// background is opaque with normal blending.
    static func layer(_ type: LayerType, seed: UInt32, background: Bool = false, opacity: Double? = nil,
                      blend: BlendMode? = nil, name: String? = nil, _ settings: [String: ParamValue] = [:]) -> Layer {
        var l = Layer(type, name: background ? "Background" : name, seed: seed, followingPalette: true)
        if background { l.opacity = 1; l.blendMode = .normal }
        if let opacity { l.opacity = opacity }
        if let blend { l.blendMode = blend }
        for (k, v) in settings { l.content[k] = v }
        return l
    }

    static func preset(_ id: String, _ name: String, _ group: String, _ summary: String, palette: String,
                       grade: Grade = .presetDefault, _ layers: [Layer]) -> Preset {
        let p = Project(name: name, layers: layers, palette: Palettes.find(palette)!.colors, grade: grade)
        return Preset(id: id, name: name, group: group, summary: summary, kind: .project, project: p)
    }

    static func n(_ d: Double) -> ParamValue { .number(d) }

    public static let builtIn: [Preset] = [
        preset("midnight-silk", "Midnight silk", "General",
               "Gold and blue silk waves over a deep blue mesh, with a few drifting glints.", palette: "midnight-gold", [
                layer(.mesh, seed: 11, background: true, ["speed": n(0.03), "softness": n(1.1)]),
                layer(.aurora, seed: 12, opacity: 0.55, ["bands": n(3), "speed": n(0.04), "height": n(0.18)]),
                layer(.dust, seed: 13, opacity: 0.6),
               ]),
        preset("golden-bokeh", "Golden bokeh", "General",
               "Soft out-of-focus lights drifting over a dark blue gradient.", palette: "midnight-gold", [
                layer(.gradient, seed: 21, background: true, ["kind": .choice("radial"), "radius": n(1.2), "rotationSpeed": n(0)]),
                layer(.bokeh, seed: 22, opacity: 0.55),
                layer(.dust, seed: 23, opacity: 0.5),
               ]),
        preset("gentle-snow", "Gentle snow", "General",
               "Slow snow falling through a cold blue night, with low mist.", palette: "deep-ocean", [
                layer(.gradient, seed: 31, background: true, ["angle": n(90), "rotationSpeed": n(0)]),
                layer(.fog, seed: 32, opacity: 0.35, ["density": n(0.4)]),
                layer(.snow, seed: 33, opacity: 0.8, ["density": n(90), "speed": n(0.05)]),
               ]),
        preset("rising-embers", "Rising embers", "General",
               "Glowing embers rising over deep red and orange.", palette: "ember", [
                layer(.gradient, seed: 41, background: true, ["kind": .choice("radial"), "centerY": n(-0.4), "radius": n(1.4), "rotationSpeed": n(0)]),
                layer(.blobs, seed: 42, opacity: 0.3, ["count": n(4), "speed": n(0.03)]),
                layer(.embers, seed: 43, opacity: 0.8),
               ]),
        preset("starry-night", "Starry night", "General",
               "A slowly drifting starfield over violet night colours.", palette: "dusk", [
                layer(.mesh, seed: 51, background: true, ["speed": n(0.02)]),
                layer(.morph, seed: 52, opacity: 0.25, ["speed": n(0.03)]),
                layer(.stars, seed: 53),
               ]),
        preset("deep-waters", "Deep waters", "General",
               "Slow teal colour drifting like light under water.", palette: "deep-ocean", grade: .presetDarker, [
                layer(.mesh, seed: 61, background: true, ["speed": n(0.04)]),
                layer(.morph, seed: 62, opacity: 0.4, ["speed": n(0.04), "scale": n(1.4)]),
                layer(.blobs, seed: 63, opacity: 0.3, ["count": n(5), "speed": n(0.03)]),
               ]),
        preset("northern-lights", "Northern lights", "General",
               "Green aurora curtains over a dark sky with faint stars.", palette: "forest", [
                layer(.gradient, seed: 71, background: true, ["angle": n(90), "rotationSpeed": n(0)]),
                layer(.stars, seed: 72, opacity: 0.6),
                layer(.aurora, seed: 73, opacity: 0.6, ["look": .choice("aurora"), "speed": n(0.04)]),
               ]),
        preset("quiet-mist", "Quiet mist", "General",
               "Grey-blue mist rolling slowly, with a little dust in the light.", palette: "silver", [
                layer(.gradient, seed: 81, background: true, ["kind": .choice("radial"), "radius": n(1.3), "rotationSpeed": n(0)]),
                layer(.fog, seed: 82, opacity: 0.5),
                layer(.dust, seed: 83, opacity: 0.5),
               ]),
        preset("advent-candlelight", "Advent candlelight", "Church seasons",
               "Warm points of light and a soft light leak over Advent purple.", palette: "advent", [
                layer(.gradient, seed: 91, background: true, ["kind": .choice("radial"), "radius": n(1.2), "rotationSpeed": n(0)]),
                layer(.flare, seed: 92, opacity: 0.45, ["look": .choice("leak")]),
                layer(.bokeh, seed: 93, opacity: 0.5),
               ]),
        preset("christmas-night", "Christmas night", "Church seasons",
               "Snow falling past deep red and gold lights.", palette: "christmas", [
                layer(.mesh, seed: 101, background: true, ["speed": n(0.03)]),
                layer(.bokeh, seed: 102, opacity: 0.4),
                layer(.snow, seed: 103, opacity: 0.7, ["density": n(70), "speed": n(0.05)]),
               ]),
        preset("epiphany-light", "Epiphany light", "Church seasons",
               "Thin trails of gold light crossing a deep blue sky.", palette: "epiphany", [
                layer(.gradient, seed: 111, background: true, ["angle": n(60), "rotationSpeed": n(0)]),
                layer(.streaks, seed: 112, opacity: 0.5, ["density": n(10)]),
                layer(.dust, seed: 113, opacity: 0.5),
               ]),
        preset("lenten-mist", "Lenten mist", "Church seasons",
               "Muted purple mist moving slowly: quiet and reflective.", palette: "lent", [
                layer(.gradient, seed: 121, background: true, ["angle": n(90), "rotationSpeed": n(0)]),
                layer(.fog, seed: 122, opacity: 0.8, ["density": n(0.75)]),
               ]),
        preset("easter-morning", "Easter morning", "Church seasons",
               "Pale gold rays of light breaking through, with dust in the beams.", palette: "easter", [
                layer(.gradient, seed: 131, background: true, ["angle": n(90), "rotationSpeed": n(0)]),
                layer(.rays, seed: 132, opacity: 0.45, ["originY": n(0.9)]),
                layer(.dust, seed: 133, opacity: 0.5),
               ]),
        preset("pentecost-fire", "Pentecost fire", "Church seasons",
               "Flame-coloured glows and rising embers.", palette: "pentecost", [
                layer(.mesh, seed: 141, background: true, ["speed": n(0.04)]),
                layer(.blobs, seed: 142, opacity: 0.35, ["count": n(5), "speed": n(0.04)]),
                layer(.embers, seed: 143, opacity: 0.8),
               ]),
        preset("ordinary-time", "Ordinary time", "Church seasons",
               "Calm green colour drifting slowly, with soft lights.", palette: "ordinary", grade: .presetDarker, [
                layer(.mesh, seed: 151, background: true, ["speed": n(0.03)]),
                layer(.morph, seed: 152, opacity: 0.3, ["speed": n(0.03)]),
                layer(.bokeh, seed: 153, opacity: 0.35),
               ]),
    ]
}

extension Grade {
    /// Built-in presets' grade: a light vignette.
    static var presetDefault: Grade {
        var g = Grade()
        g.vignette = 0.3
        return g
    }

    /// For presets whose background takes a mid-tone palette colour.
    static var presetDarker: Grade {
        var g = presetDefault
        g.brightness = -0.5
        return g
    }
}

/// The user's own presets: `.mbg` packages in `Projects/` and `Layers/`
/// under `folder`, so they keep their images and thumbnails.
public struct UserPresets: Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    /// Application Support/SundayLoops/Presets, shared by the app and the MCP server.
    public static var standard: UserPresets {
        UserPresets(folder: URL.applicationSupportDirectory.appending(path: AppInfo.name).appending(path: "Presets"))
    }

    func subfolder(_ kind: Preset.Kind) -> URL {
        folder.appending(path: kind == .project ? "Projects" : "Layers")
    }

    public func list() -> [Preset] {
        var out: [Preset] = []
        for kind in [Preset.Kind.project, .layer] {
            let dir = subfolder(kind)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending })
            where url.pathExtension == ProjectFile.fileExtension {
                guard let p = try? ProjectFile.load(from: url), !p.layers.isEmpty else { continue }
                let name = url.deletingPathExtension().lastPathComponent
                out.append(Preset(id: "user/\(kind.rawValue)/\(name)", name: name, group: "Yours",
                                  summary: kind == .layer ? "\(p.layers[0].content.typeName) layer" : "\(p.layers.count) layers",
                                  kind: kind, project: p, url: url))
            }
        }
        return out
    }

    public func find(_ id: String) -> Preset? { list().first { $0.id == id } }

    /// Saves a whole project as a preset. `images`: the project's assets
    /// folder; the images it uses are copied into the preset. Refuses to replace one with the same name unless `replace`.
    @discardableResult
    public func save(project: Project, name: String, thumbnailPNG: Data?, images: URL?, replace: Bool = false) throws -> Preset {
        try write(project, name: name, kind: .project, thumbnailPNG: thumbnailPNG, images: images, replace: replace)
    }

    /// Saves one layer (above the background) as a preset, with the
    /// project's palette, so it looks the same until the palette changes.
    @discardableResult
    public func save(layer: Layer, palette: [RGB], name: String, thumbnailPNG: Data?, images: URL?,
                     replace: Bool = false) throws -> Preset {
        guard layer.content.type.canBeOverlay else { throw PresetError("\(layer.content.typeName) can only be a background") }
        let p = Project(name: name, layers: [layer], palette: palette)
        return try write(p, name: name, kind: .layer, thumbnailPNG: thumbnailPNG, images: images, replace: replace)
    }

    func write(_ project: Project, name: String, kind: Preset.Kind, thumbnailPNG: Data?, images: URL?,
               replace: Bool) throws -> Preset {
        let clean = Self.fileName(name)
        guard !clean.isEmpty else { throw PresetError("A preset needs a name") }
        let dir = subfolder(kind)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "\(clean).\(ProjectFile.fileExtension)")
        if FileManager.default.fileExists(atPath: url.path) && !replace {
            throw PresetError("There's already a \(kind.rawValue) preset called \"\(clean)\"")
        }
        var p = project
        p.name = clean
        try ProjectFile.save(p, to: url, thumbnailPNG: thumbnailPNG)
        if let images, !p.images.isEmpty {
            try ImageAssets.bringImages(of: p, from: images, to: ImageAssets.folder(forProjectAt: url))
        }
        return Preset(id: "user/\(kind.rawValue)/\(clean)", name: clean, group: "Yours", summary: "",
                      kind: kind, project: p, url: url)
    }

    /// Moves a preset to the Trash, so it can be put back.
    public func delete(_ preset: Preset) throws {
        guard let url = preset.url else { throw PresetError("Built-in presets can't be deleted") }
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// A name usable as a file name: no slashes or colons, no leading dot.
    static func fileName(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        return String(s.prefix(80))
    }
}

public struct PresetError: Error, CustomStringConvertible {
    public var description: String
    init(_ s: String) { description = s }
}
