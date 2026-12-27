import AppKit
import AVFoundation
import FluidAudio
import UndertoneCore
import UniformTypeIdentifiers

/// A recording made elsewhere, read into a note like any other: the same sentences and voices as a call, the file's name as the title
/// and the moment it was recorded as the start. The sound itself is not kept.
@MainActor
enum AudioImport {
    /// The note, with no file when nothing was said in it, and whether its voices were told apart. Several files are one recording in
    /// pieces: one after the other in the order given, so a voice is the same voice in all of them. Cancelled, it throws and nothing is written.
    /// With `into`, what is said goes on at the end of that note instead.
    static func read(_ files: [Recording], into note: URL? = nil, with taker: Notetaker, progress: (Double) -> Void) async throws -> (note: NoteModel, voices: Bool) {
        guard let first = files.first else { throw CocoaError(.fileNoSuchFile) }
        var samples: [Float] = []
        for file in files {
            // A second of silence: the last sentence of a piece does not run into the next.
            if !samples.isEmpty { samples += [Float](repeating: 0, count: Int(Engine.sampleRate)) }
            samples += try await sound(of: file.url)
            try Task.checkCancellation()
        }
        let started = free(files.compactMap(\.date).min() ?? Date())
        let voices = await Voices.shared.borrow()
        let heard = await taker.replay(samples, started: started, progress: progress)
        await Voices.shared.giveBack(taker.id)
        try Task.checkCancellation()
        if let note {
            guard !heard.transcript.isEmpty else { return (heard, voices) }
            // Read now, not before: the owner may have written in it meanwhile.
            let before = try String(contentsOf: note, encoding: .utf8)
            let after = SavedNote.continuing(before, with: heard.transcript, lasting: Double(samples.count) / Engine.sampleRate)
            try after.write(to: note, atomically: true, encoding: .utf8)
            heard.file = note
            return (heard, voices)
        }
        taker.keep(titled: title(of: first.url))
        if heard.file == nil, !heard.transcript.isEmpty { throw CocoaError(.fileWriteUnknown) }
        return (heard, voices)
    }

    private static func sound(of url: URL) async throws -> [Float] {
        do { return try await Task.detached { try AudioConverter().resampleAudioFile(url) }.value } catch {
            // Core Audio's own words are a number.
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// The files with the moment each was recorded, in that order.
    static func inOrder(_ urls: [URL]) async -> [Recording] {
        var found: [Recording] = []
        for url in urls { found.append(Recording(url: url, date: await recorded(url))) }
        return Recording.inOrder(found)
    }

    static func title(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// The files to import, asked to the owner.
    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Import")
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// When it was recorded: as the recording itself says, or else its file. Some encoders write a date of zero.
    private static func recorded(_ url: URL) async -> Date? {
        func plausible(_ date: Date?) -> Date? { date.flatMap { $0.timeIntervalSince1970 > 946_684_800 && $0 <= Date() ? $0 : nil } }
        if let item = try? await AVURLAsset(url: url).load(.creationDate), let date = plausible(try? await item.load(.dateValue)) { return date }
        let file = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return [file?.creationDate, file?.contentModificationDate].compactMap(plausible).min()
    }

    /// A note's file is named after its second: the first one no other note has, so none is written over.
    private static func free(_ date: Date) -> Date {
        var date = date
        while [Notes.folder, Notes.deleted].contains(where: {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(Notes.url(for: date).lastPathComponent).path)
        }) { date += 1 }
        return date
    }
}
