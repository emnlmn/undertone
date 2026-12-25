import AppKit
import UndertoneCore

/// The agents on this Mac for the MCP page of Settings, and what the last click on each did.
@MainActor @Observable
final class AgentList {
    static let shared = AgentList()

    enum News: Equatable {
        /// With the name of its app when it has been open since before: it reads its settings when it starts.
        case connected(open: String?)
        case failed(AgentConnections.Failure)
    }

    /// Nil until the first look.
    private(set) var found: [AgentConnections.Found]?
    private(set) var news: [Agent.ID: News] = [:]
    private(set) var busy: Set<Agent.ID> = []
    /// When each was connected here.
    @ObservationIgnored private var since: [Agent.ID: Date] = [:]

    /// With `UNDERTONE_NOTES` the agents' settings are read and written beside that folder, never the owner's.
    private let connections: AgentConnections = {
        let home = ProcessInfo.processInfo.environment["UNDERTONE_NOTES"] != nil
            ? URL(fileURLWithPath: Notes.folder.path + ".home", isDirectory: true)
            : FileManager.default.homeDirectoryForCurrentUser
        return AgentConnections(home: home, program: Bundle.main.executablePath ?? CommandLine.arguments[0]) { run($0, $1, home: home) }
    }()

    /// Those a click on "Connect All" would connect: not one the owner has turned off in the agent.
    var waiting: [AgentConnections.Found] { (found ?? []).filter { $0.state == .off } }
    var connected: [AgentConnections.Found] { (found ?? []).filter { $0.state == .connected } }

    /// Looks again: when the page opens and when the owner comes back from the agent.
    func refresh() async {
        guard busy.isEmpty else { return }
        let now = await Task.detached { [connections] in connections.found() }.value
        guard busy.isEmpty else { return }
        found = now
        // What is left to do is said until it is done.
        news = [:]
        for one in now where one.state == .connected {
            if let at = since[one.id], let open = Self.open(one.app, since: at) { news[one.id] = .connected(open: open) }
        }
    }

    func connect(_ agents: [AgentConnections.Found]) { change(agents) { try $0.connect($1) } }
    func disconnect(_ agents: [AgentConnections.Found]) { change(agents) { try $0.disconnect($1) } }

    func settings(of agent: Agent) -> String { connections.settings(of: agent) }

    private func change(_ agents: [AgentConnections.Found], _ act: @escaping @Sendable (AgentConnections, Agent) throws -> Void) {
        let agents = agents.filter { !busy.contains($0.id) }
        busy.formUnion(agents.map(\.id))
        Task {
            // One at a time: two of them may keep their settings in one place.
            for one in agents {
                let (state, failure) = await Task.detached { [connections] () -> (AgentConnections.State, AgentConnections.Failure?) in
                    do {
                        try act(connections, one.agent)
                        return (connections.state(one.agent), nil)
                    } catch { return (connections.state(one.agent), error as? AgentConnections.Failure ?? .refused) }
                }.value
                busy.remove(one.id)
                if let index = found?.firstIndex(where: { $0.id == one.id }) { found?[index].state = state }
                let now = Date()
                since[one.id] = now
                news[one.id] = failure.map { .failed($0) } ?? (state == .connected ? .connected(open: Self.open(one.app, since: now)) : nil)
            }
        }
    }

    private static func open(_ app: URL?, since: Date) -> String? {
        guard let app, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path == app.path && ($0.launchDate ?? .distantPast) < since })
        else { return nil }
        return app.deletingPathExtension().lastPathComponent
    }

    /// An agent's own command, stopped when it takes too long. What it prints is not kept: it may say what is in its settings.
    private nonisolated static func run(_ command: URL, _ words: [String], home: URL) -> Bool {
        let process = Process(), done = DispatchSemaphore(value: 0)
        process.executableURL = command
        process.arguments = words
        process.currentDirectoryURL = home
        // An app has not the PATH of a terminal, and some commands are scripts that look for node.
        let path = [command.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path, "PATH": path]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return false }
        if done.wait(timeout: .now() + 20) == .timedOut { process.terminate(); return false }
        return process.terminationStatus == 0
    }
}
