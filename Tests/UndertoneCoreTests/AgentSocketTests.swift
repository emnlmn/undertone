import Foundation
import Testing
@testable import UndertoneCore

@Suite struct AgentSocketTests {
    static func path() -> String { "/tmp/ut-\(UUID().uuidString.prefix(8)).sock" }

    static func server(_ path: String, idle: Double = 60) throws -> AgentServer {
        try AgentServer(path: path, idle: idle) { request in
            if case .stop(let recording) = request { return .refused("no \(recording)", later: true) }
            return .done(["got": .string("\(request)")])
        }
    }

    /// A line as it is, and the line that comes back.
    static func raw(_ path: String, _ line: Data) -> String {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        let done = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard done == 0 else { return "" }
        _ = writeAll(descriptor, line)
        var out = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while !out.contains(0x0A) {
            let count = read(descriptor, &buffer, buffer.count)
            guard count > 0 else { break }
            out.append(contentsOf: buffer[0..<count])
        }
        return String(decoding: out, as: UTF8.self)
    }

    @Test func requestsAndReplies() async throws {
        let path = Self.path(), server = try Self.server(path)
        defer { server.stop() }
        var info = stat()
        #expect(lstat(path, &info) == 0 && info.st_mode & 0o777 == 0o600)
        let client = AgentClient(path: path)
        #expect(client.reachable)
        let requests: [AgentRequest] = [.status, .open(id: "a"), .start(title: "T", client: nil), .edit(id: "a", .summary("s")),
                                        .edit(id: "a", .title("t")), .edit(id: "a", .tags(["x"]))]
        for request in requests {
            #expect(try await client.ask(request, timeout: 5) == .done(["got": .string("\(request)")]))
        }
        #expect(try await client.ask(.stop(recording: "r"), timeout: 5) == .refused("no r", later: true))
    }

    @Test func whatIsNotAMessage() throws {
        let path = Self.path(), server = try Self.server(path)
        defer { server.stop() }
        #expect(Self.raw(path, Data("{\"v\":2,\"do\":\"status\"}\n".utf8)).contains("restart"))
        #expect(Self.raw(path, Data("nonsense\n".utf8)).contains("Not a message"))
        #expect(Self.raw(path, Data("{\"v\":1,\"do\":\"delete\"}\n".utf8)).contains("does not know"))
        var long = Data(repeating: 0x61, count: AgentSocket.largest + 1)
        long.append(0x0A)
        let answer = Self.raw(path, long)
        // The server may close before all of it is sent, and then the answer is lost.
        #expect(answer.isEmpty || answer.contains("too long"))
        #expect(Self.raw(path, Data("{\"v\":1,\"do\":\"status\"}\n".utf8)).contains("\"ok\":true"))
    }

    @Test func aSocketLeftBehindIsReplacedAndNothingElse() async throws {
        let path = Self.path()
        // Bound and closed: what a crash leaves.
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(descriptor)
        await #expect(throws: AgentClient.Failure.closed) { try await AgentClient(path: path).ask(.status, timeout: 1) }
        let server = try Self.server(path)
        #expect(AgentClient(path: path).reachable)
        #expect(throws: AgentServer.Failure.taken) { try Self.server(path) }
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
        try Data("mine".utf8).write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(throws: AgentServer.Failure.occupied) { try Self.server(path) }
        #expect(throws: AgentServer.Failure.pathTooLong) { try Self.server("/tmp/" + String(repeating: "a", count: 200)) }
        #expect(!AgentClient(path: "/tmp/" + String(repeating: "a", count: 200)).reachable)
    }

    @Test func idleAndManyConnections() async throws {
        let path = Self.path(), server = try Self.server(path, idle: 0.2)
        defer { server.stop() }
        let began = Date()
        // Nothing sent: closed after the idle time.
        #expect(Self.raw(path, Data()).isEmpty)
        #expect(Date().timeIntervalSince(began) < 5)
        #expect(try await AgentClient(path: path).ask(.status, timeout: 5) != .refused(""))
    }

    @Test func wherePath() {
        let support = URL(fileURLWithPath: "/S/Undertone", isDirectory: true)
        #expect(AgentSocket.path(support: support, otherNotes: nil) == "/S/Undertone/agent.sock")
        #expect(AgentSocket.path(support: support, otherNotes: URL(fileURLWithPath: "/x/notes", isDirectory: true)) == "/x/notes.sock")
    }
}
