import Foundation
import OSLog
import UndertoneCore

/// `Undertone --mcp`: Undertone as an MCP server over stdio, for the agent the owner connects to it. A process of its own, beside the
/// app: it never touches NSApplication, so macOS sees no second Undertone, and it loads no model and opens no connection to the network.
/// It reads and writes the notes' files, and asks the running app for what only the app can do (`AgentDoor`).
enum MCPProcess {
    static func run() -> Never {
        // stdout carries MCP messages and nothing else: kept aside here, and whatever any library prints goes to stderr.
        let output = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        // A client that has gone is found by writing to it.
        signal(SIGPIPE, SIG_IGN)

        let log = Logger(subsystem: "Undertone", category: "mcp")
        let elsewhere = ProcessInfo.processInfo.environment["UNDERTONE_NOTES"] != nil
        let socket = AgentSocket.path(support: Paths.folder, otherNotes: elsewhere ? Notes.folder : nil)
        let bundle = Bundle.main.bundleURL
        // Only the app's own bundle can be opened, and only for the owner's notes: another folder's app is opened by hand.
        let launch: (@Sendable () -> Bool)? = elsewhere || bundle.pathExtension != "app" ? nil : { @Sendable in
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-g", bundle.path]
            // Not the client's messages.
            open.standardInput = FileHandle.nullDevice
            open.standardOutput = FileHandle.standardError
            do { try open.run() } catch { return false }
            open.waitUntilExit()
            return open.terminationStatus == 0
        }
        let tools = NoteTools(folder: Notes.folder, app: AgentClient(path: socket), launch: launch)
        let server = MCPServer(
            info: .init(name: "undertone", title: "Undertone", version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
                        instructions: NoteTools.instructions),
            tools: tools.tools,
            record: { tool, outcome, seconds in
                log.info("\(tool, privacy: .public): \(outcome, privacy: .public) in \(Int(seconds * 1000)) ms")
            }
        )
        MCPStdio.run(server, input: STDIN_FILENO, output: output) { exit(0) }
        exit(0)
    }
}
