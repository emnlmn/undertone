import Foundation
import Testing
import UndertoneCore

@Suite struct RecordingTests {
    private func order(_ files: [(String, Double?)]) -> [String] {
        Recording.inOrder(files.map { Recording(url: URL(fileURLWithPath: "/a/\($0.0)"), date: $0.1.map(Date.init(timeIntervalSince1970:))) })
            .map(\.url.lastPathComponent)
    }

    @Test func theTimeDecidesNotTheName() {
        #expect(order([("a.m4a", 300), ("b.m4a", 100), ("c.m4a", 200)]) == ["b.m4a", "c.m4a", "a.m4a"])
    }

    @Test func theSameSecondGoesByNameAsFinderCounts() {
        #expect(order([("Part 10.m4a", 100.1), ("Part 2.m4a", 100.9), ("Part 1.m4a", 100.5)]) == ["Part 1.m4a", "Part 2.m4a", "Part 10.m4a"])
    }

    @Test func noDateGoesLast() {
        #expect(order([("a.m4a", nil), ("b.m4a", 100)]) == ["b.m4a", "a.m4a"])
    }

    @Test func aFileIsTakenOnce() {
        #expect(order([("a.m4a", 100), ("a.m4a", 100)]) == ["a.m4a"])
    }
}
