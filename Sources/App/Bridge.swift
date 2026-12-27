import Foundation
import Security

// How Claude Code reaches this app's tools.
//
// Claude Code starts a tool server as a child process and talks to it over
// that process's standard input and output. The child it starts is this same
// executable with `--mcp-bridge`; all that child does is relay bytes to the
// running app over a loopback socket (BridgeRelay). The app answers the tool
// calls itself (BridgeServer), because the app is what holds the screen and
// accessibility permissions and draws on the screen.

/// The relay process. Runs instead of the app when launched with `--mcp-bridge`.
enum BridgeRelay {
    static func run() -> Int32 {
        let environment = ProcessInfo.processInfo.environment
        guard let portText = environment["WINGSUIT_PORT"], let port = UInt16(portText), port > 0,
              let token = environment["WINGSUIT_TOKEN"], !token.isEmpty else {
            fputs("wingsuit bridge: WINGSUIT_PORT and WINGSUIT_TOKEN are required\n", stderr)
            return 2
        }

        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            fputs("wingsuit bridge: could not create a socket\n", stderr)
            return 1
        }
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            fputs("wingsuit bridge: the Wingsuit app is not running\n", stderr)
            return 1
        }
        guard SocketIO.writeAll(descriptor, Data((token + "\n").utf8)) else { return 1 }

        // Claude Code → app.
        let upstream = Thread {
            pump(from: STDIN_FILENO, to: descriptor)
            // Claude Code closed our input: it is done with us.
            exit(0)
        }
        upstream.start()

        // App → Claude Code. Ends when the app closes the connection.
        pump(from: descriptor, to: STDOUT_FILENO)
        return 0
    }

    private static func pump(from source: Int32, to destination: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(source, &buffer, buffer.count)
            if count > 0 {
                if !SocketIO.writeAll(destination, Data(buffer[0..<count])) { return }
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                return
            }
        }
    }
}

/// Accepts relay connections on the loopback interface and serves tool calls.
final class BridgeServer {
    struct StartError: Error, CustomStringConvertible {
        let description: String
    }

    /// A fresh secret for each launch. A connection that does not present it is dropped,
    /// so no other program on this Mac can drive the tools.
    let token: String
    private(set) var port: UInt16 = 0

    private let core: MCPServerCore
    private let isStopped = Locked(false)
    /// Closing it wakes the thread that waits for somebody to connect.
    private var wakeUp: Int32 = -1
    /// Those that are open, to tell them when the tools change, and to end them.
    private let connections = Locked([BridgeConnection]())

    init(core: MCPServerCore) {
        self.core = core
        self.token = Self.makeToken()
    }

    /// Gives Claude Code other tools from now on. One that is connected is told, and asks for the list again.
    func offer(_ tools: [MCPTool]) {
        guard tools != core.tools else { return }
        core.tools = tools
        for connection in connections.withValue({ $0 }) { connection.toolsChanged() }
    }

    /// Whether every Claude Code that is connected has the tools as they are now.
    var toolsAreKnown: Bool { connections.withValue { $0 }.allSatisfy(\.knowsTools) }

    static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255, using: &generator) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func start() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw StartError(description: "socket: \(String(cString: strerror(errno)))")
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0    // any free port
        address.sin_addr.s_addr = inet_addr("127.0.0.1")    // this Mac only
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(descriptor, 8) == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw StartError(description: "bind/listen: \(reason)")
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw StartError(description: "getsockname: \(reason)")
        }

        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw StartError(description: "pipe: \(reason)")
        }
        // Not for the programs Wingsuit starts: with one of them holding on to it, closing it here would wake nobody.
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        // Whoever knocked may be gone by the time they are let in: that mustn't leave the thread waiting for the next.
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let wokenBy = ends[0]
        wakeUp = ends[1]
        port = UInt16(bigEndian: actual.sin_port)

        let core = self.core
        let token = self.token
        let connections = self.connections
        let isStopped = self.isStopped
        let thread = Thread {
            // Nobody else closes it: its number could be somebody else's by the time this thread went back to waiting on it.
            defer {
                close(descriptor)
                close(wokenBy)
            }
            while true {
                var waitingFor = [pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0), pollfd(fd: wokenBy, events: Int16(POLLIN), revents: 0)]
                _ = poll(&waitingFor, 2, -1)
                let client = accept(descriptor, nil, nil)
                if isStopped.withValue({ $0 }) {
                    if client >= 0 { close(client) }
                    return
                }
                if client < 0 {
                    switch errno {
                    case EINTR, ECONNABORTED, EAGAIN:
                        continue    // that one caller gave up; keep listening
                    case EMFILE, ENFILE, ENOBUFS, ENOMEM:
                        usleep(200_000)    // short of resources for the moment
                        continue
                    default:
                        Log.write("Bridge: no longer listening: \(String(cString: strerror(errno)))")
                        return
                    }
                }
                // It has that from the one it came in by, and its own thread is to wait.
                _ = fcntl(client, F_SETFL, 0)
                let connection = BridgeConnection(descriptor: client, core: core, token: token)
                let worker = Thread {
                    connections.withValue { $0.append(connection) }
                    // Stopped at this very moment, it may have been overlooked.
                    if isStopped.withValue({ $0 }) { connection.hangUp() }
                    connection.run()
                    connections.withValue { $0.removeAll { $0 === connection } }
                }
                worker.name = "wingsuit.bridge.connection"
                worker.start()
            }
        }
        thread.name = "wingsuit.bridge.accept"
        thread.start()
    }

    /// Nobody gets in any more, and whoever is connected is hung up on. Each thread closes what it was waiting on itself. Returns at once.
    func stop() {
        let wasRunning = isStopped.withValue { isStopped -> Bool in
            defer { isStopped = true }
            return !isStopped && port > 0
        }
        guard wasRunning else { return }
        for connection in connections.withValue({ $0 }) { connection.hangUp() }
        close(wakeUp)
    }
}

/// One relay connection: reads requests line by line and writes replies.
final class BridgeConnection {
    private let descriptor: Int32
    private let core: MCPServerCore
    private let token: String
    /// Held for as long as something is written, which can take as long as the other side takes to read.
    private let writeLock = NSLock()
    /// Once it is, its descriptor may be somebody else's.
    private let isClosed = Locked(false)
    /// How often the tools have changed since it first asked for them, and how many of those changes it has been sent.
    private struct ToolList {
        var isAskedFor = false
        var changes = 0
        var sent = 0
    }
    private let toolList = Locked(ToolList())
    /// Not whether it has them at all: that is for Claude Code to see to as it starts.
    var knowsTools: Bool { toolList.withValue { $0.sent >= $0.changes } }
    /// Tool calls run strictly one after another, in the order they arrive.
    private var toolChain: Task<Void, Never>?

    init(descriptor: Int32, core: MCPServerCore, token: String) {
        self.descriptor = descriptor
        self.core = core
        self.token = token
    }

    func run() {
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        guard authenticate() else {
            Log.write("Bridge: rejected a connection with a wrong or missing token")
            shut()
            return
        }
        Log.write("Bridge: Claude Code connected")

        var lines = LineBuffer()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                for line in lines.append(Data(chunk[0..<count])) where !line.isEmpty {
                    dispatch(line)
                }
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        Log.write("Bridge: Claude Code disconnected")
        shut()
    }

    /// The first line must be the token. Read a byte at a time so nothing after it is consumed.
    private func authenticate() -> Bool {
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        defer {
            var none = timeval(tv_sec: 0, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        }

        var received: [UInt8] = []
        var byte: UInt8 = 0
        var sawNewline = false
        while received.count <= 128 {
            let count = read(descriptor, &byte, 1)
            if count == 1 {
                if byte == 0x0A { sawNewline = true; break }
                received.append(byte)
            } else if count < 0 && errno == EINTR {
                continue
            } else {
                return false
            }
        }

        let expected = Array(token.utf8)
        guard sawNewline, received.count == expected.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(received, expected) { difference |= left ^ right }
        return difference == 0
    }

    private func dispatch(_ line: Data) {
        let inbound = core.decode(line)
        if case .request(_, "tools/list", _) = inbound {
            // Noted before the answer is put together: a change from here on is one it has to be told of.
            let changes = toolList.withValue { list -> Int in
                list.isAskedFor = true
                return list.changes
            }
            Task {
                if let reply = await self.core.respond(to: inbound) { self.send(reply.serialized()) }
                self.toolList.withValue { $0.sent = max($0.sent, changes) }
            }
        } else if inbound.isToolCall {
            let previous = toolChain
            toolChain = Task {
                await previous?.value
                if let reply = await self.core.respond(to: inbound) { self.send(reply.serialized()) }
            }
        } else {
            Task {
                if let reply = await self.core.respond(to: inbound) { self.send(reply.serialized()) }
            }
        }
    }

    /// The tools are others now. One that hasn't asked for them yet gets the new ones when it does.
    func toolsChanged() {
        let mustTell = toolList.withValue { list -> Bool in
            if list.isAskedFor { list.changes += 1 }
            return list.isAskedFor
        }
        // Not on the main thread, which this is called on: writing can take as long as the other side takes to read.
        if mustTell { DispatchQueue.global(qos: .userInitiated).async { self.send(MCPServerCore.toolsChangedNotification.serialized()) } }
    }

    private func send(_ data: Data) {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard !isClosed.withValue({ $0 }) else { return }
        var framed = data
        framed.append(0x0A)
        _ = SocketIO.writeAll(descriptor, framed)
    }

    /// Ends it from this side: reading and writing come to an end on both, and `run` closes it. Never waits.
    func hangUp() {
        isClosed.withValue { if !$0 { shutdown(descriptor, SHUT_RDWR) } }
    }

    private func shut() {
        writeLock.lock()
        defer { writeLock.unlock() }
        isClosed.withValue { isClosed in
            guard !isClosed else { return }
            isClosed = true
            close(descriptor)
        }
    }
}
