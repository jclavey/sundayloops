import Foundation

/// The MCP server's choice, for each tool call, between the running app and
/// project files. If the app is listening on its socket, the call goes there:
/// it works on the project open in the app, shows in the preview and undoes
/// as one step, and the app's project is never edited behind its back.
/// Otherwise the tools work on files here. Everything else (initialize, the
/// tool list) is answered here, since the tools are the same either way.
public final class AssistantRouter: @unchecked Sendable {
    public enum Route: Equatable { case app, files }

    let local: MCPServer
    let localTools: AssistantTools
    let socketPath: String
    let send: @Sendable (String) -> Void

    private let lock = NSLock()
    private var link: LineSocket?
    private var lastRoute: Route?
    /// The id of the call waiting on the app, so a cancellation can be passed on.
    private var inFlight: JSON?

    public init(tools: AssistantTools, socketPath: String = AssistantSocket.defaultPath,
                name: String, version: String, send: @escaping @Sendable (String) -> Void) {
        localTools = tools
        self.socketPath = socketPath
        self.send = send
        local = MCPServer(provider: tools, name: name, version: version, send: send)
    }

    /// Call as soon as a line arrives. True if it was a cancellation, which
    /// is also passed to the app if the call is running there.
    public func noteCancellation(_ line: String) -> Bool {
        guard local.noteCancellation(line) else { return false }
        let target = lock.withLock { inFlight != nil ? link : nil }
        target?.write(line)
        return true
    }

    /// Handles one line from the client. Call these in order, one at a time.
    public func handle(_ line: String) {
        guard let msg = try? JSON.parse(line), msg["method"]?.string == "tools/call", let id = msg["id"] else {
            local.handle(line)
            return
        }
        if let reply = callApp(line, id: id) {
            if local.takeCancelled(id) { return }
            send(noted(reply, route: .app).compact())
            return
        }
        guard let reply = local.reply(msg) else { return }
        send(noted(reply, route: .files).compact())
    }

    /// Sends a call to the app and relays its progress. Nil if the app isn't
    /// running (or quit before taking the request), so it's done here instead.
    func callApp(_ line: String, id: JSON) -> JSON? {
        for attempt in 0..<2 {
            guard let conn = connection(fresh: attempt > 0) else { return nil }
            lock.withLock { inFlight = id }
            defer { lock.withLock { inFlight = nil } }
            guard conn.write(line) else { drop(conn); continue } // the app went away since the last call
            while let reply = conn.readLine() {
                guard let msg = try? JSON.parse(reply) else { continue }
                if msg["method"] != nil { send(reply); continue } // progress
                if msg["id"] == id {
                    // The app answered with a protocol error: it doesn't know this
                    // tool, so it's an older (or newer) version than this server.
                    if let e = msg["error"] {
                        return MCPServer.result(id: id, ToolResult.error(
                            "The running SundayLoops app couldn't do this (\(e["message"]?.string ?? "error")). It may be a different version from this MCP server: quit the app and open it again, then retry."
                        ).json)
                    }
                    return msg
                }
            }
            drop(conn)
            return MCPServer.result(id: id, ToolResult.error(
                "The SundayLoops app closed before answering, so this may or may not have been done. Use get_project to see the project as it is now."
            ).json)
        }
        return nil
    }

    private func connection(fresh: Bool) -> LineSocket? {
        if !fresh, let c = lock.withLock({ link }) { return c }
        let c = LineSocket.connect(to: socketPath)
        lock.withLock { link = c }
        return c
    }

    private func drop(_ conn: LineSocket) {
        conn.close()
        lock.withLock { if link === conn { link = nil } }
    }

    /// Says where the call went when that changes, so the assistant knows
    /// which project it's working on.
    func noted(_ reply: JSON, route: Route) -> JSON {
        let changed = lock.withLock { () -> Bool in
            defer { lastRoute = route }
            return lastRoute != route && (route == .app || lastRoute == .app)
        }
        guard changed, case .object(var o) = reply, case .object(var result)? = o["result"],
              case .array(let content)? = result["content"] else { return reply }
        let note: String
        switch route {
        case .app:
            note = "(The SundayLoops app is running, so this worked on the project open in it: changes show in its preview, and each one can be undone there.)"
        case .files:
            let file = localTools.session?.fileURL.map { " The open file is \($0.path)." } ?? " Use open_project to choose one."
            note = "(The SundayLoops app isn't running, so this worked on project files." + file + ")"
        }
        result["content"] = .array([["type": "text", "text": .string(note)]] + content)
        o["result"] = .object(result)
        return .object(o)
    }
}
