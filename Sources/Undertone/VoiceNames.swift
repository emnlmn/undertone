import Foundation
import Observation
import OSLog
import UndertoneCore

/// The names of the voices: which ones of a dictation are known, and what the owner answers when asked whose they are. A voiceprint is
/// written to disk only when the owner names its voice; those of the last dictation wait in memory until the next one.
@Observable @MainActor
final class VoiceNames {
    static let shared = VoiceNames()

    /// A voice of the last dictation, or of the last note, that can be named.
    struct Heard {
        var number: Int
        var name: String?
        /// Who it may be, when it is not sure enough to write: offered in the card, to confirm.
        var guess: String?
        /// The longest thing it said, to tell whose it is.
        var words: String
        var print: [Float]
        /// Where else the name goes: the note the voice was heard in.
        var named: (@MainActor (String) -> Void)?
    }

    /// The names could not be written to disk.
    var onProblem: (String) -> Void = { _ in }
    private(set) var last: [Heard] = []
    private(set) var book = VoiceBook()
    /// The voices ✕ was the answer for: not asked about again until Undertone is opened anew. The menu still lists them.
    private var declined: [[Float]] = []
    /// False when the file is there and could not be read: it is then left as it is.
    private var writable = true
    private let log = Logger(subsystem: "Undertone", category: "voices")

    init() {
        do { book = try VoiceBook.load(from: Paths.voices) } catch {
            writable = false
            log.error("Voices file not read: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The names of the voices of a dictation, by their number in its turns; the voices are kept for the menu.
    func recognise(_ split: Turns.Split, spans: [Turns.Span], samples: [Float]) async -> [Int: String] {
        guard split.voices.count > 1 else { return [:] }
        var prints: [Int: [Float]] = [:]
        for (index, voice) in split.voices.enumerated() {
            prints[index + 1] = await Voices.shared.print(of: voice, in: spans, samples: samples)
        }
        let names = book.names(for: prints)
        // Someone already recognised is not the guess for another voice.
        let guesses = book.names(for: prints.filter { names[$0.key] == nil }, guessing: true)
            .filter { !names.values.contains($0.value) }
        for (number, print) in prints.sorted(by: { $0.key < $1.key }) {
            // Numbers only: neither names nor words go to the log.
            let scores = book.scores(for: print).map { String(format: "%.2f", $0) }.joined(separator: " ")
            log.info("Voice \(number) against the known ones: \(scores, privacy: .public)")
        }
        last = prints.keys.sorted().map { number in
            let said = split.turns.filter { $0.voice == number }.map(\.text).max { $0.count < $1.count } ?? ""
            return Heard(number: number, name: names[number], guess: guesses[number], words: said, print: prints[number]!)
        }
        return names
    }

    /// The voices of the last dictation the card asks about: with no name, and not declined before.
    var unknown: [Heard] {
        last.filter { heard in heard.name == nil && !declined.contains { VoiceBook.likeness($0, heard.print) >= VoiceBook.alike } }
    }

    func decline(_ voices: [Heard]) { declined += voices.map(\.print) }

    func teach(_ heard: Heard, _ name: String) {
        change { $0.add(heard.print, as: name) }
        // The name as the book has it: "anna" typed for a known "Anna".
        let known = book.people.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }?.name ?? name
        if let index = last.firstIndex(where: { $0.print == heard.print }) { last[index].name = known }
        heard.named?(known)
    }

    /// The voices of a note that has ended, to be named as those of a dictation are.
    func heard(_ voices: [Heard]) { last = voices }

    /// The owner, in the welcome: their voice with their name.
    func introduce(_ print: [Float], as name: String) { change { $0.add(print, as: name) } }

    func rename(_ person: String, to name: String) {
        change { $0.rename(person, to: name) }
        for index in last.indices where last[index].name == person { last[index].name = name }
    }

    func forget(_ person: String) {
        change { $0.forget(person) }
        for index in last.indices where last[index].name == person { last[index].name = nil }
    }

    /// With the switch off nothing of the last dictation's voices stays.
    func clearLast() { last = [] }

    /// For `--voices`: teaches a voice for this run only.
    func teachForNow(_ print: [Float], as name: String) { book.add(print, as: name) }

    static func excerpt(_ text: String, _ length: Int = 40) -> String {
        text.count <= length ? text : String(text.prefix(length - 1)) + "…"
    }

    private func change(_ edit: (inout VoiceBook) -> Void) {
        edit(&book)
        do {
            guard writable else { throw CocoaError(.fileReadCorruptFile) }
            try book.save(to: Paths.voices)
        } catch {
            log.error("Voices file not saved: \(error.localizedDescription, privacy: .public)")
            onProblem(error.localizedDescription)
        }
    }
}
