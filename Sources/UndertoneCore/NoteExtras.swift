import Foundation

/// What a note's file holds that Undertone does not write by itself: the text before the first turn, and the front matter's fields
/// that are not its own, tags among them. A note being taken is written whole at every sentence: these go back as they were.
public struct NoteExtras: Sendable, Equatable {
    public var preface = ""
    /// The lines of the front matter as they are.
    public var fields: [String] = []

    public init() {}

    public init(markdown: String) {
        preface = SavedNote(markdown: markdown).preface
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return }
        var own = false
        for line in lines[1..<end] {
            // A field begins at a line with its key; what follows without one is more of it.
            if let key = SavedNote.fields([line][...]).first?.key { own = SavedNote.ownKeys.contains(key) }
            if !own { fields.append(line) }
        }
    }

    /// Front matter of Undertone's, with these fields before its end.
    func adding(to yaml: String) -> String {
        fields.isEmpty ? yaml : yaml.dropLast("---\n".count) + fields.map { $0 + "\n" }.joined() + "---\n"
    }

    /// Takes into a note in memory what was changed in its file since `base`, the file as last seen: always the text and fields that
    /// are not Undertone's; the title and the pin when the file changed them and the app did not.
    public static func absorb(_ file: String, since base: String?, title: inout String, pinned: inout Bool, extras: inout NoteExtras) {
        extras = NoteExtras(markdown: file)
        guard let base else { return }
        let old = SavedNote(markdown: base), new = SavedNote(markdown: file)
        if !new.title.isEmpty, new.title != old.title, title == old.title { title = new.title }
        if new.pinned != old.pinned, pinned == old.pinned { pinned = new.pinned }
    }
}
