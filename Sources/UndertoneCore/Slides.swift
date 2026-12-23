import Foundation

/// The shared screen of a call, kept as pictures in the note: only what was shared (a slide, a document, code), only when it
/// changed and then stayed still, once. Pure: the app hands in a small grey thumbnail of each capture and what Vision found in it.
public enum Slides {
    /// A capture's thumbnail: `width` × `height` grey levels, row by row. Fine enough for text: at 64 × 36 a cell held two lines
    /// of a page averaged to one grey, and a shared tab scrolled by a third of its height changed under 6% of the cells.
    public static let width = 128
    public static let height = 72

    /// The share of the thumbnail's cells that differ clearly between `a` and `b`. On captures of a call, a page scrolled by 20
    /// pixels changes 8% of them or more, the videos of five participants moving beside a slide about 1%.
    public static func changedShare(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        var changed = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 30 { changed += 1 }
        return Double(changed) / Double(a.count)
    }

    /// What Vision read in a capture.
    public struct Look: Sendable, Equatable {
        /// The faces found, each as its share of the capture's area.
        public var faces: [Double]
        /// The lines of text read.
        public var lines: [String]

        public init(faces: [Double], lines: [String]) {
            self.faces = faces
            self.lines = lines
        }
    }

    /// Whether a capture shows a shared screen rather than the participants. A call app says so in words ("is presenting",
    /// "You are viewing Sara's screen"); otherwise a shared screen is mostly text with few faces, and a grid of participants is
    /// faces, or names alone when the cameras are off.
    public static func looksShared(_ look: Look) -> Bool {
        let text = look.lines.joined(separator: "\n").lowercased()
        if sharingWords.contains(where: text.contains) { return true }
        let faces = look.faces.reduce(0, +)
        // What the call says of itself is not on anybody's screen: alone in a call that has just begun, its cards are all there is to read.
        let lines = look.lines.filter { line in
            let line = readable(line)
            return !callWords.contains { line.contains($0) }
        }
        let characters = lines.reduce(0) { $0 + $1.count }
        return faces < 0.08 && lines.count >= 6 && characters >= 120
    }

    /// What Meet writes on its own cards, in English and Italian, a piece of each line: "Your meeting's ready", with the link to send, and the
    /// camera that is not there. As `readable` leaves them.
    static let callWords = [
        "meet.google.com", "meeting's ready", "meeting’s ready", "add others", "share this meeting link", "want in the meeting", "use this meeting link",
        "get your permission", "joined as", "camera not found", "make sure your camera", "add claude",
        "riunione è pronta", "aggiungi altri", "condividi il link", "persone che vuoi", "che utilizzano questo link", "la tua autorizzazione",
        "partecipazione come", "videocamera non trovata", "assicurati che la videocamera",
    ].map(readable)

    /// What Meet, Zoom and Teams write beside a shared screen, in the interface's languages.
    static let sharingWords = [
        "is presenting", "are presenting", "'s screen", "’s screen", "viewing screen", "stopped presenting",
        "sta presentando", "stai presentando", "schermo di ", "schermo condiviso",
        "está presentando", "pantalla de ", "présente", "écran de ", "präsentiert", "bildschirm von ",
    ]
}

extension Slides {
    /// A rectangle in a capture, as a share of its size, from the bottom left as Vision gives it.
    public struct Box: Sendable, Equatable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            (self.x, self.y, self.width, self.height) = (x, y, width, height)
        }
        public var area: Double { width * height }
    }

    /// What a browser writes over a tab it shares in a call, in its languages: Chrome's "Sharing this tab with meet.google.com"
    /// and its "Stop sharing" beside. A tab other than the call's is kept only with these words on it: the tab shared, never
    /// one only browsed.
    static let sharedTabWords = [
        "sharing this tab", "stop sharing",
        "di questa scheda", "interrompi condivisione",
        "esta pestaña", "dejar de compartir",
        "cet onglet", "arrêter le partage",
        "dieser tab", "diesen tab", "freigabe beenden",
    ]

    public static func isSharedTab(_ look: Look) -> Bool {
        look.lines.contains { line in
            let line = readable(line)
            return sharedTabWords.contains { line.contains($0) }
        }
    }

    /// A line as the fast reader gives it, with its usual misreadings undone: "Interrornpi condiwsione di que5ta".
    static func readable(_ line: String) -> String {
        var line = line.lowercased()
        for (misread, meant) in [("rn", "m"), ("vv", "w"), ("5", "s"), ("0", "o"), ("1", "l"), ("|", "l"), ("ws", "vis")] {
            line = line.replacingOccurrences(of: misread, with: meant)
        }
        return line
    }

    /// The shared area itself shows something to keep: some text and no face that fills it. "Is presenting" beside it says a
    /// screen is shared, not that this area is it: it can be a participant's tile.
    public static func showsContent(_ look: Look) -> Bool {
        (look.faces.max() ?? 0) < 0.08 && look.lines.count >= 3
    }

    /// The shared screen inside the call's window, among the rectangles Vision found: the largest that is a real part of the
    /// window (a fifth of it at least) and not the window itself. Nil keeps the whole window.
    public static func sharedArea(_ boxes: [Box]) -> Box? {
        boxes.filter { $0.area >= 0.2 && $0.area <= 0.95 }.max { $0.area < $1.area }
    }
}

extension Slides {
    /// Below this share of new text a still picture is the one kept before, moved a little: a page scrolled by a few lines.
    public static let newEnough = 0.25

    /// The share of a capture's text that the picture kept before did not show: a slide that follows is all new, a page scrolled
    /// by a third of its height about a third. Line by line, in letters and digits, and a line counts as shown when a kept one
    /// differs from it by a fifth of its letters at most: the fast reader misreads the same text differently from one capture to
    /// the next, and a page moved by 7 pixels had 17% of its pairs of words new, 5% of its lines. 1 with too little text to tell,
    /// a slide with a title and a picture: there only the pixels can tell, and the next slide has the same title.
    public static func newText(_ lines: [String], since kept: [String]) -> Double {
        let kept = kept.map(letters).filter { $0.count >= 4 }
        var new = 0, all = 0
        for line in lines.map(letters) where line.count >= 4 {
            all += line.count
            let slack = line.count / 5
            if !kept.contains(where: { abs($0.count - line.count) <= slack && near($0, line, within: slack) }) { new += line.count }
        }
        return all < enoughText ? 1 : Double(new) / Double(all)
    }

    /// The letters a picture needs for its text to tell whether it is new: a page of a document or of code, not a title.
    static let enoughText = 200

    /// A line's letters and digits, in lower case: what the reader gets right more often than spaces and punctuation.
    static func letters(_ line: String) -> [Character] {
        Array(line.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Whether `a` becomes `b` in `most` edits or fewer (Levenshtein's distance), a row of the table at a time, given up as soon
    /// as a whole row is over `most`.
    static func near(_ a: [Character], _ b: [Character], within most: Int) -> Bool {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = above
            }
            if row.min()! > most { return false }
        }
        return row[b.count] <= most
    }
}

/// Picks, among captures every few seconds, the ones worth looking at: a picture that changed, then stayed the same on the
/// next capture (a slide, not an animation or a scroll), and that is not the one looked at last.
public struct SlidePicker: Sendable {
    /// Above this share of changed cells two captures are different pictures: between the videos moving beside a slide and the
    /// shortest scroll of a page (`Slides.changedShare`).
    public var changed: Double
    private var previous: [UInt8]?
    private var looked: [UInt8]?

    public init(changed: Double = 0.04) {
        self.changed = changed
    }

    /// A new capture. True when it is a still picture not looked at yet: the app then asks Vision what it shows.
    public mutating func push(_ thumbnail: [UInt8]) -> Bool {
        defer { previous = thumbnail }
        guard let previous, Slides.changedShare(previous, thumbnail) <= changed else { return false }
        if let looked, Slides.changedShare(looked, thumbnail) <= changed { return false }
        looked = thumbnail
        return true
    }

    /// The app now compares another part of its captures: the shared area just kept, without the participants' videos beside
    /// it, or the whole window again once nothing is shared. `thumbnail` is the capture just looked at, as that part shows it:
    /// the same picture is not looked at again.
    public mutating func watch(_ thumbnail: [UInt8]) {
        previous = thumbnail
        looked = thumbnail
    }
}
