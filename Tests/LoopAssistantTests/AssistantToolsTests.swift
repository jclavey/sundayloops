import Foundation
import ImageIO
import Testing
@testable import LoopAssistant
import LoopCore
import LoopRender

// The AI assistant's tools on project files, and the MCP protocol around them.

/// A temporary folder, removed when the test ends.
final class TempDir {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appending(path: "sl-assistant-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appending(path: name) }
}

/// Tools working on a new project with a dark gradient background.
func makeTools(_ dir: TempDir, comfort: Bool = false, background: String = "gradient") throws -> AssistantTools {
    let t = AssistantTools()
    t.checksComfort = comfort
    // Not the user's own palettes: a choice for new projects there would change these projects.
    t.userPalettes = UserPalettes(folder: dir.file("Palettes"))
    let r = t.call("create_project", ["path": .string(dir.file("Test.sundayloop").path), "background": .string(background)], context: ToolContext())
    #expect(!r.isError, "\(r.text)")
    return t
}

extension AssistantTools {
    func call(_ name: String, _ args: [String: JSON] = [:]) -> ToolResult {
        call(name, args, context: ToolContext())
    }

    func project() throws -> Project { try #require(session).current() }
}

@Suite(.serialized) struct AssistantToolsTests {
    // MARK: Protocol

    @Test func initializeNegotiatesTheProtocolVersion() throws {
        func initialize(_ v: String) throws -> JSON {
            let server = MCPServer(provider: AssistantTools(), name: "sundayloops", version: "1", send: { _ in })
            return try #require(server.reply(["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                              "params": ["protocolVersion": .string(v), "capabilities": [:]]]))
        }
        let known = try initialize("2025-06-18")
        #expect(known["result"]?["protocolVersion"] == "2025-06-18")
        #expect(known["result"]?["capabilities"]?["tools"] != nil)
        #expect(known["result"]?["serverInfo"]?["name"] == "sundayloops")
        #expect(try initialize("1999-01-01")["result"]?["protocolVersion"] == .string(MCPServer.protocolVersions[0]))
    }

    @Test func linesInGetRepliesOut() throws {
        let out = Lines()
        let server = MCPServer(provider: AssistantTools(), name: "s", version: "1", send: out.append)
        server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(out.all.isEmpty, "notifications get no reply")
        server.handle(#"{"jsonrpc":"2.0","id":"a","method":"ping"}"#)
        server.handle(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        server.handle(#"{"jsonrpc":"2.0","id":3,"method":"no/such"}"#)
        server.handle("not json")
        server.handle(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_project"}}"#)
        let replies = try out.all.map { try JSON.parse($0) }
        #expect(out.all.allSatisfy { !$0.contains("\n") }, "one message per line")
        #expect(replies.count == 5)
        #expect(replies[0]["id"] == "a" && replies[0]["result"] == [:])
        let names = replies[1]["result"]?["tools"]?.array?.compactMap { $0["name"]?.string } ?? []
        #expect(Set(names).isSuperset(of: ["get_project", "list_layer_types", "add_layer", "update_layer", "remove_layer",
                                           "move_layer", "set_loop", "render_still", "check", "export"]))
        for tool in replies[1]["result"]?["tools"]?.array ?? [] {
            #expect(tool["inputSchema"]?["type"] == "object", "\(tool)")
            #expect((tool["description"]?.string?.count ?? 0) > 20)
        }
        #expect(replies[2]["error"]?["code"] == -32601)
        #expect(replies[3]["error"]?["code"] == -32700)
        // A tool that can't run is an error result the assistant reads, not a protocol error.
        #expect(replies[4]["result"]?["isError"] == true)
        #expect(replies[4]["result"]?["content"]?.array?.first?["text"]?.string?.contains("open_project") == true)
    }

    @Test func aCancelledRequestGetsNoReply() {
        let out = Lines()
        let server = MCPServer(provider: AssistantTools(), name: "s", version: "1", send: out.append)
        #expect(server.noteCancellation(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#))
        #expect(!server.noteCancellation(#"{"jsonrpc":"2.0","id":8,"method":"ping"}"#))
        server.handle(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"get_project"}}"#)
        #expect(out.all.isEmpty)
    }

    // MARK: Layers

    @Test func layersAreAddedChangedMovedAndRemovedInTheFile() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let url = dir.file("Test.sundayloop")
        #expect(ProjectFile.thumbnail(forProjectAt: url) != nil)

        var r = t.call("add_layer", ["type": "snow", "settings": ["density": 60, "colors": ["#FFFFFF"]], "opacity": 0.7, "blend_mode": "screen"])
        #expect(!r.isError, "\(r.text)")
        r = t.call("add_layer", ["type": "embers", "name": "Sparks", "seed": 42])
        #expect(!r.isError, "\(r.text)")
        var p = try Project.load(from: url)
        #expect(p.layers.map(\.content.type.id) == ["gradient", "snow", "embers"])
        #expect(p.layers[1].content.number("density") == 60)
        #expect(p.layers[1].content.colors("colors") == [RGB(1, 1, 1)])
        #expect(p.layers[1].opacity == 0.7 && p.layers[1].blendMode == .screen)
        #expect(p.layers[2].name == "Sparks" && p.layers[2].seed == 42)

        r = t.call("update_layer", ["layer": "Sparks", "settings": ["density": 30], "visible": false])
        #expect(!r.isError, "\(r.text)")
        r = t.call("move_layer", ["layer": .string(p.layers[2].id.uuidString), "position": 1])
        #expect(!r.isError, "\(r.text)")
        p = try Project.load(from: url)
        #expect(p.layers.map(\.name) == ["Background", "Sparks", "Snow"])
        #expect(p.layers[1].content.number("density") == 30 && !p.layers[1].isVisible)

        r = t.call("update_layer", ["layer": 0, "type": "mesh"])
        #expect(!r.isError, "\(r.text)")
        r = t.call("remove_layer", ["layer": 2])
        #expect(!r.isError, "\(r.text)")
        p = try Project.load(from: url)
        #expect(p.layers.map(\.content.type.id) == ["mesh", "embers"])

        #expect(t.call("add_layer", ["type": "snow", "position": 1]).isError == false)
        #expect(try Project.load(from: url).layers[1].content.type.id == "snow")
    }

    @Test func valuesOutsideTheLimitsAreRefusedWithTheReason() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let before = try t.project()
        let cases: [(String, [String: JSON], String)] = [
            ("add_layer", ["type": "snow", "settings": ["speed": 2]], "0.02 to 0.50"),
            ("add_layer", ["type": "snow", "settings": ["colors": []]], "1 to 4"),
            ("add_layer", ["type": "snow", "settings": ["colors": ["white"]]], "hex"),
            ("add_layer", ["type": "snow", "settings": ["sparkle": 1]], "density"), // lists the settings
            ("add_layer", ["type": "snow", "opacity": 1.5], "opacity"),
            ("add_layer", ["type": "snow", "blend_mode": "overlay"], "screen"),
            ("add_layer", ["type": "gradient"], "only be the background"),
            ("add_layer", ["type": "glitter"], "snow"), // lists the types
            ("add_layer", ["type": "snow", "colour": "#FFFFFF"], "no argument colour"),
            ("update_layer", ["layer": 0, "settings": ["kind": "conic"]], "\"radial\""),
            ("update_layer", ["layer": 0, "type": "snow"], "can't be the background"),
            ("update_layer", ["layer": 5], "no layer 5"),
            ("remove_layer", ["layer": 0], "background"),
            ("set_loop", ["locked_duration": 90], "1 to 60"),
            ("set_loop", ["max_duration": 0.5], "1 to 60"),
            ("set_loop", ["motion_intensity": 3], "0 to 2"),
            ("set_loop", ["max_duration": "short"], "max_duration is a number"),
            ("set_export", ["fps": 29], "24, 25, 30, 50, 60"),
        ]
        for (tool, args, expected) in cases {
            let r = t.call(tool, args)
            #expect(r.isError, "\(tool) \(args)")
            #expect(r.text.contains(expected), "\(tool) \(args): \(r.text)")
        }
        #expect(try t.project() == before, "nothing was written")
    }

    @Test func speedsTheLoopSolverWouldPushPastTheirLimitAreRefused() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow", "settings": ["speed": 0.5]]).isError)
        // A 1s loop needs at least a whole frame height of fall per second.
        let r = t.call("set_loop", ["locked_duration": 1])
        #expect(r.isError)
        #expect(r.text.contains("fastest allowed"), "\(r.text)")
        #expect(try t.project().loop.lockedDuration == nil)
        #expect(!t.call("set_loop", ["locked_duration": 12]).isError)
        #expect(!t.call("set_loop", ["locked_duration": .null]).isError)
        #expect(try t.project().loop.lockedDuration == nil)
    }

    @Test func maximumLengthAndMotionIntensity() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "dust"]).isError)
        let r = t.call("set_loop", ["max_duration": 12, "motion_intensity": 0.5])
        #expect(!r.isError, "\(r.text)")
        var p = try t.project()
        #expect(p.loop.maxDuration == 12 && p.loop.motionIntensity == 0.5)
        #expect(p.loopPlan().duration <= 12)
        let got = t.call("get_project", [:]).text
        #expect(got.contains("at most 12s") && got.contains("motionIntensity"), "\(got)")
        #expect(!t.call("set_loop", ["max_duration": .null]).isError)
        p = try t.project()
        #expect(p.loop.maxDuration == nil && p.loop.motionIntensity == 0.5)
    }

    @Test func largeSpeedChangesFromTheLoopAreWarnedAbout() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        // One cycle every 50s: a 20s loop can only fit one cycle, 2.5 times as fast.
        var r = t.call("add_layer", ["type": "picture", "settings": ["movement": "pulse", "speed": 1.2]])
        #expect(!r.isError, "\(r.text)")
        r = t.call("set_loop", ["max_duration": 20])
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("WARNING") && r.text.contains("2.5× as fast") && r.text.contains("+150%"), "\(r.text)")
        // A small change is only noted.
        r = t.call("update_layer", ["layer": 1, "settings": ["speed": 2.85]])
        #expect(!r.isError && !r.text.contains("WARNING"), "\(r.text)")
    }

    @Test func lockedLayersAreLeftAlone() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow"]).isError)
        #expect(!t.call("add_layer", ["type": "dust"]).isError)
        var p = try t.project()
        p.layers[1].isLocked = true
        try t.session!.commit(p, replacing: nil, action: "lock")
        for (tool, args) in [("update_layer", ["layer": 1, "opacity": 0.2]), ("remove_layer", ["layer": 1]),
                             ("move_layer", ["layer": 1, "position": 2])] as [(String, [String: JSON])] {
            let r = t.call(tool, args)
            #expect(r.isError && r.text.contains("locked"), "\(tool): \(r.text)")
        }
        #expect(try t.project() == p)
        // Other layers can still change, and move past it.
        #expect(!t.call("move_layer", ["layer": 2, "position": 1]).isError)
        #expect(try t.project().layers.map(\.content.type.id) == ["gradient", "dust", "snow"])
    }

    // MARK: Brightness and flashing

    @Test func tooBrightIsRefusedButAnAlreadyBrightProjectCanStillChange() throws {
        let dir = TempDir()
        let t = try makeTools(dir, comfort: true, background: "solid")
        // A background is opaque and normal, not the type's overlay defaults (soft light, half opacity).
        #expect(try t.project().layers[0].opacity == 1 && t.project().layers[0].blendMode == .normal)
        let r = t.call("update_layer", ["layer": 0, "settings": ["colors": ["#F0F0F0"]]])
        #expect(r.isError)
        #expect(r.text.contains("too bright"), "\(r.text)")
        #expect(try t.project().layers[0].content.isLinked("colors"), "still following the palette")

        // The user made it bright themselves: other changes are allowed, but not brighter ones.
        var p = try t.project()
        p.layers[0].content.set("colors", [RGB(hex: "#C0C0C0")!])
        try t.session!.commit(p, replacing: nil, action: "user")
        let ok = t.call("add_layer", ["type": "dust", "opacity": 0.3])
        #expect(!ok.isError, "\(ok.text)")
        #expect(ok.text.contains("as it was before"), "\(ok.text)")
        #expect(t.call("update_layer", ["layer": 0, "settings": ["colors": ["#FFFFFF"]]]).isError)
    }

    // MARK: Images

    @Test func imagesMustBeImportedFirst() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        var r = t.call("update_layer", ["layer": 0, "type": "image", "settings": ["image": "church.png"]])
        #expect(r.isError && r.text.contains("import_image"), "\(r.text)")

        let px = [SIMD4<Float>](repeating: SIMD4(0.1, 0.15, 0.2, 1), count: 64 * 36)
        try #require(PNG.data(px, width: 64, height: 36)).write(to: dir.file("church.png"))
        r = t.call("import_image", ["path": .string(dir.file("church.png").path)])
        #expect(!r.isError, "\(r.text)")
        let name = try #require(r.text.split(separator: "\"").dropFirst().first.map(String.init))
        r = t.call("update_layer", ["layer": 0, "type": "image", "settings": ["image": .string(name)]])
        #expect(!r.isError, "\(r.text)")
        #expect(try t.project().images == [name])
        #expect(try archived(dir.file("Test.sundayloop")).contains("assets/\(name)"))
    }

    // MARK: Copies

    @Test func saveAsCopiesTheProjectWithTheImagesItUses() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let px = [SIMD4<Float>](repeating: SIMD4(0.1, 0.15, 0.2, 1), count: 64 * 36)
        for n in ["used", "unused"] { try #require(PNG.data(px, width: 64, height: 36)).write(to: dir.file("\(n).png")) }
        func importImage(_ n: String) throws -> String {
            let r = t.call("import_image", ["path": .string(dir.file("\(n).png").path)])
            return try #require(r.text.split(separator: "\"").dropFirst().first.map(String.init))
        }
        let used = try importImage("used")
        _ = try importImage("unused")
        #expect(!t.call("update_layer", ["layer": 0, "type": "image", "settings": ["image": .string(used)]]).isError)
        let original = try t.project()

        var r = t.call("save_as", ["path": .string(dir.file("Copy.sundayloop").path)])
        #expect(!r.isError, "\(r.text)")
        #expect(t.session?.fileURL?.path == dir.file("Copy.sundayloop").path)
        var copy = try t.project()
        #expect(copy.name == "Copy")
        copy.name = original.name
        #expect(copy == original)
        let entries = try archived(dir.file("Copy.sundayloop"))
        #expect(entries.filter { $0.hasPrefix("assets/") } == ["assets/\(used)"], "only the images it uses")
        #expect(entries.contains("thumbnail.png"))

        // Changes go to the copy; the original is as it was.
        #expect(!t.call("add_layer", ["type": "snow"]).isError)
        #expect(try Project.load(from: dir.file("Test.sundayloop")) == original)
        #expect(try Project.load(from: dir.file("Copy.sundayloop")).layers.count == 2)

        r = t.call("save_as", ["path": .string(dir.file("Test.sundayloop").path)])
        #expect(r.isError && r.text.contains("already exists"), "\(r.text)")
        r = t.call("save_as", ["path": .string(dir.file("Variant.json").path), "name": "Variant B", "open": false])
        #expect(!r.isError, "\(r.text)")
        #expect(t.session?.fileURL?.path == dir.file("Copy.sundayloop").path, "still on the copy")
        #expect(try Project.load(from: dir.file("Variant.json")).name == "Variant B")
        #expect(FileManager.default.fileExists(atPath: dir.file("assets/\(used)").path), "a bare JSON file's images go beside it")
    }

    // MARK: Lyrics and motion

    /// Mean brightness of rows from `top` to `bottom` (fractions of the height) of a PNG.
    func rowBrightness(_ png: Data, _ top: Double, _ bottom: Double) throws -> Double {
        let src = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let ctx = try #require(CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let data = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        var s = 0.0, n = 0
        for y in Int(top * Double(img.height))..<Int(bottom * Double(img.height)) {
            for x in 0..<img.width { s += Double(data[(y * img.width + x) * 4]); n += 1 }
        }
        return s / Double(n) / 255
    }

    @Test func stillsCanShowSampleLyrics() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let plain = t.call("render_still", ["height": 180])
        let lyrics = t.call("render_still", ["height": 180, "lyrics": true])
        #expect(!lyrics.isError, "\(lyrics.text)")
        #expect(lyrics.text.contains("Sample lyrics (never exported)") && lyrics.text.contains("in the middle"), "\(lyrics.text)")
        let a = try #require(plain.images.first), b = try #require(lyrics.images.first)
        #expect(try rowBrightness(b, 0.42, 0.58) > rowBrightness(a, 0.42, 0.58) + 0.03, "white text in the middle")
        #expect(abs(try rowBrightness(b, 0.0, 0.3) - rowBrightness(a, 0.0, 0.3)) < 0.002, "nothing at the top")

        // The text-safe area places them; an area given wins.
        #expect(!t.call("set_text_safe", ["area": "lowerThird"]).isError)
        let low = t.call("render_still", ["height": 180, "lyrics": ["font": "Helvetica Neue", "size": 80, "text": "One line"]])
        #expect(!low.isError, "\(low.text)")
        #expect(low.text.contains("Helvetica Neue") && low.text.contains("lower third") && low.text.contains("80 pt"), "\(low.text)")
        let c = try #require(low.images.first)
        let dimmed = try #require(t.call("render_still", ["height": 180]).images.first)
        var bands: [Double] = []
        for k in 0..<10 { bands.append(try rowBrightness(c, Double(k) / 10, Double(k + 1) / 10) - rowBrightness(dimmed, Double(k) / 10, Double(k + 1) / 10)) }
        #expect(bands[7] + bands[8] > 0.03, "text in the lower third: \(bands)")
        #expect(abs(try rowBrightness(c, 0.42, 0.58) - rowBrightness(dimmed, 0.42, 0.58)) < 0.002, "none in the middle")
        let centre = t.call("render_still", ["height": 180, "lyrics": ["area": "centre"]])
        #expect(centre.text.contains("no text-safe dimming there"), "\(centre.text)")

        var r = t.call("render_still", ["lyrics": ["font": "Helvetica Nouveau"]])
        #expect(r.isError && r.text.contains("No installed font") && r.text.contains("Helvetica"), "\(r.text)")
        r = t.call("render_still", ["lyrics": ["size": 10]])
        #expect(r.isError && r.text.contains("20 to 160"), "\(r.text)")
        r = t.call("render_still", ["lyrics": ["colour": "red"]])
        #expect(r.isError && r.text.contains("colour"), "\(r.text)")
        r = t.call("render_still", ["lyrics": "yes"])
        #expect(r.isError, "\(r.text)")
    }

    @Test func showMotionGivesAFilmstripAndMeasuredSpeeds() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow", "settings": ["sway": 0]]).isError)
        var r = t.call("show_motion", ["frames": 6, "height": 90])
        #expect(!r.isError, "\(r.text)")
        #expect(r.images.count == 1)
        let src = try #require(CGImageSourceCreateWithData(r.images[0] as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(img.width == 4 * 160 + 3 * 2 && img.height == 2 * 90 + 2, "6 frames, 4 across")
        #expect(r.text.contains("Filmstrip of the whole project: 6 frames"), "\(r.text)")
        #expect(r.text.contains("Layer 1 (Snow, snow): moves down"), "\(r.text)")
        #expect(r.text.contains("Whole project:") && r.text.contains("frame heights per second"), "\(r.text)")

        r = t.call("show_motion", ["layer": "Snow", "interval": 0.5])
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("Filmstrip of layer 1 (Snow) on its own: 8 frames 0.50s apart (30 frames at 60 fps)"), "\(r.text)")
        #expect(t.call("show_motion", ["frames": 3]).isError)
        #expect(t.call("show_motion", ["layer": 5]).isError)
    }

    @Test func exportCanMakeAPreviewToWatch() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("set_loop", ["locked_duration": 2]).isError)
        let before = try t.project()
        let r = t.call("export", ["preview": true])
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("Test preview 2s.mp4") && r.text.contains("960×540"), "\(r.text)")
        #expect(FileManager.default.fileExists(atPath: dir.file("Test preview 2s.mp4").path))
        #expect(try t.project() == before, "the project's export settings are kept")
    }

    // MARK: Reading, rendering and checks

    @Test func layerTypesComeFromTheirDeclarations() throws {
        let t = AssistantTools()
        let r = t.call("list_layer_types")
        #expect(!r.isError)
        let json = try JSON.parse(String(r.text.drop { $0 != "[" }))
        let types = try #require(json.array)
        #expect(types.compactMap { $0["id"]?.string } == LayerTypes.all.map(\.id))
        for (info, type) in zip(types, LayerTypes.all) {
            #expect(info["settings"]?.array?.compactMap { $0["id"]?.string } == type.params.map(\.id))
            #expect(info["summary"]?.string?.isEmpty == false, "\(type.id) has a summary")
            #expect(info["category"]?.string == type.category.title)
        }
        let snow = try JSON.parse(String(t.call("list_layer_types", ["types": ["snow"]]).text.drop { $0 != "[" }))
        let speed = snow.array?.first?["settings"]?.array?.first { $0["id"] == "speed" }
        #expect(speed?["min"] == 0.02 && speed?["max"] == 0.5)
    }

    @Test func getProjectShowsLayersAndThePlan() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow", "settings": ["speed": 0.1]]).isError)
        let info = try JSON.parse(t.call("get_project").text)
        #expect(info["layers"]?.array?.count == 2)
        #expect(info["layers"]?.array?[1]["settings"]?["speed"] == 0.1)
        #expect(info["layers"]?.array?[1]["loop"]?.string?.contains("2 cycles") == true)
        #expect(info["loop"]?["duration"] == 20)
        #expect(info["file"]?.string == dir.file("Test.sundayloop").path)
    }

    @Test func stillsAreReturnedAsImages() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let r = t.call("render_still", ["phases": [0, 0.5], "height": 180])
        #expect(!r.isError, "\(r.text)")
        #expect(r.images.count == 2)
        for png in r.images {
            let src = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
            #expect(img.width == 320 && img.height == 180)
        }
        #expect(t.call("render_still", ["phases": [1.5]]).isError)
    }

    @Test func checkRunsLoopLimitAndComfortChecks() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow"]).isError)
        #expect(!t.call("set_export", ["fps": 30]).isError)
        let r = t.call("check")
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.hasPrefix("All checks pass."), "\(r.text)")
        #expect(r.text.contains("Layer 1 (Snow): loops"), "\(r.text)")
        #expect(r.text.contains("Brightness:") && r.text.contains("Flashing:"))
    }

    @Test func exportWritesAndChecksTheFile() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "dust"]).isError)
        #expect(!t.call("set_export", ["resolution": "540", "fps": 24]).isError)
        #expect(!t.call("set_loop", ["locked_duration": 2]).isError)
        let progress = Lines()
        let r = t.call("export", [:], context: ToolContext(progress: { f, _ in progress.append("\(f)") }))
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("The file checks pass."), "\(r.text)")
        #expect(FileManager.default.fileExists(atPath: dir.file("Test 540p24 2s.mp4").path))
        let again = t.call("export")
        #expect(again.isError && again.text.contains("overwrite"))
    }
}

/// Collects sent lines, from any thread.
final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    var all: [String] { lock.withLock { lines } }
    func append(_ s: String) { lock.withLock { lines.append(s) } }
}

@Suite(.serialized) struct PaletteToolTests {
    @Test func setPaletteRecoloursLayersThatFollowIt() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("add_layer", ["type": "snow"]).isError)
        #expect(!t.call("add_layer", ["type": "dust", "settings": ["colors": ["#FFFFFF"]]]).isError)
        var r = t.call("set_palette", ["preset": "advent"])
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("Background, Snow"), "lists who follows it: \(r.text)")
        var p = try t.project()
        #expect(p.palette == Palettes.find("advent")!.colors)
        #expect(p.layers[1].content.isLinked("colors") && !p.layers[2].content.isLinked("colors"))

        r = t.call("set_palette", ["random": ["seed": 7, "scheme": "triadic"]])
        #expect(!r.isError, "\(r.text)")
        #expect(try t.project().palette.map(\.hex) == Palettes.random(seed: 7, scheme: .triadic).map(\.hex))
        #expect(!t.call("set_palette", ["colors": ["#000000", "#111111", "#222222"]]).isError)

        for (args, expected) in [(["colors": ["#000000"]], "3 to 5"), (["preset": "neon"], "advent"),
                                 (["preset": "advent", "colors": ["#000000"]], "exactly one"), ([:], "exactly one"),
                                 (["random": ["scheme": "clashing"]], "triadic")] as [([String: JSON], String)] {
            let bad = t.call("set_palette", args)
            #expect(bad.isError && bad.text.contains(expected), "\(args): \(bad.text)")
        }

        // A layer can go back to following it.
        #expect(!t.call("update_layer", ["layer": 2, "settings": ["colors": "palette"]]).isError)
        p = try t.project()
        #expect(p.layers[2].content.isLinked("colors"))
        let info = try JSON.parse(t.call("get_project").text)
        #expect(info["palette"]?.array?.count == 3)
        #expect(info["layers"]?.array?[2]["settings"]?["colors"] == "palette")
        #expect(info["layers"]?.array?[2]["coloursFromPalette"]?["colors"] != nil)
    }

    @Test func setGradeChecksRangesAndBrightness() throws {
        let dir = TempDir()
        let t = try makeTools(dir, comfort: true)
        var r = t.call("set_grade", ["vignette": 0.5, "tint": "#3374B0", "tint_amount": 0.2])
        #expect(!r.isError, "\(r.text)")
        var g = try t.project().grade
        #expect(g.vignette == 0.5 && g.tintAmount == 0.2 && g.tint == RGB(hex: "#3374B0")!)
        r = t.call("set_grade", ["contrast": 2, "tint": "blue"])
        #expect(r.isError && r.text.contains("-0.5 to 0.5") && r.text.contains("tint"), "\(r.text)")
        // A grade bright enough to wash out lyrics is refused.
        #expect(!t.call("set_palette", ["colors": ["#707070", "#909090", "#B0B0B0"]]).isError)
        r = t.call("set_grade", ["reset": true, "brightness": 1])
        #expect(r.isError && r.text.contains("too bright"), "\(r.text)")
        r = t.call("set_grade", ["reset": true])
        #expect(!r.isError)
        g = try t.project().grade
        #expect(g.isNeutral)
        #expect(t.call("list_palettes").text.contains("Pentecost"))
    }
}

@Suite(.serialized) struct PresetAndRandomiseToolTests {
    func tools(_ dir: TempDir) -> AssistantTools {
        let t = AssistantTools()
        t.checksComfort = false
        t.userPresets = UserPresets(folder: dir.file("Presets"))
        t.userPalettes = UserPalettes(folder: dir.file("Palettes"))
        return t
    }

    @Test func savedPalettesAndNewProjects() throws {
        let dir = TempDir()
        let t = tools(dir)
        let brand = ["#140A1E", "#3A1E4A", "#B8862E", "#F4E6C8"]
        var r = t.call("save_palette", ["name": "CCD Christmas 2026", "colors": .array(brand.map { .string($0) }), "for_new_projects": true])
        #expect(!r.isError, "\(r.text)")
        // Listed, and chosen for new projects.
        let list = try JSON.parse(t.call("list_palettes").text)
        let mine = list["palettes"]?.array?.first { $0["name"]?.string == "CCD Christmas 2026" }
        #expect(mine?["group"]?.string == "Yours" && mine?["colors"]?.array?.count == 4)
        #expect(list["newProjectsStartWith"]?.string == "user/CCD Christmas 2026")
        // A new project without a preset starts with it.
        r = t.call("create_project", ["path": .string(dir.file("New.sundayloop").path)])
        #expect(!r.isError, "\(r.text)")
        #expect(try t.session!.current().palette.map(\.hex) == brand)
        // set_palette by name, case ignored; a built-in by name too.
        #expect(!t.call("set_palette", ["preset": "Advent"]).isError)
        #expect(try t.session!.current().palette == Palettes.find("advent")!.colors)
        #expect(!t.call("set_palette", ["preset": "ccd christmas 2026"]).isError)
        #expect(try t.session!.current().palette.map(\.hex) == brand)
        // The open project's palette by default; names are refused twice, and built-in names always.
        #expect(!t.call("save_palette", ["name": "Copy"]).isError)
        #expect(t.call("save_palette", ["name": "Copy"]).text.contains("replace"))
        #expect(!t.call("save_palette", ["name": "Copy", "replace": true]).isError)
        #expect(t.call("save_palette", ["name": "advent"]).isError)
        #expect(t.call("save_palette", ["name": "Two", "colors": ["#000000", "#FFFFFF"]]).isError)
        #expect(t.call("set_palette", ["preset": "Nope"]).text.contains("user/Copy"))
    }

    @Test func vignetteColour() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        #expect(!t.call("set_grade", ["vignette": 0.6, "vignette_color": "#1A0A2E"]).isError)
        #expect(try t.session!.current().grade.vignetteColor == .color(RGB(hex: "#1A0A2E")!))
        #expect(t.call("get_project").text.contains("#1A0A2E"))
        #expect(!t.call("set_grade", ["vignette_color": "palette"]).isError)
        #expect(try t.session!.current().grade.vignetteColor == .palette)
        let bad = t.call("set_grade", ["vignette_color": "purple"])
        #expect(bad.isError && bad.text.contains("vignette_color"))
        #expect(!t.call("set_grade", ["reset": true]).isError)
        #expect(try t.session!.current().grade.vignetteColor == .black)
    }

    @Test func createFromAPresetAndSaveYourOwn() throws {
        let dir = TempDir()
        let t = tools(dir)
        let list = try JSON.parse(t.call("list_presets").text)
        #expect(list["builtIn"]?.array?.count == Presets.builtIn.count)
        #expect(list["yours"]?.array?.isEmpty == true)

        var r = t.call("create_project", ["path": .string(dir.file("A.sundayloop").path), "preset": "golden-bokeh"])
        #expect(!r.isError, "\(r.text)")
        var p = try t.project()
        #expect(p.name == "A")
        #expect(p.layers.map(\.content.type.id) == ["gradient", "bokeh", "dust"])
        #expect(p.palette == Palettes.find("midnight-gold")!.colors)

        r = t.call("create_project", ["path": .string(dir.file("B.sundayloop").path), "preset": "neon", ])
        #expect(r.isError && r.text.contains("golden-bokeh"), "\(r.text)")
        r = t.call("create_project", ["path": .string(dir.file("B.sundayloop").path), "preset": "golden-bokeh", "background": "mesh"])
        #expect(r.isError && r.text.contains("not both"))

        // Save the bokeh as a layer preset and the project as a project preset.
        #expect(!t.call("save_preset", ["name": "Soft lights", "layer": "Bokeh"]).isError)
        #expect(t.call("save_preset", ["name": "Soft lights", "layer": "Bokeh"]).text.contains("replace"))
        #expect(t.call("save_preset", ["name": "x", "layer": 0]).isError)
        #expect(!t.call("save_preset", ["name": "My bokeh"]).isError)
        let yours = try JSON.parse(t.call("list_presets").text)["yours"]?.array ?? []
        #expect(yours.compactMap { $0["id"]?.string } == ["user/project/My bokeh", "user/layer/Soft lights"])

        // Use them.
        r = t.call("create_project", ["path": .string(dir.file("C.sundayloop").path), "preset": "user/project/My bokeh"])
        #expect(!r.isError, "\(r.text)")
        #expect(try t.project().layers.map(\.content) == p.layers.map(\.content))
        r = t.call("add_layer", ["preset": "user/layer/Soft lights", "opacity": 0.3])
        #expect(!r.isError, "\(r.text)")
        p = try t.project()
        #expect(p.layers.last?.name == "Soft lights" && p.layers.last?.opacity == 0.3)
        #expect(p.layers.last?.content == p.layers[1].content)
        #expect(t.call("add_layer", ["preset": "golden-bokeh"]).text.contains("project preset"))
        #expect(t.call("add_layer", ["preset": "user/layer/Soft lights", "type": "snow"]).isError)
    }

    @Test func randomiseIsReproducibleAndRespectsLocks() throws {
        let dir = TempDir()
        let t = tools(dir)
        t.checksComfort = true
        #expect(!t.call("create_project", ["path": .string(dir.file("R.sundayloop").path), "preset": "midnight-silk"]).isError)
        #expect(!t.call("update_layer", ["layer": 1, "settings": [:]]).isError)
        let before = try t.project()
        var lockedP = before
        lockedP.layers[1].isLocked = true
        try t.session!.commit(lockedP, replacing: before, action: "Lock")

        var r = t.call("randomise", ["strength": "balanced", "seed": 77])
        #expect(!r.isError, "\(r.text)")
        #expect(r.text.contains("seed") && r.text.contains("Left locked layers alone: Aurora"), "\(r.text)")
        let after = try t.project()
        #expect(after.layers[1] == lockedP.layers[1])
        #expect(after.layers[0] != lockedP.layers[0])
        // The seed reproduces it.
        let seed = UInt32(r.text.components(separatedBy: "seed ")[1].prefix { $0.isNumber })!
        #expect(after == Randomiser.variation(of: lockedP, seed: seed, strength: .balanced))

        r = t.call("randomise", ["layer": 1])
        #expect(r.isError && r.text.contains("locked"))
        r = t.call("randomise", ["layer": 2, "strength": "bold"])
        #expect(!r.isError, "\(r.text)")
        let one = try t.project()
        #expect(one.palette == after.palette && one.layers[0] == after.layers[0] && one.layers[2] != after.layers[2])
        #expect(t.call("randomise", ["strength": "wild"]).isError)
    }

    @Test func textSafeDimming() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        var r = t.call("set_text_safe", ["area": "lowerThird", "amount": 0.6])
        #expect(!r.isError && r.text.contains("lower third"), "\(r.text)")
        #expect(try t.project().grade.textSafe == .lowerThird)
        #expect(try t.project().grade.textSafeAmount == 0.6)
        #expect(t.call("set_text_safe", ["amount": 2]).isError)
        #expect(t.call("set_text_safe", ["area": "top"]).isError)
        r = t.call("set_text_safe", ["area": "off"])
        #expect(r.text.contains("off"))
        #expect(try JSON.parse(t.call("get_project").text)["grade"]?["textSafe"] == "off")
    }
}

/// The entries in a project file.
func archived(_ url: URL) throws -> Set<String> {
    Set(try ZipArchive.items(in: Data(contentsOf: url)).map(\.name))
}
