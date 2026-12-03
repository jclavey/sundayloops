import Darwin
import Foundation
import LoopCore

// The local socket between the MCP server and the running app. A Unix domain
// socket in Application Support: no network port, and only this user can
// connect (the folder is 0700, the socket 0600, and each connection's user is
// checked). Messages are the same JSON-RPC lines as MCP's stdio transport.

public enum AssistantSocket {
    /// Where the app listens. `SUNDAYLOOPS_SOCKET` overrides it (for testing).
    public static var defaultPath: String {
        if let p = ProcessInfo.processInfo.environment["SUNDAYLOOPS_SOCKET"], !p.isEmpty { return p }
        return URL.applicationSupportDirectory.appending(path: AppInfo.name).appending(path: "assistant.sock").path
    }
}

/// A connected socket, read and written a line at a time.
public final class LineSocket: @unchecked Sendable {
    let fd: Int32
    private var buffer = Data()
    private let writeLock = NSLock()
    private var closed = false
    private let closeLock = NSLock()

    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        // A write to a closed peer returns an error instead of killing the process.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { close() }

    /// Connects to a listening socket, or nil if nothing is listening there.
    public static func connect(to path: String) -> LineSocket? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        guard var addr = sockaddr(path: path) else { Darwin.close(fd); return nil }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: Darwin.sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard ok else { Darwin.close(fd); return nil }
        return LineSocket(fd: fd)
    }

    /// The next line, without its newline, or nil at the end.
    public func readLine() -> String? {
        while true {
            if let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                return String(decoding: line, as: UTF8.self)
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }

    /// Writes a line (adding the newline). False if the other end has gone.
    @discardableResult
    public func write(_ line: String) -> Bool {
        writeLock.withLock {
            let data = Array((line + "\n").utf8)
            var sent = 0
            while sent < data.count {
                let n = data[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                sent += n
            }
            return true
        }
    }

    public func close() {
        closeLock.withLock {
            guard !closed else { return }
            closed = true
            Darwin.close(fd)
        }
    }

    /// Stops reads on both ends, so a thread blocked in `readLine` returns.
    func shutdown() { Darwin.shutdown(fd, SHUT_RDWR) }

    static func sockaddr(path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }
}

/// Listens on a socket and answers each connection's lines with the same
/// tools, one request at a time across all connections.
public final class AssistantSocketServer: @unchecked Sendable {
    public let path: String
    let tools: ToolProvider
    let name: String
    let version: String
    /// Every request from every connection runs here, in order.
    let queue = DispatchQueue(label: "assistant.socket.requests")
    private var listenFD: Int32 = -1
    private var connections: [LineSocket] = []
    private let lock = NSLock()

    public init(path: String = AssistantSocket.defaultPath, tools: ToolProvider, name: String = "sundayloops",
                version: String = AppInfo.version) {
        self.path = path; self.tools = tools; self.name = name; self.version = version
    }

    public enum StartError: Error, CustomStringConvertible {
        case inUse(String)
        case system(String)
        public var description: String {
            switch self {
            case .inUse(let p): "Another copy of the app is already listening at \(p)"
            case .system(let s): s
            }
        }
    }

    public func start() throws {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        chmod(dir, 0o700)
        if let other = LineSocket.connect(to: path) {
            other.close()
            throw StartError.inUse(path)
        }
        unlink(path) // left over from a run that didn't stop cleanly
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StartError.system("socket: \(String(cString: strerror(errno)))") }
        guard var addr = LineSocket.sockaddr(path: path) else {
            Darwin.close(fd); throw StartError.system("Socket path too long: \(path)")
        }
        let old = umask(0o077) // the socket is created 0600
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, listen(fd, 8) == 0 else {
            let e = String(cString: strerror(errno))
            Darwin.close(fd)
            throw StartError.system("Can't listen at \(path): \(e)")
        }
        chmod(path, 0o600)
        lock.withLock { listenFD = fd }
        let t = Thread { [weak self] in self?.acceptLoop(fd) }
        t.name = "assistant.socket.accept"
        t.start()
    }

    public func stop() {
        let (fd, conns) = lock.withLock { () -> (Int32, [LineSocket]) in
            let r = (listenFD, connections)
            listenFD = -1
            connections = []
            return r
        }
        guard fd >= 0 else { return }
        unlink(path)
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        for c in conns { c.shutdown() }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return // stopped
            }
            // Only this user's processes.
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { Darwin.close(c); continue }
            let conn = LineSocket(fd: c)
            lock.withLock { connections.append(conn) }
            let t = Thread { [weak self] in self?.serve(conn) }
            t.name = "assistant.socket.connection"
            t.start()
        }
    }

    private func serve(_ conn: LineSocket) {
        let server = MCPServer(provider: tools, name: name, version: version, send: { conn.write($0) })
        // The MCP server on the other end decides what its client sees.
        server.repliesWhenCancelled = true
        while let line = conn.readLine() {
            if server.noteCancellation(line) { continue }
            queue.async { server.handle(line) }
        }
        lock.withLock { connections.removeAll { $0 === conn } }
        // After its queued requests, so none writes to a closed (or reused) descriptor.
        queue.async { conn.close() }
    }
}
