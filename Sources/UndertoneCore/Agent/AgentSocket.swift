import Foundation

/// The app's door for `Undertone --mcp`: a Unix socket only its owner can use.
public enum AgentSocket {
    static let largest = 1 << 20

    /// In the app's folder; beside the notes when they are another folder's, so that trying things never reaches the owner's app.
    public static func path(support: URL, otherNotes: URL?) -> String {
        otherNotes.map { $0.path + ".sock" } ?? support.appendingPathComponent("agent.sock").path
    }

    /// Nil when the path is longer than a socket's can be.
    fileprivate static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    fileprivate static func with<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = address
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    fileprivate static func set(_ descriptor: Int32, _ option: Int32, seconds: Double) {
        var time = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
        setsockopt(descriptor, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    fileprivate static func quiet(_ descriptor: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The next line, or nil at the end, on a silence longer than the socket allows, or on a line too long (`tooLong`).
    fileprivate static func lines(_ descriptor: Int32, _ splitter: inout LineSplitter) -> [LineSplitter.Line]? {
        var buffer = [UInt8](repeating: 0, count: 1 << 14)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            let lines = splitter.push(Data(buffer[0..<count]))
            if !lines.isEmpty { return lines }
        }
    }
}

/// The app's side. Each connection has a thread of its own: what a client sends, or does not, never holds the main one.
public final class AgentServer: @unchecked Sendable {
    public typealias Handler = @Sendable (AgentRequest) async -> AgentReply

    public enum Failure: Error, Equatable {
        case pathTooLong
        /// Another Undertone answers there.
        case taken
        /// Something that is not a socket of the owner's is in the way.
        case occupied
        case system(Int32)
    }

    /// More than one client may have all its calls going at once.
    private static let connections = 32

    private let path: String
    private let handler: Handler
    private let idle: Double
    private let source: DispatchSourceRead
    private let inode: ino_t
    private let lock = NSLock()
    private var open = 0

    public init(path: String, idle: Double = 60, handler: @escaping Handler) throws {
        self.path = path
        self.handler = handler
        self.idle = idle
        guard let address = AgentSocket.address(path) else { throw Failure.pathTooLong }
        var there = stat()
        if lstat(path, &there) == 0 {
            // Left by a crash: replaced only when nobody answers, and only when it is the owner's socket.
            guard there.st_mode & S_IFMT == S_IFSOCK, there.st_uid == getuid() else { throw Failure.occupied }
            let probe = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(probe) }
            let refused = AgentSocket.with(address) { connect(probe, $0, $1) } != 0 && errno == ECONNREFUSED
            guard refused else { throw Failure.taken }
            unlink(path)
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.system(errno) }
        // Nobody can connect before `listen`: the permissions are right by then.
        guard AgentSocket.with(address, { bind(descriptor, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(descriptor, 16) == 0,
              fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0, lstat(path, &there) == 0 else {
            let error = errno
            close(descriptor)
            throw Failure.system(error)
        }
        inode = there.st_ino
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "Undertone.agent.accept"))
        source.setEventHandler { [weak self] in self?.take(from: descriptor) }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    public func stop() {
        source.cancel()
        var there = stat()
        // Only the one made here: another may have taken its place.
        if lstat(path, &there) == 0, there.st_ino == inode { unlink(path) }
    }

    private func take(from listener: Int32) {
        let descriptor = accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        var user: uid_t = 0, group: gid_t = 0
        let allowed = getpeereid(descriptor, &user, &group) == 0 && user == getuid()
        let room = lock.withLock { () -> Bool in
            guard open < Self.connections else { return false }
            open += 1
            return true
        }
        guard allowed, room else {
            close(descriptor)
            if room { lock.withLock { open -= 1 } }
            return
        }
        // It takes after the listener, which does not wait.
        _ = fcntl(descriptor, F_SETFL, 0)
        AgentSocket.quiet(descriptor)
        AgentSocket.set(descriptor, SO_RCVTIMEO, seconds: idle)
        AgentSocket.set(descriptor, SO_SNDTIMEO, seconds: 10)
        Thread.detachNewThread { [self] in
            serve(descriptor)
            close(descriptor)
            lock.withLock { open -= 1 }
        }
    }

    private func serve(_ descriptor: Int32) {
        var splitter = LineSplitter(limit: AgentSocket.largest)
        func send(_ reply: AgentReply) -> Bool {
            var data = reply.json.data
            data.append(0x0A)
            return writeAll(descriptor, data)
        }
        while let lines = AgentSocket.lines(descriptor, &splitter) {
            for line in lines {
                guard case .line(let data) = line else { _ = send(.refused("The message is too long.")); return }
                guard let json = try? JSON(parsing: data), json.fields != nil else { _ = send(.refused("Not a message.")); return }
                guard json["v"]?.int == AgentRequest.version else {
                    _ = send(.refused("Undertone and this connection are of different versions: restart your agent's app (Undertone may have been updated)."))
                    return
                }
                guard let request = AgentRequest(json) else { _ = send(.refused("Undertone does not know this request.")); return }
                let box = Box(), ready = DispatchSemaphore(value: 0), handler = handler
                Task.detached {
                    box.reply = await handler(request)
                    ready.signal()
                }
                ready.wait()
                guard send(box.reply!) else { return }
            }
        }
    }

    private final class Box: @unchecked Sendable { var reply: AgentReply? }
}

/// The side of `--mcp`: a connection for each thing asked.
public struct AgentClient: Sendable {
    public enum Failure: Error, Equatable {
        /// Nobody is there: the app is closed.
        case closed
        /// It is there and did not answer as it should.
        case silent
    }

    public let path: String

    public init(path: String) { self.path = path }

    /// Whether the app is there.
    public var reachable: Bool {
        guard let descriptor = try? connected() else { return false }
        close(descriptor)
        return true
    }

    public func ask(_ request: AgentRequest, timeout: Double = 40) async throws -> AgentReply {
        try await withCheckedThrowingContinuation { done in
            // Away from Swift's threads: it waits.
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Result { try send(request, timeout: timeout) })
            }
        }
    }

    private func connected() throws -> Int32 {
        guard let address = AgentSocket.address(path) else { throw Failure.closed }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.silent }
        guard AgentSocket.with(address, { connect(descriptor, $0, $1) }) == 0 else {
            let error = errno
            close(descriptor)
            throw error == ENOENT || error == ECONNREFUSED ? Failure.closed : Failure.silent
        }
        return descriptor
    }

    private func send(_ request: AgentRequest, timeout: Double) throws -> AgentReply {
        let descriptor = try connected()
        defer { close(descriptor) }
        AgentSocket.quiet(descriptor)
        AgentSocket.set(descriptor, SO_RCVTIMEO, seconds: timeout)
        AgentSocket.set(descriptor, SO_SNDTIMEO, seconds: timeout)
        var data = request.json.data
        data.append(0x0A)
        var splitter = LineSplitter(limit: AgentSocket.largest)
        guard writeAll(descriptor, data), case .line(let line)? = AgentSocket.lines(descriptor, &splitter)?.first,
              let reply = (try? JSON(parsing: line)).flatMap(AgentReply.init) else { throw Failure.silent }
        return reply
    }
}
