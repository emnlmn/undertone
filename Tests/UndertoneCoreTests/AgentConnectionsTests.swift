import Foundation
import Testing
@testable import UndertoneCore

@Suite struct AgentConnectionsTests {
    static let program = "/Applications/Undertone.app/Contents/MacOS/Undertone"
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("ut-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("bin"), withIntermediateDirectories: true)
    }

    func connections(_ program: String = program, run: @escaping @Sendable (URL, [String]) -> Bool = { _, _ in false }) -> AgentConnections {
        AgentConnections(home: home, program: program, applications: [home.appendingPathComponent("Apps")], folders: [home.appendingPathComponent("bin")], run: run)
    }

    func agent(_ name: String) -> Agent { Agent.all.first { $0.name == name }! }

    func put(_ text: String, _ path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: false, encoding: .utf8)
    }

    func read(_ path: String) throws -> String { try String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }

    static let entry: ConfigValue = .object([("command", .text("/U")), ("args", .list(["--mcp"]))])

    // MARK: The text of a JSON file

    @Test func addsAfterTheOthersAndTouchesNothingElse() throws {
        let before = """
        {
            // mine
            "z": 1.0, "a": [1, 2],
            "mcpServers": {
                "other": { "command": "x", "env": { "KEY": "a}\\"b" } } // keep me here
            },
            "last": 12345678901234567890
        }

        """
        let after = try JSONText.setting(["mcpServers", "undertone"], to: Self.entry, in: before)
        #expect(after == """
        {
            // mine
            "z": 1.0, "a": [1, 2],
            "mcpServers": {
                "other": { "command": "x", "env": { "KEY": "a}\\"b" } }, // keep me here
                "undertone": {
                    "command": "/U",
                    "args": ["--mcp"]
                }
            },
            "last": 12345678901234567890
        }

        """)
        #expect(try JSONText.removing(["mcpServers", "undertone"], from: after) == before)
    }

    @Test(arguments: [
        "", "\n", "{}", "{}\n", "{\n}\n", "{ }", "{\"a\":1}", "{\"mcpServers\":{}}", "{\"mcpServers\":{\"a\":{}}}", "{\"mcpServers\": {\"a\": {}, }, }",
        "{\n\t\"mcpServers\": {\n\t\t\"a\": {},\n\t},\n}\n", "{\r\n  \"a\": 1\r\n}\r\n", "{\n  \"mcpServers\": { /* none yet */ }\n}", "\u{FEFF}{\n  \"a\": true\n}",
        "// first\n{\n  \"a\": \"\\u007d // no\" /* x */ , // y\n  \"b\": null // z\n}\n// end\n", "{\"mcpServers\":{\"undertone\":{\"command\":\"old\"},\"b\":1}}",
        "{\n  \"mcpServers\": {\n    \"undertone\": 3,\n    // about b\n    \"b\": 1\n  }\n}",
    ])
    func addsInEveryShapeOfFile(_ text: String) throws {
        let path = ["mcpServers", "undertone"]
        // The BOM is not everywhere accepted by the reader: refused is fine, broken is not.
        guard var expected = try? JSONText.read(text) else { return }
        let after = try JSONText.setting(path, to: Self.entry, in: text)
        #expect(JSONText.value(path + ["command"], in: try JSONText.read(after)) as? String == "/U")
        #expect(try JSONText.setting(path, to: Self.entry, in: after) == after)
        let gone = try JSONText.removing(path, from: after)
        var servers = expected["mcpServers"] as? [String: Any] ?? [:]
        servers["undertone"] = nil
        expected["mcpServers"] = servers
        #expect((try JSONText.read(gone) as NSDictionary).isEqual(to: expected))
        for comment in ["// first", "// y", "// z", "// end", "/* x */", "/* none yet */", "// about b"] where text.contains(comment) { #expect(gone.contains(comment)) }
        #expect(!text.contains("\r\n") || !after.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    @Test(arguments: [
        "{ \"mcpServers\": { \"a\": { \"b\": [1] } } }\n", "{\"mcpServers\":{\"a\":1}}", "{\"mcpServers\": {\"a\": 1, \"b\": 2 }, \"c\": 3}", "{\n  \"mcpServers\": {}\n}\n",
        "{\n  \"mcpServers\": {\n    \"a\": 1, // one\n  },\n}\n", "{\r\n\t\"mcpServers\": {\r\n\t\t\"a\": 1\r\n\t}\r\n}",
    ])
    func givesTheFileBackAsItWas(_ text: String) throws {
        let path = ["mcpServers", "undertone"]
        #expect(try JSONText.removing(path, from: try JSONText.setting(path, to: Self.entry, in: text)) == text)
    }

    @Test(arguments: ["{", "[]", "{\"a\" 1}", "{\"mcpServers\": []}", "{\"mcpServers\": null}", "nonsense", "{\"a\": 1} {\"b\": 2}", "{\"a\": /* }"])
    func refusesWhatItCannotRead(_ text: String) {
        #expect(throws: (any Error).self) { try JSONText.setting(["mcpServers", "undertone"], to: Self.entry, in: text) }
    }

    // MARK: The text of Codex's file

    @Test func codexKeepsItsCommentsAndGetsItsFileBack() throws {
        let before = "# mine\nmodel = \"x\" # beside\nnotes = \"\"\"\n[mcp_servers.undertone]\n\"\"\"\n\n[mcp_servers.a]\nargs = [\n  \"[b]\", # one\n]\n"
        let after = try CodexText.setting("/a \"b\"\\c", in: before)
        #expect(after == before + "\n[mcp_servers.undertone]\ncommand = \"/a \\\"b\\\"\\\\c\"\nargs = [\"--mcp\"]\n")
        #expect(try CodexText.entry(in: after) == .init(command: "/a \"b\"\\c", args: "[\"--mcp\"]"))
        #expect(try CodexText.entry(in: before) == nil)
        #expect(try CodexText.removing(from: after) == before)
    }

    @Test func codexTakesAwayWhatItAddedToTheTable() throws {
        let text = "[mcp_servers.\"undertone\"]\ncommand = '/U'\nenabled = false\n[mcp_servers.undertone.tools.list_notes]\napproval_mode = \"approve\"\n\n# about b\n[b]\nc = 1\n"
        #expect(try CodexText.entry(in: text) == .init(command: "/U", off: true))
        #expect(try CodexText.removing(from: text) == "\n# about b\n[b]\nc = 1\n")
    }

    @Test(arguments: ["mcp_servers = { a = { command = \"b\" } }", "[mcp_servers]\nundertone = { command = \"b\" }", "mcp_servers.undertone.command = \"b\"", "a = \"b", "a = [1,"])
    func codexRefusesWhatItCannotChange(_ text: String) {
        #expect(throws: (any Error).self) { try CodexText.setting("/U", in: text) }
    }

    // MARK: The agents

    @Test func findsAnAgentByItsAppItsCommandOrItsFile() throws {
        #expect(connections().found().isEmpty)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Apps/Cursor.app"), withIntermediateDirectories: true)
        try put("#!/bin/sh\n", "bin/gemini")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent("bin/gemini").path)
        try put("{}", ".kiro/settings/mcp.json")
        // Without its command there is no way to change it.
        try put("{}", ".claude.json")
        let found = connections().found()
        #expect(found.map(\.agent.name) == ["Cursor", "Gemini CLI", "Kiro"])
        #expect(found[0].app?.lastPathComponent == "Cursor.app" && found[1].app == nil)
        #expect(found.allSatisfy { $0.state == .off })
    }

    @Test(arguments: Agent.all.filter { $0.form != .claudeCode }.map(\.name))
    func connectsAndDisconnects(_ name: String) throws {
        let all = connections(), agent = agent(name)
        try all.connect(agent)
        #expect(all.state(agent) == .connected)
        #expect(connections("/elsewhere/Undertone").state(agent) == .stale)
        let file = home.appendingPathComponent(agent.files[0])
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        try connections("/elsewhere/Undertone").connect(agent)
        #expect(all.state(agent) == .stale)
        try all.disconnect(agent)
        #expect(all.state(agent) == .off)
    }

    @Test func leavesABrokenFileAlone() throws {
        try put("{ \"mcpServers\": ", ".cursor/mcp.json")
        let all = connections()
        #expect(all.state(agent("Cursor")) == .unreadable)
        #expect(throws: AgentConnections.Failure.unreadable("~/.cursor/mcp.json")) { try all.connect(agent("Cursor")) }
        #expect(try read(".cursor/mcp.json") == "{ \"mcpServers\": ")
    }

    @Test func writesThroughALinkAndKeepsWhoCanRead() throws {
        try put("{}\n", "dotfiles/cursor.json")
        let real = home.appendingPathComponent("dotfiles/cursor.json"), link = home.appendingPathComponent(".cursor/mcp.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try connections().connect(agent("Cursor"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(try read("dotfiles/cursor.json").contains("undertone"))
        #expect(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o640)
    }

    @Test func openCodeGoesWhereItsFileKeepsTheServers() throws {
        let file = ".config/opencode/opencode.jsonc"
        try put("{ \"mcp\": { \"servers\": { \"a\": { \"type\": \"local\", \"command\": [\"b\"] } } } }", file)
        try connections().connect(agent("OpenCode"))
        #expect(JSONText.value(["mcp", "servers", "undertone", "command"], in: try JSONText.read(try read(file))) as? [String] == [Self.program, "--mcp"])
        try put("{ \"mcp\": { \"a\": { \"type\": \"local\", \"command\": [\"b\"] } } }", file)
        try connections().connect(agent("OpenCode"))
        #expect(JSONText.value(["mcp", "undertone", "type"], in: try JSONText.read(try read(file))) as? String == "local")
    }

    @Test func anEntryTurnedOffIsNotConnected() throws {
        try put("{\"mcpServers\":{\"undertone\":{\"command\":\"\(Self.program)\",\"args\":[\"--mcp\"],\"disabled\":true}}}", ".cursor/mcp.json")
        #expect(connections().state(agent("Cursor")) == .stale)
        try connections().connect(agent("Cursor"))
        #expect(connections().state(agent("Cursor")) == .connected)
    }

    @Test func claudeCodeIsAskedThroughItsCommand() throws {
        try put("#!/bin/sh\n", "bin/claude")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent("bin/claude").path)
        try put("{\"mcpServers\":{\"undertone\":{\"command\":\"/old\",\"args\":[\"--mcp\"]}}}", ".claude.json")
        let file = home.appendingPathComponent(".claude.json")
        let claude = connections { command, words in
            guard command.lastPathComponent == "claude", let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
            let path = ["mcpServers", "undertone"]
            let after = words[1] == "remove"
                ? try? JSONText.removing(path, from: text)
                : text.contains("undertone") ? nil : try? JSONText.setting(path, to: .object([("command", .text(words[6])), ("args", .list([words[7]]))]), in: text)
            return (try? after?.write(to: file, atomically: true, encoding: .utf8)) != nil
        }
        #expect(claude.state(agent("Claude Code")) == .stale)
        try claude.connect(agent("Claude Code"))
        #expect(claude.state(agent("Claude Code")) == .connected)
        try claude.disconnect(agent("Claude Code"))
        #expect(claude.state(agent("Claude Code")) == .off)
        #expect(throws: AgentConnections.Failure.refused) { try connections().connect(agent("Claude Code")) }
    }

    @Test(arguments: ["/Volumes/Undertone/Undertone.app/Contents/MacOS/Undertone", "/private/var/folders/x/AppTranslocation/1/d/Undertone.app/Contents/MacOS/Undertone"])
    func anAppNotYetInPlaceIsNotWritten(_ program: String) {
        #expect(throws: AgentConnections.Failure.notInstalled) { try connections(program).connect(agent("Cursor")) }
        #expect(connections().found().isEmpty)
    }
}
