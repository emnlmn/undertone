import Foundation
import Testing
@testable import UndertoneCore

@Suite struct VoiceBookTests {
    private let anna: [Float] = [1, 0, 0]
    private let bruno: [Float] = [0, 1, 0]

    private var book: VoiceBook {
        var b = VoiceBook()
        b.add(bruno, as: "Bruno")
        b.add(anna, as: " Anna ")
        return b
    }

    @Test func knowsAVoiceItWasTaughtAndLeavesAStrangerOut() {
        #expect(book.names(for: [0: [0.8, 0.6, 0], 1: [0, 0, 1]]) == [0: "Anna"])
    }

    @Test func aDoubtfulVoiceIsAGuessAndNotAName() {
        let heard: [Int: [Float]] = [0: [0.5, 0, 0.87], 1: [0.3, 0, 0.95]]
        #expect(book.names(for: heard).isEmpty)
        #expect(book.names(for: heard, guessing: true) == [0: "Anna"])
    }

    @Test func aPersonIsOnlyOneVoiceTheSurest() {
        #expect(book.names(for: [0: [0.8, 0, 0.6], 1: anna]) == [1: "Anna"])
    }

    @Test func theSameNameIsTheSamePerson() {
        var b = book
        b.add([0, 0, 1], as: "anna")
        #expect(b.people.map(\.name) == ["Anna", "Bruno"])
        #expect(b.names(for: [4: [0, 0, 1]]) == [4: "Anna"])
        for _ in 0..<9 { b.add(anna, as: "Anna") }
        #expect(b.people[0].prints.count == VoiceBook.mostPrints)
    }

    @Test func renamesMergesAndForgets() {
        var b = book
        b.rename("Anna", to: "Zoe")
        #expect(b.people.map(\.name) == ["Bruno", "Zoe"])
        b.rename("Zoe", to: "bruno")
        #expect(b.people.map(\.name) == ["Bruno"] && b.people[0].prints.count == 2)
        b.rename("Bruno", to: "  ")
        #expect(b.people.map(\.name) == ["Bruno"])
        b.forget("Bruno")
        #expect(b.people.isEmpty)
    }

    @Test func savesPrivatelyAndNeverHidesABrokenFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try VoiceBook.load(from: url).people.isEmpty)
        try book.save(to: url)
        #expect(try VoiceBook.load(from: url) == book)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
        try Data("no".utf8).write(to: url)
        #expect(throws: (any Error).self) { try VoiceBook.load(from: url) }
    }
}
