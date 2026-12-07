import Darwin
import Foundation
import Testing
@testable import LoopAssistant
import LoopCore

// The socket between the MCP server and the running app, and the choice for
// each call between the app and files. The "app" here is a socket server
// with the same tools on a project file, as the app has on its open project.

/// A socket path short enough for sockaddr_un (104 bytes).
func socketPath() -> String {
    FileManager.default.temporaryDirectory.appending(path: "sl-\(UUID().uuidString.prefix(8)).sock").path
}

/// A tools/call line.
func callLine(_ id: Int, _ name: String, _ args: JSON = [:], progressToken: JSON? = nil) -> String {
    var params: [String: JSON] = ["name": .string(name), "arguments": args]
    if let progressToken { params["_meta"] = ["progressToken": progressToken] }
    return JSON.object(["jsonrpc": "2.0", "id": .number(Double(id)), "method": "tools/call", "params": .object(params)]).compact()
}

extension Lines {
    /// Parsed replies (with an id), skipping notifications.
    var replies: [JSON] { all.compactMap { try? JSON.parse($0) }.filter { $0["id"] != nil } }
    var notifications: [JSON] { all.compactMap { try? JSON.parse($0) }.filter { $0["method"] != nil } }
}

func text(_ reply: JSON) -> String {
    (reply["result"]?["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
}

/// A project file and an "app" serving it on a socket.
final class FakeApp {
    let dir = TempDir()
    let path = socketPath()
    let tools = AssistantTools()
    let server: AssistantSocketServer
    var file: URL { dir.file("App.sundayloop") }

    init() throws {
        tools.checksComfort = false
        let r = tools.call("create_project", ["path": .string(dir.file("App.sundayloop").path)], context: ToolContext())
        #expect(!r.isError, "\(r.text)")
        server = AssistantSocketServer(path: path, tools: tools)
        try server.start()
    }

    deinit { server.stop() }
}

@Suite(.serialized) struct AppLinkTests {
    @Test func callsGoToTheAppWhileItIsListening() throws {
        let app = try FakeApp()
        let out = Lines()
        let local = AssistantTools()
        let router = AssistantRouter(tools: local, socketPath: app.path, name: "s", version: "1", send: out.append)

        router.handle(callLine(1, "add_layer", ["type": "snow"]))
        router.handle(callLine(2, "add_layer", ["type": "dust"]))
        let replies = out.replies
        #expect(replies.count == 2)
        #expect(replies.allSatisfy { $0["result"]?["isError"] == false }, "\(replies)")
        #expect(text(replies[0]).contains("the project open in it"), "says where it went: \(text(replies[0]))")
        #expect(!text(replies[1]).contains("the project open in it"), "only when that changes")
        #expect(try Project.load(from: app.file).layers.map(\.content.type.id) == ["gradient", "snow", "dust"])
        #expect(local.session == nil, "nothing was done locally")

        // Requests that aren't tool calls are answered here.
        router.handle(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)
        #expect(out.replies.last?["result"]?["tools"]?.array?.isEmpty == false)
    }

    @Test func callsWorkOnFilesWhenTheAppIsntRunningOrQuits() throws {
        let app = try FakeApp()
        let out = Lines()
        let local = AssistantTools()
        local.checksComfort = false
        let router = AssistantRouter(tools: local, socketPath: app.path, name: "s", version: "1", send: out.append)
        router.handle(callLine(1, "get_project"))
        #expect(text(out.replies[0]).contains("App.sundayloop"))

        app.server.stop()
        router.handle(callLine(2, "get_project"))
        let r = out.replies[1]
        #expect(r["result"]?["isError"] == true, "no file is open here")
        #expect(text(r).contains("isn't running"), "\(text(r))")
        #expect(text(r).contains("open_project"))

        // Back on files, the tools work as before.
        router.handle(callLine(3, "open_project", ["path": .string(app.file.path)]))
        router.handle(callLine(4, "add_layer", ["type": "embers"]))
        #expect(out.replies[3]["result"]?["isError"] == false, "\(text(out.replies[3]))")
        #expect(try Project.load(from: app.file).layers.count == 2)

        // Nothing listening at all: straight to files.
        let none = Lines()
        let r2 = AssistantRouter(tools: AssistantTools(), socketPath: socketPath(), name: "s", version: "1", send: none.append)
        r2.handle(callLine(1, "get_project"))
        #expect(text(none.replies[0]).contains("No project is open"))
        #expect(!text(none.replies[0]).contains("isn't running"), "no note before the app has been seen")
    }

    @Test func progressComesBackFromTheApp() throws {
        let app = try FakeApp()
        for (tool, args) in [("add_layer", ["type": "dust"]), ("set_export", ["resolution": "540", "fps": 24]),
                             ("set_loop", ["locked_duration": 3])] as [(String, JSON)] {
            #expect(!app.tools.call(tool, args.object!, context: ToolContext()).isError)
        }
        let out = Lines()
        let router = AssistantRouter(tools: AssistantTools(), socketPath: app.path, name: "s", version: "1", send: out.append)
        router.handle(callLine(1, "export", [:], progressToken: "tok"))
        #expect(text(out.replies[0]).contains("The file checks pass."), "\(text(out.replies[0]))")
        let progress = out.notifications.filter { $0["method"] == "notifications/progress" }
        #expect(!progress.isEmpty)
        #expect(progress.allSatisfy { $0["params"]?["progressToken"] == "tok" })
    }

    @Test func theSocketIsPrivateAndHasOneListener() throws {
        let app = try FakeApp()
        var st = stat()
        #expect(stat(app.path, &st) == 0)
        #expect(st.st_mode & 0o777 == 0o600)
        let second = AssistantSocketServer(path: app.path, tools: AssistantTools())
        #expect(throws: AssistantSocketServer.StartError.self) { try second.start() }
        app.server.stop()
        #expect(!FileManager.default.fileExists(atPath: app.path), "removed when stopped")
    }

    @Test func overTheSocketACancelledRequestStillGetsAReply() {
        let out = Lines()
        let server = MCPServer(provider: AssistantTools(), name: "s", version: "1", send: out.append)
        server.repliesWhenCancelled = true
        #expect(server.noteCancellation(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#))
        server.handle(callLine(7, "get_project"))
        #expect(out.replies.count == 1, "so the MCP server relaying it isn't left waiting")
    }

    @Test func aChangeIsRefusedIfTheProjectChangedMeanwhile() throws {
        let dir = TempDir()
        let t = try makeTools(dir)
        let s = try #require(t.session)
        let before = try s.current()
        var edited = before
        edited.name = "Edited by the user"
        try s.commit(edited, replacing: before, action: "user")
        var mine = before
        mine.loop.variety = .longer
        #expect(throws: ToolError.self) { try s.commit(mine, replacing: before, action: "assistant") }
        #expect(try s.current().name == "Edited by the user")
    }
}

/// An "app" that knows no tools, as an older version might not know a new one.
final class EmptyTools: ToolProvider {
    var tools: [ToolSpec] { [] }
    var instructions: String { "" }
    func call(_ name: String, _ arguments: [String: JSON], context: ToolContext) -> ToolResult { .error("no") }
}

@Suite struct AppVersionTests {
    @Test func anAppThatDoesntKnowTheToolSaysSoReadably() throws {
        let path = socketPath()
        let tools = EmptyTools()
        let server = AssistantSocketServer(path: path, tools: tools)
        try server.start()
        defer { server.stop() }
        let out = Lines()
        let router = AssistantRouter(tools: AssistantTools(), socketPath: path, name: "s", version: "1", send: out.append)
        router.handle(callLine(1, "set_palette", ["preset": "advent"]))
        let r = try #require(out.replies.first)
        #expect(r["error"] == nil)
        #expect(r["result"]?["isError"] == true)
        #expect(text(r).contains("quit the app and open it again"), "\(text(r))")
    }
}
