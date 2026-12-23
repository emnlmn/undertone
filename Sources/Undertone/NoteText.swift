import AppKit
import Observation
import SwiftUI
import UndertoneCore

/// The transcript as one text, so it is selected across turns, copied and marked like any other. The page lays rows of the same heights over it,
/// one for each stretch: they are what it scrolls to and where a voice's name is a button.
@Observable @MainActor
final class NoteText {
    struct Row {
        let beat: MeetingTranscript.Beat
        var range = NSRange()
        /// The sentences, by where they are in the row.
        var lines: [(id: String, range: NSRange)] = []
        var top: CGFloat = 0
        var height: CGFloat = 0
        /// The speaker's name, from the row's top.
        var name: CGRect = .zero
    }

    /// What is selected: where what can be done with it stands, and whether all of it is marked.
    struct Chosen: Equatable {
        /// The middle of its first line, and the bar's top.
        var middle: CGFloat
        var top: CGFloat
        var marked: Bool
    }

    private(set) var chosen: Chosen?
    /// Where the text's top is on the page.
    @ObservationIgnored var scrolled: CGFloat = 0
    /// Writes the new text of some sentences.
    @ObservationIgnored var write: (([String: String]) -> Void)?
    @ObservationIgnored let view: NoteTextView
    @ObservationIgnored private let storage = NSTextStorage()
    @ObservationIgnored private let layout = MarkerLayout()
    @ObservationIgnored private let container = NSTextContainer(size: .zero)
    @ObservationIgnored private(set) var rows: [Row] = []
    /// Another number each time the rows are.
    @ObservationIgnored private(set) var version = 0
    @ObservationIgnored private var words: [String] = []

    init() {
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        view = NoteTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setAccessibilityLabel(String(localized: "Transcript"))
        view.text = self
    }

    /// The rows at a width. Only what has changed is set again: the selection stays, and an hour of words is not laid out at every one said.
    func lay(_ beats: [MeetingTranscript.Beat], words: [String], width: CGFloat) -> [Row] {
        let same = self.words == words ? zip(rows, beats).prefix { $0.beat == $1 }.count : 0
        guard same < max(rows.count, beats.count) || abs(container.size.width - width) > 0.5 else { return rows }
        self.words = words
        version += 1
        if abs(container.size.width - width) > 0.5 { container.size = CGSize(width: max(1, width), height: .greatestFiniteMagnitude) }
        if same < max(rows.count, beats.count) {
            let from = same < rows.count ? rows[same].range.location : storage.length
            rows.removeSubrange(same...)
            let new = NSMutableAttributedString()
            for beat in beats[same...] { rows.append(compose(beat, first: rows.isEmpty, at: from, into: new)) }
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: from, length: storage.length - from), with: new)
            storage.endEditing()
        }
        layout.ensureLayout(for: container)
        var top: CGFloat = 0
        for index in rows.indices {
            let glyphs = layout.glyphRange(forCharacterRange: rows[index].range, actualCharacterRange: nil)
            let end = glyphs.length > 0 ? layout.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil).maxY : top
            rows[index].top = top
            rows[index].height = max(0, end - top)
            if rows[index].beat.opens, !rows[index].lines.isEmpty {
                let name = NSRange(location: rows[index].range.location, length: (rows[index].beat.speaker.shown as NSString).length)
                rows[index].name = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: name, actualCharacterRange: nil), in: container).offsetBy(dx: 0, dy: -top)
            }
            top = end
        }
        return rows
    }

    private func compose(_ beat: MeetingTranscript.Beat, first: Bool, at base: Int, into text: NSMutableAttributedString) -> Row {
        var row = Row(beat: beat)
        let start = text.length
        func add(_ words: String, _ attributes: [NSAttributedString.Key: Any]) { text.append(NSAttributedString(string: words, attributes: attributes)) }
        if !beat.lines.isEmpty {
            if beat.opens {
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = first ? 0 : 17
                style.paragraphSpacing = 5
                add(beat.speaker.shown, [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: Self.ink, .paragraphStyle: style, .turn: true])
                add("  " + MeetingTranscript.clock(beat.turnStart) + "\n",
                    [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular), .foregroundColor: Self.dim, .paragraphStyle: style])
            }
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5
            style.paragraphSpacingBefore = beat.opens || first ? 0 : 1
            let body = NSFont.systemFont(ofSize: 15)
            for (index, line) in beat.lines.enumerated() {
                if index > 0 { add(" ", [.font: body, .paragraphStyle: style]) }
                let (plain, marked) = Highlight.read(line.text), from = text.length
                add(plain, [.font: body, .foregroundColor: line.final ? Self.said : Self.dim, .paragraphStyle: style])
                for mark in marked { text.addAttribute(.marker, value: Self.marker, range: NSRange(location: from + mark.location, length: mark.length)) }
                for word in words where !word.isEmpty {
                    let whole = plain as NSString
                    var at = 0
                    while at < whole.length {
                        let found = whole.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: at, length: whole.length - at))
                        guard found.length > 0 else { break }
                        text.addAttributes([.backgroundColor: NSColor(Style.light), .foregroundColor: NSColor(Style.inverse)], range: NSRange(location: from + found.location, length: found.length))
                        at = NSMaxRange(found)
                    }
                }
                row.lines.append((line.id, NSRange(location: from - start, length: text.length - from)))
            }
            add("\n", [.font: body, .paragraphStyle: style])
        }
        row.range = NSRange(location: base + start, length: text.length - start)
        return row
    }

    // MARK: What is selected

    /// The parts of sentences under the selection, only of those that will not be written again.
    private var parts: [(line: MeetingTranscript.Line, range: NSRange)] {
        let selection = view.selectedRange()
        guard selection.length > 0 else { return [] }
        return rows.filter { NSIntersectionRange($0.range, selection).length > 0 }.flatMap { row in
            zip(row.beat.lines, row.lines).compactMap { line, place in
                let whole = NSRange(location: row.range.location + place.range.location, length: place.range.length)
                let shared = NSIntersectionRange(whole, selection)
                guard shared.length > 0, line.final, !line.waits else { return nil }
                return (line, NSRange(location: shared.location - whole.location, length: shared.length))
            }
        }
    }

    var canMark: Bool { write != nil && !parts.isEmpty }
    var isMarked: Bool { let parts = parts; return !parts.isEmpty && parts.allSatisfy { Highlight.covers($0.range, in: $0.line.text) } }

    /// Marks what is selected; all marked already, it takes the mark off.
    func mark() {
        let parts = parts, on = !isMarked
        guard !parts.isEmpty else { return }
        write?(Dictionary(parts.map { ($0.line.id, Highlight.set(on, $0.range, in: $0.line.text)) }) { $1 })
        view.setSelectedRange(NSRange(location: NSMaxRange(view.selectedRange()), length: 0))
        chosen = nil
    }

    /// The hand has let go of a selection: what can be done with it comes up beside it.
    func selected() {
        let selection = view.selectedRange()
        guard selection.length > 0 else { chosen = nil; return }
        let glyphs = layout.glyphRange(forCharacterRange: selection, actualCharacterRange: nil)
        var line = NSRange()
        layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
        let place = layout.boundingRect(forGlyphRange: NSIntersectionRange(line, glyphs), in: container)
        // Over it, or under it when its first line is too near the top of the page.
        let over = place.minY + scrolled > 56
        let end = layout.boundingRect(forGlyphRange: glyphs, in: container).maxY
        chosen = Chosen(middle: place.midX, top: over ? place.minY - SelectionBar.height - 6 : end + 4, marked: isMarked)
    }

    func left() { if chosen != nil { chosen = nil } }

    /// The selection as text, with an empty line between two turns.
    var copied: String {
        let selection = view.selectedRange(), out = NSMutableString()
        storage.enumerateAttribute(.turn, in: selection) { turn, range, _ in
            if turn != nil, out.length > 0 { out.append("\n") }
            out.append((storage.string as NSString).substring(with: range))
        }
        return (out as String).trimmingCharacters(in: .newlines)
    }

    private static let ink = NSColor(Style.ink)
    private static let dim = NSColor(Style.dim)
    private static let said = NSColor(Style.ink.opacity(0.92))
    /// A marker's light: the text on it stays as it is.
    private static let marker = NSColor(Style.light.opacity(0.24))
}

private extension NSAttributedString.Key {
    /// The name that opens a turn.
    static let turn = NSAttributedString.Key("undertone.turn")
    /// Highlighted by the owner, in this colour.
    static let marker = NSAttributedString.Key("undertone.marker")
}

/// Draws the marker behind the words and nothing else: a plain background goes on to the page's edge where a line turns, and fills the space between lines.
private final class MarkerLayout: NSLayoutManager {
    override func drawBackground(forGlyphRange shown: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: shown, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let words = storage.string as NSString
        storage.enumerateAttribute(.marker, in: characterRange(forGlyphRange: shown, actualGlyphRange: nil)) { colour, range, _ in
            guard let colour = colour as? NSColor else { return }
            colour.setFill()
            enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { line, _, _, glyphs, _ in
                var part = NSIntersectionRange(self.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), range)
                while part.length > 0, words.character(at: NSMaxRange(part) - 1) == 32 { part.length -= 1 }
                guard part.length > 0 else { return }
                let place = self.boundingRect(forGlyphRange: self.glyphRange(forCharacterRange: part, actualCharacterRange: nil), in: container)
                NSBezierPath(roundedRect: NSRect(x: place.minX - 2, y: line.minY, width: place.width + 4, height: 19).offsetBy(dx: origin.x, dy: origin.y), xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}

final class NoteTextView: NSTextView {
    weak var text: NoteText?

    override func mouseDown(with event: NSEvent) {
        text?.left()
        // Comes back when the button is let go.
        super.mouseDown(with: event)
        text?.selected()
    }

    override func keyDown(with event: NSEvent) {
        super.keyDown(with: event)
        text?.left()
    }

    override func resignFirstResponder() -> Bool {
        text?.left()
        return super.resignFirstResponder()
    }

    override func copy(_ sender: Any?) {
        guard let words = text?.copied, !words.isEmpty else { return }
        Inserter.copy(words)
        text?.left()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        text?.left()
        if let menu, text?.canMark == true {
            let item = NSMenuItem(title: text?.isMarked == true ? String(localized: "Remove Highlight") : String(localized: "Highlight"), action: #selector(highlight), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        return menu
    }

    @objc func highlight() { text?.mark() }
}

struct NoteTextPane: NSViewRepresentable {
    let text: NoteText

    func makeNSView(context: Context) -> NoteTextView { text.view }
    func updateNSView(_ view: NoteTextView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoteTextView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

/// What can be done with the words selected, over them.
struct SelectionBar: View {
    static let height: CGFloat = 32
    let text: NoteText
    let chosen: NoteText.Chosen
    /// How wide the text is: the bar stays in it.
    let room: CGFloat
    @State private var width: CGFloat = 200

    var body: some View {
        HStack(spacing: 0) {
            if text.canMark {
                choice(chosen.marked ? "Remove Highlight" : "Highlight", "highlighter") { text.mark() }
                Rectangle().fill(Style.ink.opacity(0.14)).frame(width: 1, height: 16)
            }
            choice("Copy", "doc.on.doc") { text.view.copy(nil) }
        }
        .frame(height: Self.height)
        .background(Capsule().fill(Style.raised))
        .overlay { Capsule().strokeBorder(Style.ink.opacity(0.12)) }
        .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .offset(x: min(max(0, chosen.middle - width / 2), max(0, room - width)), y: chosen.top)
    }

    private func choice(_ title: LocalizedStringKey, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(Steady())
    }
}
