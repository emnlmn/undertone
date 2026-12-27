import AppKit
import AVFoundation
import FluidAudio
import UndertoneCore
import UniformTypeIdentifiers

/// A recording made elsewhere, read into a note like any other: the same sentences and voices as a call, the file's name as the title
/// and the moment it was recorded as the start. The sound itself is not kept.
@MainActor
enum AudioImport {
    /// The note, with no file when nothing was said in it, and whether its voices were told apart. Cancelled, it throws and nothing is written.
    static func read(_ url: URL, with taker: Notetaker, progress: (Double) -> Void) async throws -> (note: NoteModel, voices: Bool) {
        let samples: [Float]
        do { samples = try await Task.detached { try AudioConverter().resampleAudioFile(url) }.value } catch {
            // Core Audio's own words are a number.
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        try Task.checkCancellation()
        let started = free(await recorded(url) ?? Date())
        let voices = await Voices.shared.borrow()
        let note = await taker.replay(samples, started: started, progress: progress)
        await Voices.shared.giveBack(taker.id)
        try Task.checkCancellation()
        taker.keep(titled: title(of: url))
        if note.file == nil, !note.transcript.isEmpty { throw CocoaError(.fileWriteUnknown) }
        return (note, voices)
    }

    static func title(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// The file to import, asked to the owner.
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.prompt = String(localized: "Import")
        return panel.runModal() == .OK ? panel.url : nil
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
