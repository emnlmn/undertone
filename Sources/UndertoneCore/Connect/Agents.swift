import Foundation

/// An AI agent that takes MCP servers, and where it keeps them for every project of the owner's.
public struct Agent: Sendable, Identifiable, Equatable {
    enum Form: Sendable { case plain, copilot, openCode, codex, claudeCode }

    public let name: String
    /// Its app in Applications and its command: either one says it is on this Mac, and so does its file.
    let apps: [String]
    let commands: [String]
    /// From the home folder; the first that exists, or the first of all to make.
    let files: [String]
    let form: Form
    /// The member that holds the servers.
    let servers: String

    public var id: String { name }
    public static func == (a: Agent, b: Agent) -> Bool { a.name == b.name }

    private init(_ name: String, apps: [String] = [], commands: [String] = [], files: [String], form: Form = .plain, servers: String = "mcpServers") {
        self.name = name
        self.apps = apps
        self.commands = commands
        self.files = files
        self.form = form
        self.servers = servers
    }

    /// Each as its own documentation says.
    public static let all: [Agent] = [
        Agent("Claude Code", commands: ["claude"], files: [".claude.json"], form: .claudeCode),
        Agent("Claude", apps: ["Claude"], files: ["Library/Application Support/Claude/claude_desktop_config.json"]),
        // The ChatGPT app, the command and the editor extension share one file.
        Agent("Codex", apps: ["Codex", "ChatGPT"], commands: ["codex"], files: [".codex/config.toml"], form: .codex),
        Agent("Cursor", apps: ["Cursor"], commands: ["cursor-agent"], files: [".cursor/mcp.json"]),
        Agent("Devin", apps: ["Devin"], commands: ["devin"], files: [".config/devin/mcp_config.json"]),
        Agent("Antigravity", apps: ["Antigravity", "Antigravity IDE"], commands: ["agy"], files: [".gemini/config/mcp_config.json"]),
        Agent("OpenCode", apps: ["OpenCode"], commands: ["opencode"], files: [".config/opencode/opencode.json", ".config/opencode/opencode.jsonc"],
              form: .openCode, servers: "mcp"),
        // Copilot in VS Code and in the terminal.
        Agent("GitHub Copilot", apps: ["Visual Studio Code"], commands: ["copilot"], files: [".copilot/mcp-config.json"], form: .copilot),
        Agent("Gemini CLI", commands: ["gemini"], files: [".gemini/settings.json"]),
        Agent("Kimi Code", commands: ["kimi"], files: [".kimi/mcp.json"]),
        Agent("Zed", apps: ["Zed"], commands: ["zed"], files: [".config/zed/settings.json"], servers: "context_servers"),
        Agent("Kiro", apps: ["Kiro"], commands: ["kiro-cli"], files: [".kiro/settings/mcp.json"]),
        Agent("Droid", commands: ["droid"], files: [".factory/mcp.json"]),
    ]
}

/// Finds the agents on this Mac and adds Undertone to the one the owner picks, or takes it away. Of an agent's settings only
/// Undertone's own entry is ever written; a file that cannot be read is left alone.
public struct AgentConnections: Sendable {
    public enum State: Sendable, Equatable {
        case off, connected
        /// The entry is there but starts another copy of Undertone, or is turned off.
        case stale
        case unreadable
    }

    public struct Found: Sendable, Identifiable, Equatable {
        public let agent: Agent
        /// Its app, when it has one here.
        public let app: URL?
        public var state: State
        public var id: String { agent.id }
    }

    public enum Failure: Error, Equatable {
        /// The file, as the owner would write it.
        case unreadable(String)
        case refused
        /// Undertone runs from a disk image or from where macOS keeps an app just downloaded: the path would be gone tomorrow.
        case notInstalled
    }

    let home: URL
    let applications: [URL]
    let folders: [URL]
    /// This app's executable, which the agent starts with `--mcp`.
    let program: String
    /// Runs a command to its end, and says whether it went well.
    let run: @Sendable (URL, [String]) -> Bool

    public init(home: URL, program: String, applications: [URL]? = nil, folders: [URL]? = nil, run: @escaping @Sendable (URL, [String]) -> Bool) {
        self.home = home
        self.program = program
        self.applications = applications ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        let node = home.appendingPathComponent(".nvm/versions/node")
        self.folders = folders ?? [".local/bin", ".claude/local", ".opencode/bin", ".gemini/bin", ".bun/bin", ".volta/bin", ".npm-global/bin"]
            .map { home.appendingPathComponent($0) }
            + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
            + ((try? FileManager.default.contentsOfDirectory(at: node, includingPropertiesForKeys: nil)) ?? []).map { $0.appendingPathComponent("bin") }
        self.run = run
    }

    public func found() -> [Found] {
        Agent.all.compactMap { agent in
            let app = agent.apps.lazy.flatMap { name in applications.map { $0.appendingPathComponent(name + ".app") } }.first(where: exists)
            // Claude Code is changed only through its command.
            let here = agent.form == .claudeCode ? command(agent) != nil : app != nil || command(agent) != nil || exists(file(agent))
            return here ? Found(agent: agent, app: app, state: state(agent)) : nil
        }
    }

    public func state(_ agent: Agent) -> State {
        guard let text = try? text(agent) else { return .unreadable }
        do {
            if agent.form == .codex {
                guard let entry = try CodexText.entry(in: text) else { return .off }
                return entry.command == program && entry.args.contains("--mcp") && !entry.off ? .connected : .stale
            }
            let object = try JSONText.read(text)
            guard let entry = paths(agent, in: object).lazy.compactMap({ JSONText.value($0, in: object) }).first else { return .off }
            guard let entry = entry as? [String: Any], entry["disabled"] as? Bool != true, entry["enabled"] as? Bool != false else { return .stale }
            let command = (entry["command"] as? String).map { [$0] } ?? entry["command"] as? [String] ?? []
            return command + (entry["args"] as? [String] ?? []) == [program, "--mcp"] ? .connected : .stale
        } catch { return .unreadable }
    }

    public func connect(_ agent: Agent) throws {
        guard !program.hasPrefix("/Volumes/"), !program.contains("/AppTranslocation/") else { throw Failure.notInstalled }
        if agent.form == .claudeCode {
            guard let command = command(agent) else { throw Failure.refused }
            // It does not write over an entry that is there.
            if state(agent) == .stale { _ = run(command, ["mcp", "remove", "--scope", "user", "undertone"]) }
            _ = run(command, ["mcp", "add", "--scope", "user", "undertone", "--", program, "--mcp"])
        } else {
            try change(agent) { text in
                if agent.form == .codex { return try CodexText.setting(program, in: text) }
                return try JSONText.setting(paths(agent, in: JSONText.read(text))[0], to: entry(agent), in: text)
            }
        }
        guard state(agent) == .connected else { throw Failure.refused }
    }

    public func disconnect(_ agent: Agent) throws {
        if agent.form == .claudeCode {
            guard let command = command(agent) else { throw Failure.refused }
            _ = run(command, ["mcp", "remove", "--scope", "user", "undertone"])
        } else {
            try change(agent) { text in
                if agent.form == .codex { return try CodexText.removing(from: text) }
                return try paths(agent, in: JSONText.read(text)).reduce(text) { try JSONText.removing($1, from: $0) }
            }
        }
        guard state(agent) == .off else { throw Failure.refused }
    }

    /// Its file, as the owner would write it.
    public func settings(of agent: Agent) -> String { "~/" + relative(agent) }

    private func entry(_ agent: Agent) -> ConfigValue {
        switch agent.form {
        case .openCode: .object([("type", .text("local")), ("command", .list([program, "--mcp"]))])
        case .copilot: .object([("type", .text("local")), ("command", .text(program)), ("args", .list(["--mcp"])), ("tools", .list(["*"]))])
        default: .object([("command", .text(program)), ("args", .list(["--mcp"]))])
        }
    }

    /// Where the entry may be, the place to write it first. OpenCode 2 keeps the servers in `mcp.servers` and still reads them from
    /// `mcp`, where OpenCode 1 looks: they go in the first only in a file that has it already.
    private func paths(_ agent: Agent, in object: [String: Any]) -> [[String]] {
        let plain = [agent.servers, "undertone"], grouped = [agent.servers, "servers", "undertone"]
        guard agent.form == .openCode else { return [plain] }
        return JSONText.value([agent.servers, "servers"], in: object) is [String: Any] ? [grouped, plain] : [plain]
    }

    private func change(_ agent: Agent, _ edit: (String) throws -> String) throws {
        // The file itself, not a link to it, which a dotfiles folder may have put there.
        let file = file(agent).resolvingSymlinksInPath()
        do {
            let before = try text(agent), after = try edit(before)
            if after == before { return }
            let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]) ?? 0o600
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(after.utf8).write(to: file, options: .atomic)
            // These files may hold keys: nobody gets to read them who could not before.
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        } catch { throw Failure.unreadable(settings(of: agent)) }
    }

    /// Empty when there is no file yet.
    private func text(_ agent: Agent) throws -> String {
        let file = file(agent)
        guard exists(file) else { return "" }
        guard let text = String(data: try Data(contentsOf: file), encoding: .utf8) else { throw JSONText.Unreadable() }
        return text
    }

    private func relative(_ agent: Agent) -> String { agent.files.first { exists(home.appendingPathComponent($0)) } ?? agent.files[0] }
    private func file(_ agent: Agent) -> URL { home.appendingPathComponent(relative(agent)) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func command(_ agent: Agent) -> URL? {
        folders.lazy.flatMap { folder in agent.commands.map { folder.appendingPathComponent($0) } }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
