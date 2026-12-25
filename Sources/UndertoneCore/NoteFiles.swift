import Foundation

/// The notes of a folder as files: one Markdown file each, named after the moment it was begun. A note's id is its file's name
/// without the extension, and it stays when the note is renamed.
public enum NoteFiles {
    /// The notes saved, newest first: each file with the moment it was begun, read from its name.
    public static func all(in folder: URL) -> [(url: URL, date: Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let dated = files.filter { $0.pathExtension == "md" }.compactMap { url -> (url: URL, date: Date)? in
            date(ofID: id(of: url)).map { (url: url, date: $0) }
        }
        return dated.sorted { $0.date > $1.date }
    }

    public static func id(of url: URL) -> String { url.deletingPathExtension().lastPathComponent }
    public static func id(for date: Date) -> String { fileName.string(from: date) }
    public static func date(ofID id: String) -> Date? { fileName.date(from: id) }

    /// A file larger than this is no note of anyone's.
    static let largest = 20 << 20

    /// A file an agent may read and write: a file itself, not a link to one elsewhere, and of a note's size.
    public static func plain(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_size <= largest
    }

    private static let fileName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()
}
