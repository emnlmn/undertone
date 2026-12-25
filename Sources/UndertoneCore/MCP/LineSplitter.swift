import Foundation

/// Cuts a stream of bytes, as they come, into its lines. A line longer than the limit is not kept: it is said once, and skipped to
/// its end.
public struct LineSplitter: Sendable {
    public enum Line: Sendable, Equatable {
        case line(Data)
        case tooLong
    }

    private let limit: Int
    private var buffer = Data()
    private var skipping = false

    public init(limit: Int) { self.limit = limit }

    public mutating func push(_ chunk: Data) -> [Line] {
        var out: [Line] = [], rest = chunk[...]
        while !rest.isEmpty {
            let end = rest.firstIndex(of: 0x0A)
            let part = rest[..<(end ?? rest.endIndex)]
            rest = rest[(end.map { $0 + 1 } ?? rest.endIndex)...]
            if !skipping {
                if buffer.count + part.count > limit {
                    out.append(.tooLong)
                    buffer = Data()
                    skipping = true
                } else {
                    buffer.append(part)
                }
            }
            if end != nil {
                if !skipping { out.append(.line(buffer)) }
                buffer = Data()
                skipping = false
            }
        }
        return out
    }

    /// What is left when the stream ends without a last line break.
    public mutating func finish() -> Line? {
        defer { buffer = Data(); skipping = false }
        return buffer.isEmpty || skipping ? nil : .line(buffer)
    }
}

/// Writes all of it, however many times it takes; false when the other side has gone.
func writeAll(_ descriptor: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { bytes in
        var sent = 0
        while sent < bytes.count {
            let count = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
            if count > 0 { sent += count } else if count < 0, errno == EINTR { continue } else { return false }
        }
        return true
    }
}
