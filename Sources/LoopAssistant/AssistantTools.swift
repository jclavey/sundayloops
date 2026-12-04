import Foundation
import LoopCore
import LoopExport
import LoopRender

/// The AI assistant's tools: read the project, list the layer types, change
/// layers, the loop and export settings, render stills, run the checks and
/// export. Every change is checked against `Limits` (settings, stack, loop
/// length, speeds) and `ComfortCheck` (brightness, flashing) before it's
/// made, and refused with the reasons if it breaks them. Locked layers are
/// left alone.
public final class AssistantTools: ToolProvider {
    public var session: ProjectSession?
    /// Opens a project file for the tools to work on. By default a
    /// `FileSession`; in the app, it opens the file in the app's window.
    public var openFile: ((URL) throws -> ProjectSession)?
    /// Run the brightness and flash checks on every change. Tests turn this
    /// off where it isn't what they test, to save time.
    public var checksComfort = true
    /// Where the user's own presets are (the app's, by default).
    public var userPresets = UserPresets.standard
    /// Where the user's own palettes are (the app's, by default).
    public var userPalettes = UserPalettes.standard

    private var previewRenderer: Renderer?
    private var checkRenderer: Renderer?
    private var comfortCache: [Data: ComfortCheck.Result] = [:]

    public init(session: ProjectSession? = nil) {
        self.session = session
    }

    // MARK: - Description

    public var instructions: String {
        """
        SundayLoops builds seamlessly looping motion backgrounds (mp4) that play behind song lyrics in \
        presentation software. A project is a stack of layers: one background (layer 0), then effects and \
        particles composited on top in order. Every layer loops; the loop length is chosen by the loop solver \
        from the layers' speeds and the loop settings, so it changes as layers change.

        Typical use: open_project, or create_project (from a preset in list_presets is a quick start); list_layer_types to see what's available and each \
        setting's range; add_layer and update_layer to build the look; render_still to see it (do look, at a \
        few phases); check before export; export. Keep backgrounds dark and calm so white lyrics stay readable. \
        randomise gives checked variations of the design; set_text_safe dims where the lyrics go.

        Practical tips:
        - File size: a slow layer (fog, for example) can make the solver pick a long loop. To keep files small, \
        set a maximum with set_loop max_duration (20 is a good default), which still lets the solver pick a \
        shorter length that fits, or lock the exact length with locked_duration. Either way the solver adjusts \
        each layer's speed to fit, and refuses if a speed would go too far past its limit.
        - Calmer or livelier: set_loop motion_intensity scales every layer's speed at once (0 to 2; each \
        layer stays within its own speed range, so at 0 most are still, snow and streaks keep their slowest, and \
        particles keep fading in and out), rather than changing each layer.
        - Frame rate: 30 fps is fine for ProPresenter and about half the size of 60 (set_export fps).
        - Colour: screen and add blends lighten towards the colour underneath, so gold over green can turn \
        olive. Use normal blend when a layer's colour must stay true.

        If the SundayLoops app is running, the tools work on the project open in it: changes show live in its \
        preview and each can be undone there, and open_project and create_project open the file in the app. \
        Otherwise they work on project files directly.

        Changes are refused, with the reasons, if a value is outside its range, a layer is in the wrong place, \
        the loop solver would push a speed past its limit, the result is too bright for lyrics on top, or it \
        would flash. Read the reason and correct the request. Locked layers can't be changed: ask the user.
        """
    }

    static let layerRef: JSON = [
        "type": ["integer", "string"],
        "description": "The layer: its index in the stack (0 is the background), its id, or its name",
    ]

    static let layerFields: [String: JSON] = [
        "name": ["type": "string", "description": "Name shown in the layer list"],
        "settings": [
            "type": "object",
            "description": "Setting values by id, as list_layer_types gives them: numbers, choice ids (strings), colours as lists of hex strings, toggles as booleans. Settings left out keep their values.",
            "additionalProperties": true,
        ],
        "opacity": ["type": "number", "minimum": 0, "maximum": 1],
        "blend_mode": ["type": "string", "enum": .array(BlendMode.allCases.map { .string($0.rawValue) }),
                       "description": "How the layer combines with those below. screen and add brighten (good for light, particles and glows); multiply darkens; softLight adds contrast"],
        "seed": ["type": "integer", "minimum": 0, "maximum": .number(Double(UInt32.max)),
                 "description": "Random seed for the layer's pattern. A different seed gives a different arrangement of the same look"],
        "visible": ["type": "boolean"],
    ]

    static func schema(_ props: [String: JSON], required: [String] = []) -> JSON {
        ["type": "object", "properties": .object(props), "required": .array(required.map { .string($0) }),
         "additionalProperties": false]
    }

    public var tools: [ToolSpec] {
        [
            ToolSpec("open_project", "Open a SundayLoops project (.mbg package, or project .json) for the other tools to work on. Returns the project, as get_project.",
                     Self.schema(["path": ["type": "string", "description": "Path to the .mbg or .json file"]], required: ["path"])),
            ToolSpec("create_project", "Create a new project file, with just a background layer or from a preset, and open it. Without a preset it starts with the palette chosen for new projects (see list_palettes). Refuses to replace an existing file.",
                     Self.schema([
                        "path": ["type": "string", "description": "Where to save it, ending .mbg (or .json for a bare project file)"],
                        "name": ["type": "string", "description": "Project name; used in export file names. Defaults to the file name"],
                        "background": ["type": "string", "description": "Layer type id for the background (see list_layer_types; default gradient)"],
                        "settings": Self.layerFields["settings"]!,
                        "preset": ["type": "string", "description": "Start from this project preset (an id from list_presets) instead of a bare background"],
                     ], required: ["path"])),
            ToolSpec("get_project", "The open project: every layer with all its settings, the loop settings and the length the loop solver chose, export settings, and any limits the project already breaks.",
                     Self.schema([:])),
            ToolSpec("list_layer_types", "The layer types: what each looks like, whether it can be the background or go above it, how it moves and loops, and every setting with its range, choices, unit and default.",
                     Self.schema(["types": ["type": "array", "items": ["type": "string"], "description": "Only these type ids (default: all)"]])),
            ToolSpec("add_layer", "Add a layer above the background, of a type or from one of the user's layer presets. Returns its index and id.",
                     Self.schema(Self.layerFields.merging([
                        "type": ["type": "string", "description": "Layer type id (see list_layer_types)"],
                        "preset": ["type": "string", "description": "Instead of type: a layer preset id from list_presets"],
                        "position": ["type": "integer", "minimum": 1, "description": "Stack index to insert at: 1 is just above the background. Default: the top"],
                     ]) { $1 })),
            ToolSpec("update_layer", "Change a layer: its settings, name, opacity, blend mode, seed or visibility, or its type (settings both types share, such as colours, are kept). Locked layers can't be changed.",
                     Self.schema(Self.layerFields.merging([
                        "layer": Self.layerRef,
                        "type": ["type": "string", "description": "Change to this layer type id"],
                     ]) { $1 }, required: ["layer"])),
            ToolSpec("remove_layer", "Remove a layer. The background and locked layers can't be removed.",
                     Self.schema(["layer": Self.layerRef], required: ["layer"])),
            ToolSpec("move_layer", "Move a layer up or down the stack. Nothing goes below the background.",
                     Self.schema(["layer": Self.layerRef,
                                  "position": ["type": "integer", "minimum": 1, "description": "New stack index: 1 is just above the background"]],
                                 required: ["layer", "position"])),
            ToolSpec("set_loop", "Loop length and motion settings. By default the loop solver picks a length near the variety's target (shorter 10s, balanced 20s, longer 30s) that fits every layer's speed. A maximum length keeps it at or under that many seconds; locking the length fixes it exactly (and wins over a maximum). Both adjust speeds to fit where needed. Motion intensity scales every layer's speed.",
                     Self.schema([
                        "variety": ["type": "string", "enum": .array(Variety.allCases.map { .string($0.rawValue) })],
                        "locked_duration": ["type": ["number", "null"], "description": "Fix the loop to this many seconds (1 to 60); null to unlock"],
                        "max_duration": ["type": ["number", "null"], "description": "Keep the loop at or under this many seconds (1 to 60); null for no maximum"],
                        "motion_intensity": ["type": "number", "description": "Scales every layer's speed, 0 (as still as each layer allows) to 2 (livelier); 1 is as set. Each layer stays within its own speed range."],
                     ])),
            ToolSpec("set_export", "Export settings: resolution, frame rate and quality (bitrate).",
                     Self.schema([
                        "resolution": ["type": "string", "enum": .array(ExportSettings.Resolution.allCases.map { .string(String($0.size.height)) })],
                        "fps": ["type": "integer", "enum": .array(ExportSettings.frameRates.map { .number(Double($0)) })],
                        "quality": ["type": "string", "enum": .array(ExportSettings.Quality.allCases.map { .string($0.rawValue) })],
                     ])),
            ToolSpec("list_palettes", "The palettes: built-in (general and church seasons) and the user's own saved ones, each from dark to light; which one new projects start with; and the schemes for random palettes.",
                     Self.schema([:])),
            ToolSpec("save_palette", "Save a palette under a name (a brand's colours, say, \"CCD Christmas 2026\"), so it can be used again by name in set_palette and in the app's palette menu. Saves the open project's palette unless colors are given.",
                     Self.schema([
                        "name": ["type": "string"],
                        "colors": ["type": "array", "items": ["type": "string"], "minItems": 3, "maxItems": 5, "description": "Hex colours, dark to light (default: the open project's palette)"],
                        "replace": ["type": "boolean", "description": "Replace a saved palette of the same name (default false)"],
                        "for_new_projects": ["type": "boolean", "description": "Also make new projects (without a preset) start with it"],
                     ], required: ["name"])),
            ToolSpec("set_palette", "Set the project palette: 3 to 5 colours, from dark to light by convention. Layers whose colours are \"palette\" follow it, each taking the colours its setting picks (backgrounds the darkest, particles and light the lightest), so this recolours them. Give exactly one of colors, preset, random or from_image.",
                     Self.schema([
                        "colors": ["type": "array", "items": ["type": "string"], "minItems": 3, "maxItems": 5, "description": "Hex colours, dark to light"],
                        "preset": ["type": "string", "description": "A palette from list_palettes, built-in or saved: its id or name"],
                        "random": ["type": "object", "description": "A harmonious random palette: {\"seed\": integer, \"scheme\": analogous | complementary | triadic | monochrome}; both optional",
                                   "properties": ["seed": ["type": "integer"], "scheme": ["type": "string", "enum": .array(Palettes.Scheme.allCases.map { .string($0.rawValue) })]]],
                        "from_image": ["type": "string", "description": "Path to an image to take the main colours from"],
                     ])),
            ToolSpec("set_grade", "The final grade, over the whole picture: brightness (stops, -1 to 1), contrast (-0.5 to 0.5), saturation (-1 greyscale to 1), a tint colour and its amount (0 to 1), and vignette (0 to 1, darkens the edges, which also helps lyrics stand out) with the colour it fades towards (black by default). Values left out are kept; all zero is no change.",
                     Self.schema([
                        "brightness": ["type": "number", "minimum": -1, "maximum": 1],
                        "contrast": ["type": "number", "minimum": -0.5, "maximum": 0.5],
                        "saturation": ["type": "number", "minimum": -1, "maximum": 1],
                        "tint": ["type": "string", "description": "Hex colour"],
                        "tint_amount": ["type": "number", "minimum": 0, "maximum": 1],
                        "vignette": ["type": "number", "minimum": 0, "maximum": 1],
                        "vignette_color": ["type": "string", "description": "What the edges fade towards: a hex colour (\"#000000\", black, is the default), or \"palette\" for the palette's darkest"],
                        "reset": ["type": "boolean", "description": "Start from no change before applying the others"],
                     ])),
            ToolSpec("set_text_safe", "Text-safe dimming: darkens the area where the lyrics go, with soft edges, so they stay readable. Part of the final grade.",
                     Self.schema([
                        "area": ["type": "string", "enum": .array(TextSafeArea.allCases.map { .string($0.rawValue) }),
                                 "description": "centre (a soft oval over the middle), lowerThird (a soft band across the bottom third) or off"],
                        "amount": ["type": "number", "minimum": 0, "maximum": 1, "description": "How much to darken it: 1 takes off 70% of the light (default 0.5)"],
                     ])),
            ToolSpec("randomise", "Randomise the design: new seeds and settings moved from their current values, keeping the layer types. subtle (default) keeps the look; balanced also turns the palette's hues a little; bold moves settings further, may change choices, and takes a new random palette. Locked layers are left alone. Variations that break a limit, are too bright or flash are skipped. Returns the seed, which reproduces it from the same project.",
                     Self.schema([
                        "strength": ["type": "string", "enum": .array(RandomStrength.allCases.map { .string($0.rawValue) })],
                        "layer": ["type": ["integer", "string"], "description": "Only this layer (index, id or name); the palette is kept"],
                        "seed": ["type": "integer", "minimum": 1, "maximum": .number(Double(UInt32.max))],
                     ])),
            ToolSpec("list_presets", "Presets: built-in designs to start a project from (create_project's preset), and the user's own project and layer presets (a layer preset adds with add_layer's preset).",
                     Self.schema([:])),
            ToolSpec("save_preset", "Save the open project, or one of its layers (not the background), as one of the user's presets, which then appears in the app's preset gallery.",
                     Self.schema([
                        "name": ["type": "string"],
                        "layer": ["type": ["integer", "string"], "description": "Save just this layer (index, id or name)"],
                        "replace": ["type": "boolean", "description": "Replace a preset of the same name (default false)"],
                     ], required: ["name"])),
            ToolSpec("render_still", "Render frames of the open project as PNG images, to see what it looks like. Phase 0 is the start of the loop and 1 the end (the same as 0). Look at a few phases to see the motion.",
                     Self.schema([
                        "phases": ["type": "array", "items": ["type": "number", "minimum": 0, "maximum": 1], "maxItems": 4,
                                   "description": "Points in the loop, from 0 to 1 (default [0])"],
                        "height": ["type": "integer", "minimum": 108, "maximum": 1080, "description": "Image height in pixels, 16:9 (default 540)"],
                     ])),
            ToolSpec("check", "Run the checks: every layer and the whole project loop with no visible join and no jump in speed at it; the setting limits; and brightness (lyrics stay readable) and flashing over the whole loop. Takes a few seconds.",
                     Self.schema([:])),
            ToolSpec("export", "Export the loop as H.264 mp4 with the export settings, then check the file (frames, timing, the join). Can take a minute for long loops at 1080p60.",
                     Self.schema([
                        "path": ["type": "string", "description": "Output .mp4. Default: beside the project, named like \"Name 1080p60 20s.mp4\""],
                        "overwrite": ["type": "boolean", "description": "Replace an existing file (default false)"],
                     ])),
            ToolSpec("import_image", "Copy an image (PNG, JPEG, HEIC, TIFF...) into the project's assets, scaled down if over 4096 pixels. Returns the file name to use as an image setting's value, as in the image layer type.",
                     Self.schema(["path": ["type": "string", "description": "Path to the image"]], required: ["path"])),
        ]
    }

    // MARK: - Calls

    public func call(_ name: String, _ arguments: [String: JSON], context: ToolContext) -> ToolResult {
        do {
            let a = Args(arguments)
            if let spec = tools.first(where: { $0.name == name }), let props = spec.inputSchema["properties"]?.object {
                let unknown = arguments.keys.filter { props[$0] == nil }.sorted()
                if !unknown.isEmpty {
                    throw ToolError("\(name) has no argument \(unknown.joined(separator: ", ")); its arguments are \(props.keys.sorted().joined(separator: ", "))")
                }
            }
            switch name {
            case "open_project": return try openProject(a)
            case "create_project": return try createProject(a)
            case "get_project": return .text(try requireSession().current().info(file: session?.fileURL).pretty())
            case "list_layer_types": return try listLayerTypes(a)
            case "add_layer": return try addLayer(a)
            case "update_layer": return try updateLayer(a)
            case "remove_layer": return try removeLayer(a)
            case "move_layer": return try moveLayer(a)
            case "set_loop": return try setLoop(a)
            case "set_export": return try setExport(a)
            case "list_palettes": return listPalettes()
            case "save_palette": return try savePalette(a)
            case "set_palette": return try setPalette(a)
            case "set_grade": return try setGrade(a)
            case "set_text_safe": return try setTextSafe(a)
            case "randomise": return try randomise(a)
            case "list_presets": return listPresets()
            case "save_preset": return try savePreset(a)
            case "render_still": return try renderStill(a)
            case "check": return try check()
            case "export": return try export(a, context: context)
            case "import_image": return try importImage(a)
            default: throw ToolError("Unknown tool \(name)")
            }
        } catch let e as ToolError {
            return .error(e.message)
        } catch {
            return .error("\(error)")
        }
    }

    func requireSession() throws -> ProjectSession {
        guard let session else {
            throw ToolError("No project is open. Use open_project with a .mbg file, or create_project to start one.")
        }
        return session
    }

    /// A path as given: `~` expanded, relative to the current folder.
    static func url(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    func open(_ url: URL) throws -> ProjectSession {
        try openFile?(url) ?? fileSession(url)
    }

    func fileSession(_ url: URL) -> FileSession {
        FileSession(url: url) { [weak self] p in
            guard let self, let r = try? self.renderer(for: url) else { return nil }
            return r.thumbnailPNG(p)
        }
    }

    // MARK: Project

    func openProject(_ a: Args) throws -> ToolResult {
        let url = Self.url(try a.required("path"))
        guard FileManager.default.fileExists(atPath: url.path) else { throw ToolError("No file at \(url.path)") }
        do { _ = try Project.load(from: url) } catch { throw ToolError("Can't read \(url.path): \(error)") }
        let s = try open(url)
        let p = try s.current()
        session = s
        return .text("Opened \(url.lastPathComponent).\n" + p.info(file: s.fileURL).pretty())
    }

    func createProject(_ a: Args) throws -> ToolResult {
        let url = Self.url(try a.required("path"))
        guard ["mbg", "json"].contains(url.pathExtension.lowercased()) else {
            throw ToolError("The path should end .mbg (a project package) or .json")
        }
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw ToolError("\(url.path) already exists; open it with open_project, or choose another name")
        }
        guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else {
            throw ToolError("The folder \(url.deletingLastPathComponent().path) doesn't exist")
        }
        let name = try a.string("name") ?? url.deletingPathExtension().lastPathComponent
        var p: Project
        var assetsFrom: URL?
        if let presetID = try a.string("preset") {
            if a["background"] != nil || a["settings"] != nil { throw ToolError("Give a preset, or a background and settings, not both") }
            let preset = try findPreset(presetID)
            guard preset.kind == .project else { throw ToolError("\(presetID) is a layer preset: add it with add_layer's preset") }
            p = preset.newProject()
            p.name = name
            assetsFrom = preset.url
        } else {
            let typeID = try a.string("background") ?? LayerType.gradient.id
            let type = try layerType(typeID)
            guard type.canBeBackground else {
                throw ToolError("\(type.id) can't be the background; backgrounds are \(LayerTypes.all.filter(\.canBeBackground).map(\.id).joined(separator: ", "))")
            }
            // A background is opaque and normal, whatever the type's defaults as an overlay.
            var bg = Layer(name: "Background", seed: UInt32.random(in: 1...UInt32.max), content: .linked(type))
            if let settings = try a.object("settings") { try apply(settings, to: &bg.content) }
            p = Project(name: name, layers: [bg], palette: userPalettes.newProjectPalette?.colors ?? Palettes.standard.colors)
        }
        let problems = Limits.problems(in: p)
        if !problems.isEmpty { throw ToolError(refusal(problems.map(\.description))) }
        if let assetsFrom {
            // A user preset's images come with it.
            let thumb = ProjectFile.isPackage(url) ? (try? renderer(for: assetsFrom))?.thumbnailPNG(p) : nil
            try ProjectFile.save(p, to: url, thumbnailPNG: thumb, assetsFrom: assetsFrom)
        } else {
            try fileSession(url).commit(p, replacing: nil, action: "Create Project")
        }
        session = try open(url)
        return .text("Created \(url.path).\n" + p.info(file: url).pretty())
    }

    func listLayerTypes(_ a: Args) throws -> ToolResult {
        var types = LayerTypes.all
        if let ids = try a.array("types") {
            types = try ids.map { j in
                guard let id = j.string else { throw ToolError("types is a list of type ids") }
                return try layerType(id)
            }
        }
        let intro = """
        Sizes are in frame heights (1 is the height of the frame) and directions in degrees (0 points right, 90 up) unless a unit says otherwise. \
        Colours are mixed in Oklab. Particle density is particles per square frame height.
        """
        return .text(intro + "\n" + JSON.array(types.map(\.info)).compact())
    }

    func importImage(_ a: Args) throws -> ToolResult {
        let s = try requireSession()
        let src = Self.url(try a.required("path"))
        guard FileManager.default.fileExists(atPath: src.path) else { throw ToolError("No file at \(src.path)") }
        let name = try s.importImage(src)
        return .text("Imported as \"\(name)\". Use it as an image setting's value, for example update_layer with settings {\"image\": \"\(name)\"} on an image layer.")
    }

    // MARK: Layers

    func addLayer(_ a: Args) throws -> ToolResult {
        var layer: Layer
        switch (try a.string("type"), try a.string("preset")) {
        case (let typeID?, nil):
            let type = try layerType(typeID)
            guard type.canBeOverlay else {
                throw ToolError("\(type.id) can only be the background; change the background's type with update_layer (layer 0, type \"\(type.id)\") instead")
            }
            layer = Layer(type, seed: UInt32.random(in: 1...UInt32.max), followingPalette: true)
        case (nil, let presetID?):
            let preset = try findPreset(presetID)
            guard let l = preset.newLayer() else { throw ToolError("\(presetID) is a project preset: start a project from it with create_project's preset") }
            layer = l
            layer.name = preset.name
            if let from = preset.url, let to = try requireSession().assetFolder, !preset.project.images.isEmpty {
                try ImageAssets.bringImages(of: preset.project, from: ImageAssets.folder(forProjectAt: from), to: to)
            }
        default:
            throw ToolError("Give a layer type, or a layer preset, but not both")
        }
        try applyFields(a, to: &layer)
        let position = try a.int("position")
        var index = 0
        return try change { p in
            if let position {
                guard (1...p.layers.count).contains(position) else {
                    throw ToolError("position must be from 1 (just above the background) to \(p.layers.count) (the top)")
                }
                p.layers.insert(layer, at: position)
                index = position
            } else {
                index = p.addLayer(layer)
            }
            return ("Added \(layer.name) as layer \(index) (id \(layer.id.uuidString)).", "Add \(layer.name)")
        }
    }

    func updateLayer(_ a: Args) throws -> ToolResult {
        try change { p in
            let i = try self.layerIndex(a["layer"], in: p)
            try self.requireUnlocked(p.layers[i], i)
            var layer = p.layers[i]
            if let t = try a.string("type") {
                let type = try self.layerType(t)
                if type.id != layer.content.type.id {
                    if i == 0 && !type.canBeBackground {
                        throw ToolError("\(type.id) can't be the background; backgrounds are \(LayerTypes.all.filter(\.canBeBackground).map(\.id).joined(separator: ", "))")
                    }
                    if i > 0 && !type.canBeOverlay {
                        throw ToolError("\(type.id) can only be the background; layers above it are \(LayerTypes.all.filter(\.canBeOverlay).map(\.id).joined(separator: ", "))")
                    }
                    if layer.name == layer.content.type.name { layer.name = type.name }
                    layer.content = layer.content.converted(to: type)
                }
            }
            try self.applyFields(a, to: &layer)
            p.layers[i] = layer
            return ("Changed layer \(i) (\(layer.name)).", "Change \(layer.name)")
        }
    }

    func removeLayer(_ a: Args) throws -> ToolResult {
        try change { p in
            let i = try self.layerIndex(a["layer"], in: p)
            guard i > 0 else { throw ToolError("The background can't be removed; change its type with update_layer instead") }
            try self.requireUnlocked(p.layers[i], i)
            let name = p.layers[i].name
            p.removeLayer(p.layers[i].id)
            return ("Removed layer \(i) (\(name)).", "Remove \(name)")
        }
    }

    func moveLayer(_ a: Args) throws -> ToolResult {
        let to = try a.requiredInt("position")
        return try change { p in
            let i = try self.layerIndex(a["layer"], in: p)
            guard i > 0 else { throw ToolError("The background stays at the bottom") }
            try self.requireUnlocked(p.layers[i], i)
            guard (1..<p.layers.count).contains(to) else {
                throw ToolError("position must be from 1 (just above the background) to \(p.layers.count - 1) (the top)")
            }
            let l = p.layers.remove(at: i)
            p.layers.insert(l, at: to)
            return ("Moved \(l.name) from \(i) to \(to).", "Move \(l.name)")
        }
    }

    // MARK: Loop and export

    func setLoop(_ a: Args) throws -> ToolResult {
        try change { p in
            if let v = try a.string("variety") {
                guard let variety = Variety(rawValue: v) else {
                    throw ToolError("variety must be one of \(Variety.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                p.loop.variety = variety
            }
            if let lock = a["locked_duration"] {
                if lock.isNull { p.loop.lockedDuration = nil }
                else if let d = lock.number { p.loop.lockedDuration = d }
                else { throw ToolError("locked_duration is a number of seconds, or null to unlock") }
            }
            if let longest = a["max_duration"] {
                if longest.isNull { p.loop.maxDuration = nil }
                else if let d = longest.number { p.loop.maxDuration = d }
                else { throw ToolError("max_duration is a number of seconds, or null for no maximum") }
            }
            if let k = try a.number("motion_intensity") { p.loop.motionIntensity = k }
            return ("Loop settings changed.", "Change Loop")
        }
    }

    func setExport(_ a: Args) throws -> ToolResult {
        try change { p in
            if let r = a["resolution"] {
                let s = (r.string ?? r.int.map(String.init) ?? "").lowercased().replacingOccurrences(of: "p", with: "")
                guard let res = ExportSettings.Resolution(rawValue: "p" + s) else {
                    throw ToolError("resolution must be one of \(ExportSettings.Resolution.allCases.map { String($0.size.height) }.joined(separator: ", "))")
                }
                p.export.resolution = res
            }
            if let f = try a.int("fps") {
                guard ExportSettings.frameRates.contains(f) else {
                    throw ToolError("fps must be one of \(ExportSettings.frameRates.map(String.init).joined(separator: ", "))")
                }
                p.export.fps = f
            }
            if let q = try a.string("quality") {
                guard let quality = ExportSettings.Quality(rawValue: q) else {
                    throw ToolError("quality must be one of \(ExportSettings.Quality.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                p.export.quality = quality
            }
            return ("Export settings changed: \(p.export.resolution.label)\(p.export.fps), \(p.export.quality.rawValue) quality.", "Change Export Settings")
        }
    }

    // MARK: Palette and grade

    func listPalettes() -> ToolResult {
        let list: [JSON] = userPalettes.all().map {
            ["id": .string($0.id), "name": .string($0.name), "group": .string($0.group),
             "colors": .array($0.colors.map { .string($0.hex) })]
        }
        return .text(JSON.object([
            "palettes": .array(list),
            "newProjectsStartWith": .string(userPalettes.newProjectPalette?.id ?? Palettes.standard.id),
            "randomSchemes": .array(Palettes.Scheme.allCases.map { .string($0.rawValue) }),
        ]).pretty())
    }

    func savePalette(_ a: Args) throws -> ToolResult {
        let name = try a.required("name")
        let colors: [RGB]
        if a["colors"] != nil {
            colors = try hexColors(a.array("colors") ?? [])
        } else {
            colors = try requireSession().current().palette
        }
        let saved: NamedPalette
        do {
            saved = try userPalettes.save(name: name, colors: colors, replace: try a.bool("replace") ?? false)
            if try a.bool("for_new_projects") == true { try userPalettes.setNewProjectPalette(saved.id) }
        } catch let e as PresetError {
            throw ToolError(e.description + (e.description.contains("already") ? "; set replace to true to replace it" : ""))
        }
        let forNew = userPalettes.newProjectPaletteID == saved.id ? " New projects start with it." : ""
        return .text("Saved the palette \"\(saved.name)\" (\(saved.colors.map(\.hex).joined(separator: ", "))). Use it with set_palette preset \"\(saved.name)\"; it's in the app's palette menu.\(forNew)")
    }

    func hexColors(_ items: [JSON]) throws -> [RGB] {
        try items.map { j in
            guard let s = j.string, let c = RGB(hex: s) else { throw ToolError("colors are hex strings such as \"#0E1A2B\"; got \(j.compact())") }
            return c
        }
    }

    func setPalette(_ a: Args) throws -> ToolResult {
        let sources = ["colors", "preset", "random", "from_image"].filter { a[$0] != nil }
        guard sources.count == 1 else { throw ToolError("Give exactly one of colors, preset, random or from_image") }
        var colors: [RGB]
        var how: String
        switch sources[0] {
        case "colors":
            colors = try hexColors(a.array("colors") ?? [])
            how = "the colours given"
        case "preset":
            let id = try a.required("preset")
            guard let p = userPalettes.find(id) else {
                throw ToolError("No palette \"\(id)\"; they are \(userPalettes.all().map(\.id).joined(separator: ", "))")
            }
            colors = p.colors
            how = p.name
        case "random":
            let r = try a.object("random") ?? [:]
            let seed = r["seed"]?.int.map { UInt32(truncatingIfNeeded: $0) } ?? UInt32.random(in: 1...UInt32.max)
            var scheme: Palettes.Scheme?
            if let s = r["scheme"] {
                guard let name = s.string, let sc = Palettes.Scheme(rawValue: name) else {
                    throw ToolError("scheme must be one of \(Palettes.Scheme.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                scheme = sc
            }
            colors = Palettes.random(seed: seed, scheme: scheme)
            how = "a random \(scheme?.rawValue ?? "") palette (seed \(seed))".replacingOccurrences(of: "  ", with: " ")
        default:
            let url = Self.url(try a.required("from_image"))
            guard FileManager.default.fileExists(atPath: url.path) else { throw ToolError("No file at \(url.path)") }
            do { colors = try Palettes.extract(from: url) } catch { throw ToolError("Can't read colours from \(url.lastPathComponent): \(error)") }
            how = "the main colours of \(url.lastPathComponent)"
        }
        return try change { p in
            p.palette = colors
            let following = p.layers.filter { l in l.content.type.params.contains { l.content.isLinked($0.id) } }.map(\.name)
            let who = following.isEmpty
                ? "No layer follows the palette yet: set a colours setting to \"palette\" to use it."
                : "Layers following it: \(following.joined(separator: ", "))."
            return ("Palette set from \(how): \(colors.map(\.hex).joined(separator: ", ")). \(who)", "Change Palette")
        }
    }

    func setGrade(_ a: Args) throws -> ToolResult {
        let keys: [(arg: String, setting: Grade.Setting)] = Grade.settings.map {
            ($0.id == "tintAmount" ? "tint_amount" : $0.id, $0)
        }
        var problems: [String] = []
        var values: [(Grade.Setting, Double)] = []
        for (arg, s) in keys {
            guard let v = try a.number(arg) else { continue }
            if s.range.contains(v) { values.append((s, v)) }
            else { problems.append("\(arg): must be from \(ParamSpec.show(s.range.lowerBound, "%g")) to \(ParamSpec.show(s.range.upperBound, "%g")); got \(ParamSpec.show(v, "%g"))") }
        }
        var tint: RGB?
        if let t = try a.string("tint") {
            if let c = RGB(hex: t) { tint = c } else { problems.append("tint: a hex colour such as \"#A3824C\"") }
        }
        var vignetteColor: VignetteColor?
        if let v = try a.string("vignette_color") {
            if v == "palette" { vignetteColor = .palette }
            else if let c = RGB(hex: v) { vignetteColor = .color(c) }
            else { problems.append("vignette_color: a hex colour such as \"#000000\", or \"palette\"") }
        }
        if !problems.isEmpty { throw ToolError("Not changed:\n- " + problems.joined(separator: "\n- ")) }
        let reset = try a.bool("reset") ?? false
        return try change { p in
            if reset { p.grade = Grade() }
            for (s, v) in values { p.grade[keyPath: s.keyPath] = v }
            if let tint { p.grade.tint = tint }
            if let vignetteColor { p.grade.vignetteColor = vignetteColor }
            return ("Grade: " + p.grade.json.compact(), "Change Grade")
        }
    }

    func setTextSafe(_ a: Args) throws -> ToolResult {
        var area: TextSafeArea?
        if let s = try a.string("area") {
            guard let v = TextSafeArea(rawValue: s) else {
                throw ToolError("area must be one of \(TextSafeArea.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            area = v
        }
        let amount = try a.number("amount")
        if let amount, !Grade.textSafeAmountRange.contains(amount) { throw ToolError("amount must be from 0 to 1; got \(amount)") }
        return try change { p in
            if let area { p.grade.textSafe = area }
            if let amount { p.grade.textSafeAmount = amount }
            let g = p.grade
            let what = g.dimsText
                ? "Text-safe dimming: \(g.textSafe.label.lowercased()), amount \(String(format: "%.2f", g.textSafeAmount))."
                : "Text-safe dimming is off."
            return (what, "Change Text-Safe Dimming")
        }
    }

    func randomise(_ a: Args) throws -> ToolResult {
        let s = try requireSession()
        let p = try s.current()
        var strength = RandomStrength.subtle
        if let st = try a.string("strength") {
            guard let v = RandomStrength(rawValue: st) else {
                throw ToolError("strength must be one of \(RandomStrength.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            strength = v
        }
        var scope = RandomScope.project
        var what = "the design"
        if a["layer"] != nil {
            let i = try layerIndex(a["layer"], in: p)
            try requireUnlocked(p.layers[i], i)
            scope = .layer(p.layers[i].id)
            what = "layer \(i) (\(p.layers[i].name))"
        } else if p.layers.allSatisfy(\.isLocked) && strength == .subtle {
            throw ToolError("Every layer is locked, so there's nothing to randomise")
        }
        let seed = try a.int("seed").map { UInt32(truncatingIfNeeded: $0) } ?? UInt32.random(in: 1...UInt32.max)
        let r = try renderer(for: s.fileURL)
        r.assetFolder = s.assetFolder
        guard let v = SafeRandomiser.variations(of: p, count: 1, strength: strength, scope: scope, seed: seed, renderer: r).first else {
            throw ToolError("No variation passed the limits from seed \(seed). Try another seed, a gentler strength, or one layer.")
        }
        // Already checked: don't render it again.
        if checksComfort, var key = try? v.project.jsonData() {
            key.append(Data((s.assetFolder?.path ?? "").utf8))
            comfortCache[key] = v.comfort
        }
        let locked = p.layers.filter(\.isLocked).map(\.name)
        return try change { project in
            guard project == p else { throw ToolError.changedMeanwhile }
            project = v.project
            var summary = "Randomised \(what) (\(strength.rawValue), seed \(v.seed))."
            if !locked.isEmpty && scope == .project { summary += " Left locked layers alone: \(locked.joined(separator: ", "))." }
            if v.project.palette != p.palette { summary += " Palette: \(v.project.palette.map(\.hex).joined(separator: ", "))." }
            return (summary + " Look at it with render_still.", "Randomise")
        }
    }

    func findPreset(_ id: String) throws -> Preset {
        if let p = Presets.find(id) ?? userPresets.find(id) { return p }
        let ids = Presets.builtIn.map(\.id) + userPresets.list().map(\.id)
        throw ToolError("No preset \"\(id)\"; they are \(ids.joined(separator: ", "))")
    }

    func listPresets() -> ToolResult {
        func entry(_ p: Preset) -> JSON {
            var o: [String: JSON] = ["id": .string(p.id), "name": .string(p.name), "kind": .string(p.kind.rawValue),
                                     "group": .string(p.group),
                                     "layers": .array(p.project.layers.map { .string($0.content.type.id) })]
            if !p.summary.isEmpty { o["summary"] = .string(p.summary) }
            if p.kind == .project { o["palette"] = .array(p.project.palette.map { .string($0.hex) }) }
            return .object(o)
        }
        return .text(JSON.object([
            "builtIn": .array(Presets.builtIn.map(entry)),
            "yours": .array(userPresets.list().map(entry)),
        ]).pretty())
    }

    func savePreset(_ a: Args) throws -> ToolResult {
        let s = try requireSession()
        let p = try s.current()
        let name = try a.required("name")
        let replace = try a.bool("replace") ?? false
        let r = try renderer(for: s.fileURL)
        r.assetFolder = s.assetFolder
        let preset: Preset
        do {
            if a["layer"] != nil {
                let i = try layerIndex(a["layer"], in: p)
                guard i > 0 else { throw ToolError("The background can't be saved as a layer preset; save the whole project instead") }
                var solo = p
                solo.layers = [Layer(name: "Background", content: LayerContent(.solid, ["colors": .colors([RGB(hex: "#0B0F17")!])])), p.layers[i]]
                preset = try userPresets.save(layer: p.layers[i], palette: p.palette, name: name, thumbnailPNG: r.thumbnailPNG(solo),
                                              images: s.assetFolder, replace: replace)
            } else {
                preset = try userPresets.save(project: p, name: name, thumbnailPNG: r.thumbnailPNG(p), images: s.assetFolder,
                                              replace: replace)
            }
        } catch let e as PresetError {
            throw ToolError(e.description + (e.description.contains("already") ? "; set replace to true to replace it" : ""))
        }
        return .text("Saved the \(preset.kind == .layer ? "layer" : "project") preset \"\(preset.name)\" (id \(preset.id)). It's in the app's preset gallery.")
    }

    // MARK: Rendering, checks and export

    func renderStill(_ a: Args) throws -> ToolResult {
        let s = try requireSession()
        let p = try s.current()
        let height = try a.int("height") ?? 540
        guard (108...1080).contains(height) else { throw ToolError("height must be from 108 to 1080") }
        var phases: [Double] = [0]
        if let list = try a.array("phases") {
            phases = try list.map { j in
                guard let d = j.number, (0...1).contains(d) else { throw ToolError("phases are numbers from 0 to 1") }
                return d
            }
            guard (1...4).contains(phases.count) else { throw ToolError("give 1 to 4 phases") }
        }
        let width = height * 16 / 9
        let r = try renderer(for: s.fileURL)
        r.assetFolder = s.assetFolder
        let plan = p.loopPlan()
        var content: [ToolResult.Content] = []
        for ph in phases {
            let px = r.renderPixels(p, phase: ph, plan: plan, width: width, height: height)
            guard let png = PNG.data(px, width: width, height: height) else { throw ToolError("Couldn't encode the image") }
            content.append(.text(String(format: "Phase %.3g (%.1fs into the %.1fs loop), %d×%d:", ph, ph * plan.duration, plan.duration, width, height)))
            content.append(.png(png))
        }
        return ToolResult(content)
    }

    func check() throws -> ToolResult {
        let s = try requireSession()
        let p = try s.current()
        let plan = p.loopPlan()
        let r = try floatRenderer()
        r.assetFolder = s.assetFolder
        var lines = [String(format: "Loop: %.2fs, %d frames at %d fps.", plan.duration, plan.timing.frameCount, plan.timing.fps)]
        var pass = true
        for (i, layer) in p.layers.enumerated() where layer.isVisible {
            var solo = p
            solo.layers = [layer]
            solo.layers[0].opacity = 1
            solo.layers[0].blendMode = .normal
            let res = LoopCheck.run(renderer: r, project: solo, plan: plan)
            pass = pass && res.passes
            lines.append("Layer \(i) (\(layer.name)): \(Self.describe(res))")
        }
        let whole = LoopCheck.run(renderer: r, project: p, plan: plan)
        pass = pass && whole.passes
        lines.append("Whole project: \(Self.describe(whole))")
        let problems = Limits.problems(in: p)
        lines.append(problems.isEmpty ? "Limits: all settings within range." : "Limits broken:\n- " + problems.map(\.description).joined(separator: "\n- "))
        let c = try comfort(p, s)
        lines.append(String(format: "Brightness: brightest moment %.3f relative luminance (limit %.2f)%@.", c.brightestMean,
                            ComfortCheck.Result.maxMeanLuminance, c.brightnessPasses ? "" : ", TOO BRIGHT"))
        lines.append(String(format: "Flashing: %.0f%% of the frame at most (limit %.0f%%)%@.", max(c.flashArea, c.redFlashArea) * 100,
                            ComfortCheck.Result.maxFlashArea * 100, c.flashPasses ? "" : ", FLASHES"))
        pass = pass && problems.isEmpty && c.passes
        lines.insert(pass ? "All checks pass." : "Some checks FAIL.", at: 0)
        lines.append("The final check is by eye in the presentation software.")
        return .text(lines.joined(separator: "\n"))
    }

    static func describe(_ r: LoopCheck.Result) -> String {
        if !r.loopPasses { return String(format: "FAILS: the end doesn't match the start (difference %.2e)", r.seamError) }
        if !r.continuityPasses { return String(format: "FAILS: the motion jumps at the join (step %.2f× the usual)", r.stepRatio) }
        return r.isStill ? "loops (still)" : String(format: "loops, smooth at the join (step %.2f× the usual)", r.stepRatio)
    }

    func export(_ a: Args, context: ToolContext) throws -> ToolResult {
        let s = try requireSession()
        let p = try s.current()
        let plan = p.loopPlan()
        let url: URL
        if let path = try a.string("path") {
            url = Self.url(path)
        } else {
            guard let file = s.fileURL else { throw ToolError("Give a path for the mp4") }
            url = file.deletingLastPathComponent().appending(path: p.export.fileName(projectName: p.name, duration: plan.duration))
        }
        guard url.pathExtension.lowercased() == "mp4" else { throw ToolError("The path should end .mp4") }
        var options = ExportOptions()
        options.overwrite = try a.bool("overwrite") ?? false
        if FileManager.default.fileExists(atPath: url.path) && !options.overwrite {
            throw ToolError("\(url.path) already exists; set overwrite to true to replace it")
        }
        let r = try renderer(for: s.fileURL)
        r.assetFolder = s.assetFolder
        let exporter = try Exporter(renderer: r)
        var lastReport = Date.distantPast
        let result: ExportResult
        do {
            result = try exporter.export(p, to: url, options: options) { f in
                if Date().timeIntervalSince(lastReport) > 1 {
                    context.progress(f, String(format: "Exporting: %.0f%%", f * 100))
                    lastReport = Date()
                }
                return !context.isCancelled()
            }
        } catch {
            throw ToolError("Export failed: \(error)")
        }
        let report = try ExportVerifier.verify(url: url, project: p, renderer: r, dither: options.dither)
        let ok = report.sizeAndTimingOK && report.joinOK
        return .text("""
        Exported \(url.path) in \(String(format: "%.1f", result.seconds))s.
        \(report.summary)
        \(ok ? "The file checks pass." : "The file checks FAIL.") Look at it in the presentation software to be sure: that's the final check.
        """)
    }

    // MARK: - Changes

    /// Makes a change to the project: checks it against the limits and the
    /// brightness and flash checks, then commits it as one step. `action`
    /// names the step for undo, in the app's style ("Add Snow").
    func change(_ body: (inout Project) throws -> (summary: String, action: String)) throws -> ToolResult {
        let s = try requireSession()
        let before = try s.current()
        var after = before
        let (summary, action) = try body(&after)
        if after == before { return .text("Nothing changed: the project already had those values.") }
        let notes = try validate(before, after, session: s)
        try s.commit(after, replacing: before, action: action)
        return .text(([summary] + notes).joined(separator: "\n"))
    }

    /// Why a change can't be made (thrown), or notes about it.
    func validate(_ before: Project, _ after: Project, session s: ProjectSession) throws -> [String] {
        var problems = Limits.newProblems(from: before, to: after).map(\.description)
        let had = Set(before.images)
        for (i, l) in after.layers.enumerated() {
            for spec in l.content.type.params where spec.kind == .image {
                guard let name = l.content.image(spec.id), !had.contains(name) else { continue }
                let exists = s.assetFolder.map { FileManager.default.fileExists(atPath: $0.appending(path: name).path) } ?? false
                if !exists {
                    problems.append("layer \(i) (\(l.name)) › \(spec.id): there's no image \"\(name)\" in the project's assets; import it with import_image first")
                }
            }
        }
        if !problems.isEmpty { throw ToolError(refusal(problems)) }

        let plan = after.loopPlan()
        var notes = [String(format: "Loop: %.1fs (%@).", plan.duration,
                            after.loop.lockedDuration == nil ? "chosen by the loop solver" : "length locked")]
        let adjusted = after.layers.filter { plan.isAdjusted($0.id) }
        if !adjusted.isEmpty {
            notes.append("Speeds changed by more than 5% to fit the loop: " + adjusted.map {
                String(format: "%@ %+.0f%%", $0.name, plan.speedChange(for: $0.id) * 100)
            }.joined(separator: ", ") + ". Locking or unlocking the length, or changing the variety, may fit them better.")
        }
        guard checksComfort else { return notes }

        let c = try comfort(after, s)
        var refused: [String] = []
        var old: ComfortCheck.Result?
        func beforeResult() throws -> ComfortCheck.Result {
            if let old { return old }
            let r = try comfort(before, s); old = r; return r
        }
        // A check that already failed only refuses the change if it makes it worse.
        if let p = c.brightnessProblem {
            let b = try beforeResult()
            if b.brightnessPasses || c.brightestMean > b.brightestMean + 0.005 { refused.append(p) }
            else { notes.append("Still too bright, as it was before this change: " + p) }
        }
        if let p = c.flashProblem {
            let b = try beforeResult()
            if b.flashArea <= ComfortCheck.Result.maxFlashArea || c.flashArea > b.flashArea + 0.005 { refused.append(p) }
            else { notes.append("Still flashing, as it was before this change: " + p) }
        }
        if let p = c.redFlashProblem {
            let b = try beforeResult()
            if b.redFlashArea <= ComfortCheck.Result.maxFlashArea || c.redFlashArea > b.redFlashArea + 0.005 { refused.append(p) }
            else { notes.append("Still flashing red, as it was before this change: " + p) }
        }
        if !refused.isEmpty { throw ToolError(refusal(refused)) }
        notes.append(String(format: "Brightest moment %.2f (limit %.2f)%@.", c.brightestMean, ComfortCheck.Result.maxMeanLuminance,
                            c.flashPasses ? "; no flashing" : ""))
        return notes
    }

    func refusal(_ problems: [String]) -> String {
        "Not changed. The change would break these limits:\n- " + problems.joined(separator: "\n- ")
    }

    /// The brightness and flash checks, remembered for projects already checked.
    func comfort(_ p: Project, _ s: ProjectSession) throws -> ComfortCheck.Result {
        var key = try p.jsonData()
        key.append(Data((s.assetFolder?.path ?? "").utf8))
        if let r = comfortCache[key] { return r }
        let r = try renderer(for: s.fileURL)
        r.assetFolder = s.assetFolder
        let result = ComfortCheck.run(renderer: r, project: p, plan: p.loopPlan())
        if comfortCache.count > 32 { comfortCache.removeAll() }
        comfortCache[key] = result
        return result
    }

    // MARK: - Helpers

    func renderer(for file: URL?) throws -> Renderer {
        if previewRenderer == nil {
            do { previewRenderer = try Renderer() } catch { throw ToolError("Can't start the renderer: \(error)") }
        }
        let r = previewRenderer!
        if let file { r.assetFolder = ImageAssets.folder(forProjectAt: file) }
        return r
    }

    /// 32-bit float rendering, which the loop checks' tolerances need.
    func floatRenderer() throws -> Renderer {
        if let r = checkRenderer { return r }
        do { checkRenderer = try Renderer(workingFormat: .rgba32Float) } catch { throw ToolError("Can't start the renderer: \(error)") }
        return checkRenderer!
    }

    func layerType(_ id: String) throws -> LayerType {
        guard let t = LayerTypes.find(id) else {
            throw ToolError("No layer type \"\(id)\"; the types are \(LayerTypes.all.map(\.id).joined(separator: ", "))")
        }
        return t
    }

    func layerIndex(_ ref: JSON?, in p: Project) throws -> Int {
        let list = p.layers.enumerated().map { "\($0.offset) \($0.element.name)" }.joined(separator: ", ")
        guard let ref else { throw ToolError("Say which layer: its index (0 is the background), id or name. Layers: \(list)") }
        if let i = ref.int ?? ref.string.flatMap({ Int($0) }) {
            guard p.layers.indices.contains(i) else { throw ToolError("There's no layer \(i). Layers: \(list)") }
            return i
        }
        if let s = ref.string {
            if let id = UUID(uuidString: s), let i = p.index(of: id) { return i }
            let named = p.layers.indices.filter { p.layers[$0].name.caseInsensitiveCompare(s) == .orderedSame }
            if named.count == 1 { return named[0] }
            if named.count > 1 { throw ToolError("Several layers are called \"\(s)\"; give its index or id. Layers: \(list)") }
        }
        throw ToolError("There's no layer \(ref.compact()). Layers: \(list)")
    }

    func requireUnlocked(_ l: Layer, _ i: Int) throws {
        if l.isLocked {
            throw ToolError("Layer \(i) (\(l.name)) is locked, so it can't be changed. Ask the user to unlock it in the app if they want it changed.")
        }
    }

    /// Name, opacity, blend mode, seed, visibility and settings from the arguments.
    func applyFields(_ a: Args, to layer: inout Layer) throws {
        var problems: [String] = []
        if let n = try a.string("name") {
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { problems.append("name: can't be empty") } else { layer.name = t }
        }
        if let o = try a.number("opacity") {
            if (0...1).contains(o) { layer.opacity = o } else { problems.append("opacity: must be from 0 to 1; got \(o)") }
        }
        if let b = try a.string("blend_mode") {
            if let m = BlendMode(rawValue: b) { layer.blendMode = m }
            else { problems.append("blend_mode: must be one of \(BlendMode.allCases.map(\.rawValue).joined(separator: ", ")); got \"\(b)\"") }
        }
        if let seed = a["seed"] {
            if let v = seed.int, v >= 0, v <= Int(UInt32.max) { layer.seed = UInt32(v) }
            else { problems.append("seed: must be a whole number from 0 to \(UInt32.max)") }
        }
        if let v = try a.bool("visible") { layer.isVisible = v }
        if let settings = try a.object("settings") {
            do { try apply(settings, to: &layer.content) } catch let e as ToolError { problems.append(e.message) }
        }
        if !problems.isEmpty { throw ToolError("Not changed:\n- " + problems.joined(separator: "\n- ")) }
    }

    /// Setting values, each checked against its declaration.
    func apply(_ settings: [String: JSON], to content: inout LayerContent) throws {
        var problems: [String] = []
        for (id, v) in settings.sorted(by: { $0.key < $1.key }) {
            guard let spec = content.type.param(id) else {
                problems.append("settings.\(id): isn't a setting of \(content.type.id); its settings are \(content.type.params.map(\.id).joined(separator: ", "))")
                continue
            }
            do { content[id] = try spec.value(from: v) }
            catch let e as ToolError { problems.append("settings.\(id): \(e.message)") }
        }
        if !problems.isEmpty { throw ToolError(problems.joined(separator: "\n- ")) }
    }
}

/// Tool arguments, with errors that say what was expected.
struct Args {
    let values: [String: JSON]
    init(_ values: [String: JSON]) { self.values = values }

    subscript(_ key: String) -> JSON? {
        guard let v = values[key], !v.isNull || ["locked_duration", "max_duration"].contains(key) else { return nil }
        return v
    }

    func string(_ key: String) throws -> String? {
        guard let v = self[key] else { return nil }
        guard let s = v.string else { throw ToolError("\(key) must be a string") }
        return s
    }

    func required(_ key: String) throws -> String {
        guard let s = try string(key), !s.isEmpty else { throw ToolError("\(key) is needed") }
        return s
    }

    func number(_ key: String) throws -> Double? {
        guard let v = self[key] else { return nil }
        guard let d = v.number, d.isFinite else { throw ToolError("\(key) must be a number") }
        return d
    }

    func int(_ key: String) throws -> Int? {
        guard let v = self[key] else { return nil }
        guard let i = v.int else { throw ToolError("\(key) must be a whole number") }
        return i
    }

    func requiredInt(_ key: String) throws -> Int {
        guard let i = try int(key) else { throw ToolError("\(key) is needed") }
        return i
    }

    func bool(_ key: String) throws -> Bool? {
        guard let v = self[key] else { return nil }
        guard let b = v.bool else { throw ToolError("\(key) must be true or false") }
        return b
    }

    func array(_ key: String) throws -> [JSON]? {
        guard let v = self[key] else { return nil }
        guard let a = v.array else { throw ToolError("\(key) must be a list") }
        return a
    }

    func object(_ key: String) throws -> [String: JSON]? {
        guard let v = self[key] else { return nil }
        guard let o = v.object else { throw ToolError("\(key) must be an object") }
        return o
    }
}
