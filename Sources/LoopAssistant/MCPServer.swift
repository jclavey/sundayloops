import Foundation

// The Model Context Protocol, by hand: JSON-RPC 2.0 messages, one per line,
// over stdin and stdout. Only what a tools-only server needs: initialize,
// ping, tools/list, tools/call, progress and cancellation.

/// What a tool returns: text and images for the assistant to read, or an
/// error it can correct.
public struct ToolResult: Sendable {
    public enum Content: Sendable {
        case text(String)
        case png(Data)
    }

    public var content: [Content]
    public var isError: Bool

    public init(_ content: [Content], isError: Bool = false) {
        self.content = content; self.isError = isError
    }

    public static func text(_ s: String) -> ToolResult { ToolResult([.text(s)]) }
    public static func error(_ s: String) -> ToolResult { ToolResult([.text(s)], isError: true) }

    /// All the text, for tests and logs.
    public var text: String {
        content.compactMap { if case .text(let s) = $0 { return s }; return nil }.joined(separator: "\n")
    }

    public var images: [Data] {
        content.compactMap { if case .png(let d) = $0 { return d }; return nil }
    }

    var json: JSON {
        .object([
            "content": .array(content.map {
                switch $0 {
                case .text(let s): ["type": "text", "text": .string(s)]
                case .png(let d): ["type": "image", "mimeType": "image/png", "data": .string(d.base64EncodedString())]
                }
            }),
            "isError": .bool(isError),
        ])
    }
}

/// A tool as it describes itself to the assistant.
public struct ToolSpec: Sendable {
    public var name: String
    public var description: String
    /// JSON Schema for the arguments.
    public var inputSchema: JSON

    public init(_ name: String, _ description: String, _ inputSchema: JSON) {
        self.name = name; self.description = description; self.inputSchema = inputSchema
    }

    var json: JSON { ["name": .string(name), "description": .string(description), "inputSchema": inputSchema] }
}

/// What a running tool can do besides return: report progress and see
/// whether it has been cancelled.
public struct ToolContext: Sendable {
    public var progress: @Sendable (Double, String?) -> Void
    public var isCancelled: @Sendable () -> Bool

    public init(progress: @escaping @Sendable (Double, String?) -> Void = { _, _ in },
                isCancelled: @escaping @Sendable () -> Bool = { false }) {
        self.progress = progress; self.isCancelled = isCancelled
    }
}

public protocol ToolProvider: AnyObject {
    var tools: [ToolSpec] { get }
    var instructions: String { get }
    func call(_ name: String, _ arguments: [String: JSON], context: ToolContext) -> ToolResult
}

public final class MCPServer: @unchecked Sendable {
    /// Newest first. A client asking for one of these gets it; otherwise the newest.
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    let provider: ToolProvider
    let name: String
    let version: String
    /// Writes one message (a line, without its newline).
    let send: @Sendable (String) -> Void

    private let lock = NSLock()
    private var cancelled: Set<String> = []
    /// MCP says a cancelled request gets no reply. Over the app's socket it
    /// does, so the MCP server relaying it isn't left waiting.
    public var repliesWhenCancelled = false

    public init(provider: ToolProvider, name: String, version: String, send: @escaping @Sendable (String) -> Void) {
        self.provider = provider; self.name = name; self.version = version; self.send = send
    }

    /// Notes a cancellation, if `line` is one. Call this as soon as a line is
    /// read, before queueing it, so a running tool can see it. Returns true
    /// if the line was a cancellation (and needs no other handling).
    public func noteCancellation(_ line: String) -> Bool {
        guard line.contains("notifications/cancelled"), let msg = try? JSON.parse(line),
              msg["method"]?.string == "notifications/cancelled", let id = msg["params"]?["requestId"] else { return false }
        lock.withLock { _ = cancelled.insert(id.compact()) }
        return true
    }

    /// True (once) if the request with this id was cancelled; forgets it.
    public func takeCancelled(_ id: JSON) -> Bool {
        lock.withLock { cancelled.remove(id.compact()) != nil }
    }

    /// Handles one line from the client, sending any replies.
    public func handle(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let msg = try? JSON.parse(trimmed) else {
            send(Self.error(id: .null, code: -32700, "Parse error").compact())
            return
        }
        if case .array(let batch) = msg {
            let replies = batch.compactMap(reply)
            if !replies.isEmpty { send(JSON.array(replies).compact()) }
        } else if let r = reply(msg) {
            send(r.compact())
        }
    }

    /// The reply to one request, or nil for a notification (or a response
    /// to us, which this server never asks for).
    public func reply(_ msg: JSON) -> JSON? {
        guard let method = msg["method"]?.string else {
            return msg["id"] == nil ? nil : (msg["result"] != nil || msg["error"] != nil ? nil
                : Self.error(id: msg["id"]!, code: -32600, "Invalid request"))
        }
        guard let id = msg["id"] else { return nil } // notifications: initialized, cancelled, ...
        let params = msg["params"]?.object ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            let v = Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0]
            return Self.result(id: id, [
                "protocolVersion": .string(v),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .string(name), "version": .string(version)],
                "instructions": .string(provider.instructions),
            ])
        case "ping":
            return Self.result(id: id, [:])
        case "tools/list":
            return Self.result(id: id, ["tools": .array(provider.tools.map(\.json))])
        case "tools/call":
            guard let name = params["name"]?.string else {
                return Self.error(id: id, code: -32602, "tools/call needs a tool name")
            }
            guard provider.tools.contains(where: { $0.name == name }) else {
                return Self.error(id: id, code: -32602, "Unknown tool: \(name)")
            }
            let args = params["arguments"]?.object ?? [:]
            let token = params["_meta"]?["progressToken"]
            let key = id.compact()
            let send = self.send
            let context = ToolContext(
                progress: { fraction, message in
                    guard let token else { return }
                    var p: [String: JSON] = ["progressToken": token, "progress": .number(fraction), "total": 1]
                    if let message { p["message"] = .string(message) }
                    send(JSON.object(["jsonrpc": "2.0", "method": "notifications/progress", "params": .object(p)]).compact())
                },
                isCancelled: { [weak self] in self?.lock.withLock { self?.cancelled.contains(key) } ?? false }
            )
            let result = provider.call(name, args, context: context)
            let wasCancelled = lock.withLock { cancelled.remove(key) != nil }
            // A cancelled request gets no reply.
            return wasCancelled && !repliesWhenCancelled ? nil : Self.result(id: id, result.json)
        default:
            return Self.error(id: id, code: -32601, "Method not found: \(method)")
        }
    }

    static func result(id: JSON, _ result: JSON) -> JSON {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func error(id: JSON, code: Int, _ message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    /// Runs the server on stdin and stdout until stdin closes. Requests are
    /// handled one at a time, in order; a cancellation is seen at once.
    public func runStdio() {
        Self.runStdio(noteCancellation: noteCancellation, handle: handle)
    }

    /// Reads stdin until it closes: each line goes to `noteCancellation` at
    /// once, and unless it was a cancellation, to `handle` in order on a queue.
    public static func runStdio(noteCancellation: (String) -> Bool, handle: @escaping (String) -> Void) {
        let queue = DispatchQueue(label: "mcp.requests")
        let group = DispatchGroup()
        while let line = readLine(strippingNewline: true) {
            if noteCancellation(line) { continue }
            group.enter()
            queue.async { handle(line); group.leave() }
        }
        group.wait()
    }

    /// A writer for `send` that puts each message on its own line of stdout.
    public static func stdoutWriter() -> @Sendable (String) -> Void {
        let lock = NSLock()
        return { line in
            lock.withLock {
                FileHandle.standardOutput.write(Data((line + "\n").utf8))
            }
        }
    }
}
