import Foundation

/// What the owner has marked in a note, as `==words==` in its file: the way Obsidian and others write it. Places are in UTF-16, as text views
/// count.
public enum Highlight {
    /// The text without its marks, and where they were.
    public static func read(_ text: String) -> (plain: String, marked: [NSRange]) {
        guard text.contains("==") else { return (text, []) }
        let whole = text as NSString, plain = NSMutableString()
        var marked: [NSRange] = [], from = 0
        for match in pair.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            plain.append(whole.substring(with: NSRange(location: from, length: match.range.location - from)))
            let inside = whole.substring(with: match.range(at: 1))
            marked.append(NSRange(location: plain.length, length: (inside as NSString).length))
            plain.append(inside)
            from = NSMaxRange(match.range)
        }
        plain.append(whole.substring(from: from))
        return (plain as String, marked)
    }

    /// The text with a stretch of its plain form marked, or no longer.
    public static func set(_ on: Bool, _ range: NSRange, in text: String) -> String {
        let (plain, marked) = read(text)
        let whole = plain as NSString
        var places = IndexSet()
        for mark in marked { places.insert(integersIn: mark.location..<NSMaxRange(mark)) }
        let asked = max(0, range.location)..<max(max(0, range.location), min(whole.length, NSMaxRange(range)))
        if on { places.insert(integersIn: asked) } else { places.remove(integersIn: asked) }
        let out = NSMutableString(string: plain)
        for run in places.rangeView.reversed() {
            // Not over a line's end, and not with a space at either end: neither would be read as a mark.
            var pieces: [NSRange] = []
            whole.enumerateSubstrings(in: NSRange(location: run.lowerBound, length: run.count), options: [.byLines, .substringNotRequired]) { _, line, _, _ in pieces.append(line) }
            for piece in pieces.reversed() {
                var (start, end) = (piece.location, NSMaxRange(piece))
                while start < end, blank(whole.character(at: start)) { start += 1 }
                while end > start, blank(whole.character(at: end - 1)) { end -= 1 }
                guard start < end else { continue }
                out.insert("==", at: end)
                out.insert("==", at: start)
            }
        }
        return out as String
    }

    /// Whether all of a stretch is marked, but for the spaces.
    public static func covers(_ range: NSRange, in text: String) -> Bool {
        let (plain, marked) = read(text)
        let whole = plain as NSString
        return (range.location..<min(whole.length, NSMaxRange(range))).allSatisfy { at in
            blank(whole.character(at: at)) || marked.contains { NSLocationInRange(at, $0) }
        }
    }

    private static func blank(_ unit: unichar) -> Bool { UnicodeScalar(unit).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }

    private static let pair = try! NSRegularExpression(pattern: #"==(?=[^\s=])([^\n]*?[^\s=])=="#)
}
