import Foundation

/// A tool an agent can call: what it says of itself, and what it does. Its arguments have been checked against `input` when `run`
/// gets them.
public struct MCPTool: Sendable {
    public var name: String
    public var title: String
    public var description: String
    public var input: JSON
    public var output: JSON
    public var readOnly: Bool
    public var destructive: Bool
    public var idempotent: Bool
    public var timeout: Duration
    public var run: @Sendable ([String: JSON], MCPCall) async throws -> JSON

    public init(name: String, title: String, description: String, input: JSON, output: JSON, readOnly: Bool = false, destructive: Bool = false,
                idempotent: Bool = false, timeout: Duration = .seconds(10), run: @escaping @Sendable ([String: JSON], MCPCall) async throws -> JSON) {
        self.name = name
        self.title = title
        self.description = description
        self.input = input
        self.output = output
        self.readOnly = readOnly
        self.destructive = destructive
        self.idempotent = idempotent
        self.timeout = timeout
        self.run = run
    }

    var listed: JSON {
        ["name": .string(name), "title": .string(title), "description": .string(description), "inputSchema": input, "outputSchema": output,
         // Nothing here reaches beyond this Mac.
         "annotations": ["readOnlyHint": .bool(readOnly), "destructiveHint": .bool(destructive), "idempotentHint": .bool(idempotent), "openWorldHint": false]]
    }
}

public struct MCPCall: Sendable {
    /// What the client calls itself: for showing, never for deciding.
    public var client: String?

    public init(client: String? = nil) { self.client = client }
}

/// A tool that could not do what was asked: the sentence tells the model why, so it can try something else.
public struct MCPToolError: Error, Sendable, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// The MCP protocol: one message in, at most one out. Revision 2026-07-28, where each request says by itself which version and client
/// it is from, and 2025-11-25 and 2025-06-18 for the clients that still open with `initialize`. Nothing else is kept from one request to
/// the next. It knows nothing of stdio or of notes.
public actor MCPServer {
    public static let version = "2026-07-28"
    static let legacy = ["2025-11-25", "2025-06-18"]

    public struct Info: Sendable {
        public var name, title, version, instructions: String

        public init(name: String, title: String, version: String, instructions: String) {
            self.name = name
            self.title = title
            self.version = version
            self.instructions = instructions
        }
    }

    public struct Limits: Sendable {
        /// Calls running at once, and those that may wait for their turn.
        public var running = 8
        public var waiting = 64
        /// Calls in one go, and how many more each second allows.
        public var burst = 40.0
        public var perSecond = 20.0

        public init() {}
    }

    public enum Reply: Sendable {
        case none
        case now(Data)
        /// A tool at work: nil when it was cancelled, and then nothing is to be sent.
        case later(Task<Data?, Never>)
    }

    /// A tool's name, how its call ended and how long it took: nothing of what was asked or said.
    public typealias Record = @Sendable (_ tool: String, _ outcome: String, _ seconds: Double) -> Void

    private let info: Info
    private let tools: [MCPTool]
    private let limits: Limits
    private let now: @Sendable () -> Double
    private let record: Record

    /// Set by `initialize`: from then on a request without its own version is a legacy one.
    private var initialized = false
    private var legacyClient: String?
    private var calls: [JSON: (number: Int, task: Task<Data?, Never>)] = [:]
    private var count = 0
    private var running = 0
    private var turns: [(number: Int, turn: CheckedContinuation<Bool, Never>)] = []
    private var tokens: Double
    private var filled: Double

    public init(info: Info, tools: [MCPTool], limits: Limits = Limits(), now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime },
                record: @escaping Record = { _, _, _ in }) {
        self.info = info
        self.tools = tools
        self.limits = limits
        self.now = now
        self.record = record
        tokens = limits.burst
        filled = now()
    }

    // MARK: Messages

    public func receive(_ line: Data) -> Reply {
        let message: JSON
        do { message = try JSON(parsing: line) } catch { return Self.error(nil, -32700, "Parse error: the line is not JSON.") }
        guard let fields = message.fields else { return Self.error(nil, -32600, "Invalid request: one JSON object a line, no batches.") }
        let method = fields["method"]?.string
        // A notification is never answered, whatever is in it.
        if let method, fields["id"] == nil {
            if method == "notifications/cancelled", fields["jsonrpc"] == "2.0", let id = fields["params"]?["requestId"], let call = calls.removeValue(forKey: id) {
                call.task.cancel()
            }
            return .none
        }
        var id: JSON?
        switch fields["id"] {
        case .string?, .int?: id = fields["id"]
        default: break
        }
        guard let method, let id, fields["jsonrpc"] == "2.0" else {
            // A response of the client's is not answered with its own id, which would read as ours to its request.
            return Self.error(method == nil ? nil : id, -32600, "Invalid request: it needs jsonrpc 2.0, a method, and a string or integer id.")
        }
        guard calls[id] == nil else { return Self.error(id, -32600, "Invalid request: this id is already in use.") }
        let params: [String: JSON]
        switch fields["params"] {
        case nil: params = [:]
        case .object(let object)?: params = object
        default: return Self.error(id, -32602, "Invalid params: params must be an object.")
        }

        let meta = params["_meta"]
        if let version = meta?["io.modelcontextprotocol/protocolVersion"] {
            guard let version = version.string else { return Self.error(id, -32602, "Invalid params: _meta io.modelcontextprotocol/protocolVersion must be a string.") }
            guard meta?["io.modelcontextprotocol/clientCapabilities"]?.fields != nil else {
                return Self.error(id, -32602, "Invalid params: _meta io.modelcontextprotocol/clientCapabilities is required, an object.")
            }
            guard version == Self.version else {
                return Self.error(id, -32022, "Unsupported protocol version", data: ["supported": [.string(Self.version)], "requested": .string(Cleaned.line(version, limit: 64))])
            }
            let client = meta?["io.modelcontextprotocol/clientInfo"]
            return modern(method, id, params, client: client?["title"]?.string ?? client?["name"]?.string)
        }
        if method == "initialize" { return initialize(id, params) }
        if method == "ping" { return Self.result(id, [:]) }
        guard initialized else {
            return Self.error(id, -32602, "Invalid params: every request needs _meta with io.modelcontextprotocol/protocolVersion and "
                + "io.modelcontextprotocol/clientCapabilities (or open with initialize).")
        }
        switch method {
        case "tools/list": return list(id, params, modern: false)
        case "tools/call": return call(id, params, client: legacyClient, modern: false)
        default: return Self.error(id, -32601, "Method not found")
        }
    }

    private func modern(_ method: String, _ id: JSON, _ params: [String: JSON], client: String?) -> Reply {
        switch method {
        case "server/discover":
            return Self.result(id, cached(complete([
                "supportedVersions": [.string(Self.version)], "capabilities": ["tools": [:]], "instructions": .string(info.instructions),
            ])))
        case "tools/list": return list(id, params, modern: true)
        case "tools/call": return call(id, params, client: client, modern: true)
        default: return Self.error(id, -32601, "Method not found")
        }
    }

    private func initialize(_ id: JSON, _ params: [String: JSON]) -> Reply {
        guard let asked = params["protocolVersion"]?.string else { return Self.error(id, -32602, "Invalid params: protocolVersion is required.") }
        initialized = true
        legacyClient = params["clientInfo"]?["title"]?.string ?? params["clientInfo"]?["name"]?.string
        return Self.result(id, [
            "protocolVersion": .string(Self.legacy.contains(asked) ? asked : Self.legacy[0]), "capabilities": ["tools": [:]],
            "serverInfo": server, "instructions": .string(info.instructions),
        ])
    }

    private var server: JSON { ["name": .string(info.name), "title": .string(info.title), "version": .string(info.version)] }

    /// What every result of the current revision carries.
    private func complete(_ result: [String: JSON]) -> [String: JSON] {
        result.merging(["resultType": "complete", "_meta": ["io.modelcontextprotocol/serverInfo": server]]) { a, _ in a }
    }

    /// The list is the same for everyone and for as long as this program is.
    private func cached(_ result: [String: JSON]) -> [String: JSON] {
        result.merging(["ttlMs": 3_600_000, "cacheScope": "public"]) { a, _ in a }
    }

    private func list(_ id: JSON, _ params: [String: JSON], modern: Bool) -> Reply {
        // There is one page: no cursor was ever given.
        guard params["cursor"] == nil else { return Self.error(id, -32602, "Invalid params: unknown cursor.") }
        let result: [String: JSON] = ["tools": .array(tools.map(\.listed))]
        return Self.result(id, modern ? cached(complete(result)) : result)
    }

    // MARK: Calls

    private func call(_ id: JSON, _ params: [String: JSON], client: String?, modern: Bool) -> Reply {
        guard let name = params["name"]?.string else { return Self.error(id, -32602, "Invalid params: name is required.") }
        guard let tool = tools.first(where: { $0.name == name }) else { return Self.error(id, -32602, "Unknown tool: \(Cleaned.line(name, limit: 64))") }
        let arguments: [String: JSON]
        switch params["arguments"] {
        case nil: arguments = [:]
        case .object(let object)?: arguments = object
        default: return Self.error(id, -32602, "Invalid params: arguments must be an object.")
        }
        let refused: String? = if !spend() {
            "Too many calls in a short time: wait a few seconds, then try again."
        } else if running >= limits.running, turns.count >= limits.waiting {
            "Too many calls at once: wait for some to finish, then try again."
        } else {
            Schema.problem(.object(arguments), tool.input)
        }
        if let refused {
            record(tool.name, "refused", 0)
            return .now(Self.answer(id, failed: refused, modern: modern ? complete([:]) : [:]))
        }
        count += 1
        let number = count, extra = modern ? complete([:]) : [:], call = MCPCall(client: client)
        let task = Task<Data?, Never> {
            guard await self.turn(number) else { return nil }
            let began = self.now()
            let outcome = await self.run(tool, arguments, call)
            guard self.calls[id]?.number == number else {
                self.record(tool.name, "cancelled", self.now() - began)
                return nil
            }
            self.calls[id] = nil
            switch outcome {
            case .success(let value):
                self.record(tool.name, "done", self.now() - began)
                return Self.answer(id, value, modern: extra)
            case .failure(let error):
                self.record(tool.name, "failed", self.now() - began)
                return Self.answer(id, failed: error.message, modern: extra)
            }
        }
        calls[id] = (number, task)
        return .later(task)
    }

    private func spend() -> Bool {
        let time = now()
        tokens = min(limits.burst, tokens + max(0, time - filled) * limits.perSecond)
        filled = time
        guard tokens >= 1 else { return false }
        tokens -= 1
        return true
    }

    /// Waits for one of the places of the calls that run; false when cancelled meanwhile.
    private func turn(_ number: Int) async -> Bool {
        guard !Task.isCancelled else { return false }
        if running < limits.running {
            running += 1
            return true
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { turns.append((number, $0)) }
        } onCancel: {
            Task { await self.abandon(number) }
        }
    }

    private func abandon(_ number: Int) {
        guard let index = turns.firstIndex(where: { $0.number == number }) else { return }
        turns.remove(at: index).turn.resume(returning: false)
    }

    private func leave() {
        if turns.isEmpty { running -= 1 } else { turns.removeFirst().turn.resume(returning: true) }
    }

    /// The tool, off this actor, answered in its time or not at all. Its place is free only when it has really ended.
    private func run(_ tool: MCPTool, _ arguments: [String: JSON], _ call: MCPCall) async -> Result<JSON, MCPToolError> {
        let work = Task.detached { () -> Result<JSON, MCPToolError> in
            do { return .success(try await tool.run(arguments, call)) }
            catch let error as MCPToolError { return .failure(error) }
            catch { return .failure(MCPToolError("\(tool.name) failed: \(error.localizedDescription)")) }
        }
        Task {
            _ = await work.value
            self.leave()
        }
        let first = First()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                first.wait(done)
                let clock = Task {
                    try await Task.sleep(for: tool.timeout)
                    work.cancel()
                    first.answer(.failure(MCPToolError("\(tool.name) took too long. What it was doing may still happen: look before trying again.")))
                }
                Task {
                    first.answer(await work.value)
                    clock.cancel()
                }
            }
        } onCancel: {
            work.cancel()
        }
    }

    /// Whoever answers first is the one heard.
    private final class First: @unchecked Sendable {
        private let lock = NSLock()
        private var done: CheckedContinuation<Result<JSON, MCPToolError>, Never>?

        func wait(_ continuation: CheckedContinuation<Result<JSON, MCPToolError>, Never>) { lock.withLock { done = continuation } }

        func answer(_ result: Result<JSON, MCPToolError>) {
            lock.withLock { defer { done = nil }; return done }?.resume(returning: result)
        }
    }

    // MARK: Answers

    private static func message(_ id: JSON?, _ key: String, _ value: JSON) -> Data {
        var out: [String: JSON] = ["jsonrpc": "2.0", key: value]
        out["id"] = id
        return JSON.object(out).data
    }

    private static func result(_ id: JSON, _ result: [String: JSON]) -> Reply { .now(message(id, "result", .object(result))) }

    static func error(_ id: JSON?, _ code: Int, _ text: String, data: JSON? = nil) -> Reply {
        var error: [String: JSON] = ["code": .int(code), "message": .string(text)]
        error["data"] = data
        return .now(message(id, "error", .object(error)))
    }

    private static func answer(_ id: JSON, _ value: JSON, modern: [String: JSON]) -> Data {
        let value = Cleaned.json(value)
        let result: [String: JSON] = ["content": [["type": "text", "text": .string(value.text)]], "structuredContent": value, "isError": false]
        return message(id, "result", .object(result.merging(modern) { a, _ in a }))
    }

    private static func answer(_ id: JSON, failed: String, modern: [String: JSON]) -> Data {
        let result: [String: JSON] = ["content": [["type": "text", "text": .string(Cleaned.text(failed))]], "isError": true]
        return message(id, "result", .object(result.merging(modern) { a, _ in a }))
    }
}
