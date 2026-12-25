import Foundation

/// MCP over a pair of descriptors: a message a line. The reading goes on while the tools work; the answers are written one at a time.
public enum MCPStdio {
    public static let longest = 4 << 20

    /// Returns when the input ends, once what is running has had `drain` seconds to finish. `gone`: the client no longer reads.
    /// Blocks its thread: not for a thread of Swift's pool, nor the one the server's tools need.
    public static func run(_ server: MCPServer, input: Int32, output: Int32, drain: Double = 2, gone: @escaping @Sendable () -> Void) {
        let writer = DispatchQueue(label: "Undertone.mcp.output")
        let pending = DispatchGroup()
        @Sendable func write(_ data: Data) {
            var line = data
            line.append(0x0A)
            if !writeAll(output, line) { gone() }
        }
        var lines = LineSplitter(limit: longest)
        func take(_ line: LineSplitter.Line) {
            switch line {
            case .tooLong:
                if case .now(let data) = MCPServer.error(nil, -32600, "Invalid request: the line is longer than 4 MB.") { writer.sync { write(data) } }
            case .line(let data):
                guard !data.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) else { return }
                // One after the other, in the order they came: `initialize` is read before what follows it.
                let box = Box<MCPServer.Reply>(), ready = DispatchSemaphore(value: 0)
                Task.detached {
                    box.value = await server.receive(data)
                    ready.signal()
                }
                ready.wait()
                switch box.value! {
                case .none: break
                case .now(let answer): writer.sync { write(answer) }
                case .later(let task):
                    pending.enter()
                    Task.detached {
                        let answer = await task.value
                        writer.async {
                            if let answer { write(answer) }
                            pending.leave()
                        }
                    }
                }
            }
        }
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = read(input, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            lines.push(Data(buffer[0..<count])).forEach(take)
        }
        if let last = lines.finish() { take(last) }
        _ = pending.wait(timeout: .now() + drain)
    }

    private final class Box<T>: @unchecked Sendable { var value: T? }
}
