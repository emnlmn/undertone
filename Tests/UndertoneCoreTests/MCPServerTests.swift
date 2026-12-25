import Foundation
import Testing
@testable import UndertoneCore

@Suite struct MCPServerTests {
    static func server(_ limits: MCPServer.Limits = .init(), now: @escaping @Sendable () -> Double = { 0 }) -> MCPServer {
        let echo = MCPTool(name: "echo", title: "Echo", description: "Says it back.",
                           input: Schema.object(["text": Schema.string(min: 1, max: 10), "count": Schema.integer(min: 1, max: 3),
                                                 "kind": Schema.string(of: ["a", "b"]), "tags": Schema.array(Schema.string(max: 3), min: 1, max: 2),
                                                 "on": Schema.boolean(), "at": Schema.number(min: 0)], required: ["text"]),
                           output: Schema.object(["said": Schema.string()], required: ["said"]), readOnly: true) { arguments, call in
            ["said": .string((call.client ?? "") + (arguments["text"]?.string ?? ""))]
        }
        let slow = MCPTool(name: "slow", title: "Slow", description: "Waits.", input: Schema.object([:]), output: Schema.object([:]),
                           timeout: .milliseconds(200)) { _, _ in
            try await Task.sleep(for: .seconds(30))
            return [:]
        }
        let broken = MCPTool(name: "broken", title: "Broken", description: "Fails.", input: Schema.object([:]), output: Schema.object([:])) { _, _ in
            throw MCPToolError("It is not there.\u{202E}")
        }
        return MCPServer(info: .init(name: "undertone", title: "Undertone", version: "1.0", instructions: "Read."), tools: [echo, slow, broken],
                         limits: limits, now: now)
    }

    static let meta: JSON = ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:],
                             "io.modelcontextprotocol/clientInfo": ["name": "test", "version": "1"]]

    static func request(_ id: JSON, _ method: String, _ params: [String: JSON] = [:], modern: Bool = true) -> Data {
        var params = params
        if modern { params["_meta"] = meta }
        var out: [String: JSON] = ["jsonrpc": "2.0", "id": id, "method": .string(method)]
        if !params.isEmpty { out["params"] = .object(params) }
        return JSON.object(out).data
    }

    static func answer(_ server: MCPServer, _ line: Data) async throws -> JSON? {
        switch await server.receive(line) {
        case .none: return nil
        case .now(let data): return try JSON(parsing: data)
        case .later(let task): return try await task.value.map { try JSON(parsing: $0) }
        }
    }

    static func code(_ server: MCPServer, _ line: Data) async throws -> Int? { try await answer(server, line)?["error"]?["code"]?.int }
    static func code(_ server: MCPServer, _ line: String) async throws -> Int? { try await code(server, Data(line.utf8)) }

    @Test func discoverAndList() async throws {
        let server = Self.server()
        let discover = try #require(try await Self.answer(server, Self.request("d", "server/discover")))
        let result = try #require(discover["result"])
        #expect(discover["id"] == "d")
        #expect(result["resultType"] == "complete")
        #expect(result["supportedVersions"] == ["2026-07-28"])
        #expect(result["capabilities"] == ["tools": [:]])
        #expect(result["ttlMs"]?.int ?? -1 >= 0)
        #expect(result["cacheScope"] == "public")
        #expect(result["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"] == "undertone")

        let list = try #require(try await Self.answer(server, Self.request(2, "tools/list"))?["result"])
        #expect(list["tools"]?.list?.compactMap { $0["name"]?.string } == ["echo", "slow", "broken"])
        #expect(list["resultType"] == "complete")
        #expect(list["cacheScope"] == "public")
        #expect(list["tools"]?.list?.first?["annotations"] == ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false])
        #expect(try await Self.code(server, Self.request(3, "tools/list", ["cursor": "x"])) == -32602)
    }

    @Test func aCall() async throws {
        let server = Self.server()
        let result = try #require(try await Self.answer(server, Self.request(1, "tools/call", ["name": "echo", "arguments": ["text": "hi"]]))?["result"])
        #expect(result["structuredContent"] == ["said": "testhi"])
        #expect(result["content"]?.list?.first?["text"] == #"{"said":"testhi"}"#)
        #expect(result["isError"] == false)
        #expect(result["resultType"] == "complete")
        let failed = try #require(try await Self.answer(server, Self.request(2, "tools/call", ["name": "broken"]))?["result"])
        #expect(failed["isError"] == true)
        #expect(failed["content"]?.list?.first?["text"] == "It is not there.")
        let slow = try #require(try await Self.answer(server, Self.request(3, "tools/call", ["name": "slow"]))?["result"])
        #expect(slow["isError"] == true)
        #expect(slow["content"]?.list?.first?["text"]?.string?.contains("took too long") == true)
    }

    @Test func legacy() async throws {
        let server = Self.server()
        #expect(try await Self.code(server, Self.request(1, "tools/list", modern: false)) == -32602)
        #expect(try await Self.code(server, Self.request(1, "server/discover", modern: false)) == -32602)
        #expect(try await Self.answer(server, Self.request(2, "ping", modern: false))?["result"] == [:])

        for (asked, given) in [("2025-11-25", "2025-11-25"), ("2025-06-18", "2025-06-18"), ("2024-11-05", "2025-11-25"), ("2026-07-28", "2025-11-25")] {
            let result = try #require(try await Self.answer(server, Self.request(3, "initialize",
                ["protocolVersion": .string(asked), "capabilities": [:], "clientInfo": ["name": "old", "version": "1"]], modern: false))?["result"])
            #expect(result["protocolVersion"]?.string == given)
            #expect(result["capabilities"] == ["tools": [:]])
            #expect(result["serverInfo"]?["name"] == "undertone")
            #expect(result["resultType"] == nil)
        }
        #expect(try await Self.answer(server, Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
        let list = try #require(try await Self.answer(server, Self.request(4, "tools/list", modern: false))?["result"])
        #expect(list["tools"]?.list?.count == 3)
        #expect(list["resultType"] == nil && list["ttlMs"] == nil && list["_meta"] == nil)
        let call = try #require(try await Self.answer(server, Self.request(5, "tools/call", ["name": "echo", "arguments": ["text": "x"]], modern: false))?["result"])
        #expect(call["structuredContent"] == ["said": "oldx"])
        #expect(call["resultType"] == nil)
        #expect(try await Self.code(server, Self.request(6, "server/discover", modern: false)) == -32601)
        // Both eras in one process.
        #expect(try await Self.answer(server, Self.request(7, "server/discover"))?["result"] != nil)
        #expect(try await Self.code(server, Self.request(8, "initialize", [:], modern: false)) == -32602)
    }

    @Test func errors() async throws {
        let server = Self.server()
        #expect(try await Self.code(server, "{not json") == -32700)
        #expect(try await Self.code(server, "[]") == -32600)
        #expect(try await Self.code(server, "[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}]") == -32600)
        #expect(try await Self.code(server, "5") == -32600)
        #expect(try await Self.code(server, #"{"jsonrpc":"2.0"}"#) == -32600)
        for id in ["null", "1.5", "1.0", "true", "{}"] {
            let answer = try #require(try await Self.answer(server, Data(#"{"jsonrpc":"2.0","id":\#(id),"method":"ping"}"#.utf8)))
            #expect(answer["error"]?["code"] == -32600, "\(id)")
            #expect(answer["id"] == nil)
        }
        #expect(try await Self.code(server, #"{"jsonrpc":"1.0","id":1,"method":"ping"}"#) == -32600)
        #expect(try await Self.code(server, #"{"jsonrpc":"2.0","id":1,"method":"ping","params":[]}"#) == -32602)
        for method in ["ping", "logging/setLevel", "resources/list", "prompts/list", "subscriptions/listen", "initialize", "nothing"] {
            #expect(try await Self.code(server, Self.request(1, method)) == -32601, "\(method)")
        }
        #expect(try await Self.code(server, Self.request(1, "tools/call", ["name": "missing"])) == -32602)
        #expect(try await Self.code(server, Self.request(1, "tools/call")) == -32602)
        #expect(try await Self.code(server, Self.request(1, "tools/call", ["name": "echo", "arguments": []])) == -32602)
        // Missing or wrong _meta fields.
        for meta: JSON in [["io.modelcontextprotocol/protocolVersion": "2026-07-28"], ["io.modelcontextprotocol/protocolVersion": 1],
                           ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": 1]] {
            #expect(try await Self.code(server, Self.request(1, "tools/list", ["_meta": meta], modern: false)) == -32602)
        }
        let old = try #require(try await Self.answer(server, Self.request(1, "tools/list",
            ["_meta": ["io.modelcontextprotocol/protocolVersion": "2025-11-25", "io.modelcontextprotocol/clientCapabilities": [:]]], modern: false))?["error"])
        #expect(old["code"] == -32022)
        #expect(old["data"] == ["supported": ["2026-07-28"], "requested": "2025-11-25"])
        // Notifications never get an answer.
        for line in [#"{"jsonrpc":"2.0","method":"nothing"}"#, #"{"method":"tools/call"}"#, #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":5}"#,
                     #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":99}}"#] {
            #expect(try await Self.answer(server, Data(line.utf8)) == nil)
        }
    }

    @Test(arguments: [
        ([:], "text is required"), (["text": 1], "must be a string"), (["text": ""], "at least 1"), (["text": "elevenchars"], "at most 10"),
        (["text": "a", "count": 1.5], "whole number"), (["text": "a", "count": 4], "at most 3"), (["text": "a", "count": 0], "at least 1"),
        (["text": "a", "kind": "c"], "one of a, b"), (["text": "a", "tags": []], "at least 1"), (["text": "a", "tags": ["a", "b", "c"]], "at most 2"),
        (["text": "a", "tags": ["long"]], "tags[0]"), (["text": "a", "on": "yes"], "true or false"), (["text": "a", "at": -1], "at least 0"),
        (["text": "a", "path": "/etc"], "there is no path"),
    ] as [(JSON, String)]) func arguments(_ arguments: JSON, _ problem: String) async throws {
        let result = try #require(try await Self.answer(Self.server(), Self.request(1, "tools/call", ["name": "echo", "arguments": arguments]))?["result"])
        #expect(result["isError"] == true)
        #expect(result["content"]?.list?.first?["text"]?.string?.contains(problem) == true, "\(result)")
    }

    @Test func aCancelledCallGetsNothing() async throws {
        let server = Self.server()
        guard case .later(let task) = await server.receive(Self.request(1, "tools/call", ["name": "slow"])) else { Issue.record("not a call"); return }
        #expect(try await Self.code(server, Self.request(1, "tools/call", ["name": "slow"])) == -32600)
        _ = await server.receive(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#.utf8))
        #expect(await task.value == nil)
        // The id is free again.
        #expect(try await Self.answer(server, Self.request(1, "tools/call", ["name": "echo", "arguments": ["text": "a"]]))?["result"] != nil)
    }

    @Test func aFewAtOnceAndNotTooMany() async throws {
        var limits = MCPServer.Limits()
        limits.running = 1
        limits.waiting = 1
        let server = Self.server(limits)
        var tasks: [Task<Data?, Never>] = []
        for id in 1...2 {
            guard case .later(let task) = await server.receive(Self.request(.int(id), "tools/call", ["name": "slow"])) else { Issue.record("not a call"); return }
            tasks.append(task)
            try await Task.sleep(for: .milliseconds(20))
        }
        let third = try #require(try await Self.answer(server, Self.request(3, "tools/call", ["name": "slow"])))
        #expect(third["result"]?["content"]?.list?.first?["text"]?.string?.contains("at once") == true)
        for task in tasks { #expect(await task.value != nil) }

        limits = .init()
        limits.burst = 2
        let clock = Clock()
        let few = Self.server(limits) { clock.time }
        func said(_ id: Int) async throws -> Bool? {
            try await Self.answer(few, Self.request(.int(id), "tools/call", ["name": "echo", "arguments": ["text": "a"]]))?["result"]?["isError"]?.bool
        }
        #expect(try await said(1) == false)
        #expect(try await said(2) == false)
        #expect(try await said(3) == true)
        clock.time = 0.05
        #expect(try await said(4) == false)
    }

    final class Clock: @unchecked Sendable { var time = 0.0 }

    @Test func outputIsCleaned() {
        #expect(Cleaned.text("a\u{0}b\r\n\tc\u{202E}d\u{2066}e\u{E0041}f\u{85}é👍") == "ab\n\tcdefé👍")
        #expect(Cleaned.json(["k\u{1}": ["v\u{2069}"]]) == ["k": ["v"]])
        #expect(Cleaned.line("  Claude \n\t Code \u{202E}", limit: 8) == "Claude C")
    }

    @Test func numbersAreToldApart() throws {
        #expect(try JSON(parsing: Data("[1,1.0,true,0,false,1e3]".utf8)) == [1, 1.0, true, 0, false, 1000.0])
        #expect(throws: JSON.Malformed.self) { try JSON(parsing: Data((String(repeating: "[", count: 100) + String(repeating: "]", count: 100)).utf8)) }
        #expect(throws: (any Error).self) { try JSON(parsing: Data([0x22, 0xFF, 0x22])) }
    }

    @Test func linesAreCut() {
        var lines = LineSplitter(limit: 5)
        #expect(lines.push(Data("ab".utf8)) == [])
        #expect(lines.push(Data("c\nde\nfghij".utf8)) == [.line(Data("abc".utf8)), .line(Data("de".utf8))])
        #expect(lines.push(Data("klmno".utf8)) == [.tooLong])
        #expect(lines.push(Data("pqrstuvwxyz".utf8)) == [])
        #expect(lines.push(Data("z\nok\nlast".utf8)) == [.line(Data("ok".utf8))])
        #expect(lines.finish() == .line(Data("last".utf8)))
    }

    @Test func overAPairOfPipes() async throws {
        let input = Pipe(), output = Pipe(), server = Self.server()
        let reading = input.fileHandleForReading.fileDescriptor, writing = output.fileHandleForWriting.fileDescriptor
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            MCPStdio.run(server, input: reading, output: writing) {}
            try? output.fileHandleForWriting.close()
            done.signal()
        }
        let send = input.fileHandleForWriting
        var sent = Data()
        sent.append(Self.request(1, "server/discover"))
        sent.append(Data("\n\r\n".utf8))
        sent.append(Data(repeating: 0x61, count: MCPStdio.longest + 10))
        sent.append(0x0A)
        sent.append(Self.request(2, "tools/call", ["name": "echo", "arguments": ["text": "a\nb"]]))
        // No line break after the last: it is read at the end.
        let data = sent
        DispatchQueue.global().async {
            try? send.write(contentsOf: data)
            try? send.close()
        }
        let all = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: output.fileHandleForReading.readDataToEndOfFile()) }
        }
        let answers = try all.split(separator: 0x0A).map { try JSON(parsing: Data($0)) }
        #expect(answers.count == 3)
        #expect(answers.compactMap { $0["id"]?.int }.sorted() == [1, 2])
        #expect(answers.contains { $0["error"]?["code"] == -32600 && $0["id"] == nil })
        #expect(answers.first { $0["id"] == 2 }?["result"]?["structuredContent"] == ["said": "testa\nb"])
    }
}
