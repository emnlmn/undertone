import Foundation
import UndertoneCore

/// Where Undertone keeps its files: ~/Library/Application Support/Undertone. The model lives in FluidAudio's own cache.
enum Paths {
    static let folder: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Undertone", isDirectory: true)
    static let history = folder.appendingPathComponent("history.json")
    static let vocabulary = folder.appendingPathComponent("vocabulary.txt")

    /// The named voices (`VoiceBook`).
    static let voices = folder.appendingPathComponent("voices.json")

    /// Makes the folder and a vocabulary file with its template, when they are missing.
    static func prepare() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: vocabulary.path) {
            try? Vocabulary.template.write(to: vocabulary, atomically: true, encoding: .utf8)
        }
    }

    /// The vocabulary's terms and when the file last changed.
    static func readVocabulary() -> (terms: [String], modified: Date?) {
        let text = (try? String(contentsOf: vocabulary, encoding: .utf8)) ?? ""
        let modified = (try? FileManager.default.attributesOfItem(atPath: vocabulary.path))?[.modificationDate] as? Date
        return (Vocabulary.parse(text), modified)
    }
}
