import AppKit
import SwiftUI
import UndertoneCore

/// A note, being taken or read again: its name, what is known of it, its shape, and the transcript with the shared screen beside it.
struct NotePage: View {
    /// The row of the window's buttons.
    static let bar: CGFloat = 52

    let note: NoteModel
    let desk: Desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pictures) private var pictures
    @State private var reading = Reading()
    /// Where a click in the shape or a turn of the pictures sends the transcript.
    @State private var target: Target?
    /// The picture of the part being read.
    @State private var current: String?
    /// The one turned to by hand, until reading goes on; and when.
    @State private var held: (path: String, since: Date)?
    /// The one under the pointer in the note's shape.
    @State private var peeked: String?
    /// The words have gone up under the header: the name is in the row at the top.
    @State private var scrolled = false
    /// How wide the page is, once it has been laid out.
    @State private var measured: CGFloat?
    /// The picture that was opened, before any other was turned to.
    @State private var from: String?
    @State private var copied = false
    @Namespace private var zoom

    struct Target: Equatable {
        var time: Double
        var picture: String?
        var count = 0
    }

    /// Among the deleted it is only read.
    private var gone: Bool { desk.shelf == .deleted }
    private var width: CGFloat { measured ?? desk.room - (desk.list && !desk.narrow ? desk.listWidth : 0) }
    /// The least at the sides of the page.
    private var edge: CGFloat { Self.edge(desk) }
    static func edge(_ desk: Desk) -> CGFloat { desk.narrow ? 24 : 40 }
    /// The widest the note is: its words, and the screen beside them when it has any.
    private var column: CGFloat { shots.isEmpty ? Self.words : Self.words + 40 + 480 }
    /// In a wider page the note stands in the middle, with the same room on both sides.
    private var margin: CGFloat { max(edge, ((width - column) / 2).rounded()) }
    static let words: CGFloat = 680
    private var shots: [MeetingTranscript.Shot] { note.transcript.shots }
    /// With no words there are only the pictures to show.
    private var wordless: Bool { note.transcript.lines.isEmpty && !note.recording }
    private var sheet: Bool { !shots.isEmpty && (desk.sheet || wordless) }
    /// There is room for the screen beside the words.
    private var beside: Bool { width >= 620 && !shots.isEmpty }
    private var companion: CGFloat { min(480, max(240, (width - 2 * margin - 40) * 0.42)) }
    private var spot: Desk.Spot? { desk.spot.flatMap { $0.file == note.file ? $0 : nil } }
    /// Words have come: from here on the figure is in the corner, and changes shape with the voices until the note ends.
    private var voiced: Bool { note.recording && !note.transcript.lines.isEmpty && !sheet }
    private var figureSize: CGFloat { desk.narrow ? 52 : 64 }
    private var beneath: Bool { scrolled && !sheet && !desk.narrow }
    private var opened: Int? { desk.slide.flatMap { path in shots.firstIndex { $0.path == path } } }

    /// The part being read comes before the first picture: that one waits, dimmed, and no chapter is lit. With all of the note on the page nothing is
    /// ahead of anything.
    private var ahead: Bool { peeked == nil && held == nil && current == nil && reading.partial }

    /// The picture beside the words: under the pointer, or turned to, or of the part being read.
    private var index: Int {
        let path = peeked ?? held?.path ?? current
        return path.flatMap { path in shots.firstIndex { $0.path == path } } ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            top
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(.horizontal, margin)
                    if sheet {
                        SlideSheet(transcript: note.transcript, margin: margin, zoom: zoom, opened: desk.slide) { show($0.path) }.transition(.opacity)
                    } else {
                        HStack(alignment: .top, spacing: 0) {
                            Transcript(note: note, figure: desk.figure, foot: voiced && !beside ? figureSize + 30 : 40, marks: spot?.forms ?? [], margin: margin, trailing: beside ? 24 : margin,
                                       target: target, current: $current, reading: reading, scrolled: $scrolled, fixed: gone, name: { desk.name($0, $1, in: note) },
                                       wide: max(120, min(Self.words, (beside ? width - companion - 16 - margin : width) - margin - (beside ? 24 : margin)))) { desk.mark($0, in: note) }
                            if beside {
                                SlideCompanion(shots: shots, index: index, ahead: ahead, zoom: zoom, away: desk.slide != nil, turn: turn) { show(shots[index].path) }
                                    .frame(width: companion)
                                    .padding(.top, 20)
                                    .padding(.leading, 16)  // the scroller's own
                                    .padding(.trailing, margin)
                                    .transition(.opacity)
                            }
                        }
                        .transition(.opacity)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if voiced {
                        HStack(spacing: 6) {
                        if desk.cast.count > 1 { VoiceMap(voices: desk.cast, speaking: desk.speaking?.id).transition(.opacity) }
                        FigureView(figure: desk.figure, lit: true).frame(width: figureSize, height: figureSize)
                            // Under it, in the room it leaves: the figure stays where it is, with a name or without.
                            .overlay(alignment: .bottom) {
                                ZStack {
                                    if let name = desk.speaking?.name {
                                        Text(verbatim: name).id(name).transition(.asymmetric(insertion: .opacity, removal: .identity))
                                    }
                                }
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(Style.dim)
                                .lineLimit(1).frame(maxWidth: figureSize + 24).fixedSize(horizontal: false, vertical: true)
                                .offset(y: desk.narrow ? 5 : 9)
                                .animation(Style.fade, value: desk.speaking?.name)
                            }
                        }
                            .animation(Style.fade, value: desk.cast.count)
                            .padding(.trailing, desk.narrow ? 14 : 28)
                            // Over the line about a call that is not heard, when it is there.
                            .padding(.bottom, note.call != nil && note.macSound == .waiting ? 70 : desk.narrow ? 12 : 22)
                            .transition(.opacity)
                    }
                }
                .animation(Style.fade, value: voiced)
                .onChange(of: note.recording) { desk.figure.level = 0 }
                .opacity(desk.slide == nil ? 1 : 0)
                .allowsHitTesting(desk.slide == nil)
                .accessibilityHidden(desk.slide != nil)
                if let opened {
                    SlideStage(transcript: note.transcript, index: opened, narrow: width < 620, zoom: zoom, turn: { turn(opened + $0) }, close: { show(nil) }).transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured = $0 }
        // A result of the search over everything: to its moment, and its picture; large when there are no words to stand beside.
        .task(id: spot) {
            guard let spot, let time = spot.time else { return }
            if wordless { desk.slide = spot.picture } else { go(time, spot.picture) }
        }
        .animation(reduceMotion ? Style.fade : Style.shape, value: beneath)
        .animation(Style.fade, value: shots.isEmpty)
        .modifier(SlideQuestion(desk: desk, note: note, fixed: gone))
        // However it is closed. Turned to another, the words go to where that one was; only looked at, they stay where they were, and a note being
        // taken goes on following what is said.
        .onChange(of: desk.slide) { old, new in
            if old == nil { from = new } else if new == nil, let shot = shots.first(where: { $0.path == old }), old != from, !sheet { go(shot.start, shot.path) }
        }
        // The words were scrolled on, and not by turning the pictures: the screen follows them again.
        .onChange(of: current) { if let held, Date().timeIntervalSince(held.since) > 0.9 { self.held = nil } }
    }

    private func show(_ path: String?) {
        withAnimation(reduceMotion ? Style.fade : Style.shape) { desk.slide = path }
    }

    private func turn(_ index: Int) {
        guard shots.indices.contains(index) else { return }
        if desk.slide != nil { desk.slide = shots[index].path } else { go(shots[index].start, shots[index].path) }
    }

    private func go(_ time: Double, _ picture: String? = nil) {
        held = (picture ?? note.transcript.shot(at: time)?.path).map { ($0, Date()) }
        target = Target(time: time, picture: picture, count: (target?.count ?? 0) + 1)
    }

    // MARK: The row of buttons

    private var top: some View {
        HStack(spacing: 8) {
            if let opened {
                stage(opened)
            } else if note.recording {
                Clock(note: note)
                if beneath { name.padding(.leading, 8) }
                Spacer(minLength: 8)
                if let slides = note.slides { SlidesSwitch(on: slides, linked: note.linked, small: width < 440) { desk.actions.slides(!slides) } }
                pages
                stop(small: width < 400)
            } else if gone {
                if beneath { name.padding(.leading, max(0, margin - lead)) }
                Spacer(minLength: 8)
                pages
                if let file = note.file {
                    SymbolButton(symbol: "trash", label: "Move to the Mac’s Trash") { desk.discard([file]) }
                    PrimaryButton(title: "Put Back", isDefault: false) { desk.putBack(file) }
                }
            } else {
                if beneath { name.padding(.leading, max(0, margin - lead)) }
                Spacer(minLength: 8)
                if desk.canGoOn(note) {
                    Button { desk.resume(note) } label: {
                        SmallLabel {
                            Circle().fill(Style.record).frame(width: 8, height: 8)
                            if width >= 440 { Text("Resume") }
                        }
                    }
                    .accessibilityLabel("Resume")
                    .buttonStyle(PillPress())
                    .help("Go on recording in this note")
                    .padding(.trailing, 4)
                    // A slim window has no room for it: the Note menu has it too.
                    if width >= 440 {
                        SymbolButton(symbol: "arrow.down.doc", label: "Add Audio to the Note…") { desk.askAudio(into: note) }.disabled(desk.importing != nil)
                    }
                }
                pages
                if let file = note.file {
                    SymbolButton(symbol: note.pinned ? "pin.fill" : "pin", label: note.pinned ? "Unpin" : "Pin") { withAnimation(Style.slide) { desk.pin(note) } }
                    ShareLink(item: file) { ShareSymbol() }.buttonStyle(PillPress()).help("Share…")
                }
                SymbolButton(symbol: desk.copied ? "checkmark" : "doc.on.doc", label: desk.copied ? "Copied" : "Copy the note as Markdown") { desk.copy(note) }
                if let file = note.file { SymbolButton(symbol: "trash", label: "Delete") { desk.delete(file) } }
            }
        }
        .padding(.leading, lead)
        .padding(.trailing, 16)
        .frame(height: Self.bar)
    }

    /// Where the row begins: with the list away, after the window's own buttons.
    private var lead: CGFloat { desk.list ? edge : 122 }

    /// In the smallest window only its mark, never a word cut short.
    private func stop(small: Bool) -> some View {
        Button(action: desk.actions.stop) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).frame(width: 9, height: 9)
                if !small { Text("page.stop").font(.system(size: 13, weight: .semibold)).fixedSize() }
            }
            .foregroundStyle(Style.inverse)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Style.light))
            .contentShape(Capsule())
        }
        .buttonStyle(PillPress())
        .accessibilityLabel(Text("page.stop"))
        .help("End the note and save it (\(Shortcuts.shared.text(.note)))")
    }

    /// The note's name, once its own line has gone under: a click goes back up to it.
    private var name: some View {
        Button { target = Target(time: 0, count: (target?.count ?? 0) + 1); held = nil } label: {
            Text(verbatim: note.shownTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(Steady())
        .help("Back to the top")
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
    }

    /// Words or pictures. In a narrow window, and beside the switch that keeps the slides of a call, one button that says where it goes.
    @ViewBuilder private var pages: some View {
        if !shots.isEmpty, !wordless {
            if width < 620 || note.recording {
                SymbolButton(symbol: sheet ? "text.alignleft" : "square.grid.2x2", label: sheet ? "Show the text" : "Show the slides") { desk.toggleSheet() }
            } else {
                PageSwitch(slides: sheet, count: shots.count) { if $0 != desk.sheet { desk.toggleSheet() } }.padding(.trailing, 6)
            }
        }
    }

    /// Everything about the picture that is open, and nothing about the note.
    @ViewBuilder private func stage(_ index: Int) -> some View {
        let shot = shots[index]
        // What is recording says so whatever is on the page.
        let tight = note.recording && width < 620
        if note.recording { Clock(note: note).padding(.trailing, tight ? 0 : 6) }
        if !tight {
            HStack(spacing: 8) {
                Text("\(index + 1) of \(shots.count)").fontWeight(.semibold)
                Text(verbatim: MeetingTranscript.clock(shot.start)).foregroundStyle(Style.dim)
            }
            .font(.system(size: 14).monospacedDigit()).lineLimit(1).fixedSize()
        }
        Spacer(minLength: 8)
        if shots.count > 1 {
            SymbolButton(symbol: "chevron.left", label: "Previous slide") { turn(index - 1) }.disabled(index == 0)
            SymbolButton(symbol: "chevron.right", label: "Next slide") { turn(index + 1) }.disabled(index == shots.count - 1)
                .padding(.trailing, tight ? 0 : 8)
        }
        if !shot.text.isEmpty, !tight {
            SymbolButton(symbol: copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : "Copy Text") {
                Inserter.copy(shot.text.joined(separator: "\n"))
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            }
        }
        if !tight { SymbolButton(symbol: "arrow.up.forward.app", label: "Open in Preview") { NSWorkspace.shared.open(pictures.appendingPathComponent(shot.path)) } }
        if !gone, !tight { SymbolButton(symbol: "trash", label: "Delete Slide…") { desk.doubted = shot } }
        SymbolButton(symbol: "xmark", label: "Close") { show(nil) }
        if note.recording { stop(small: width < 460) }
    }

    // MARK: The header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !beneath {
                VStack(alignment: .leading, spacing: 0) {
                    TitleField(title: note.shownTitle, size: desk.narrow ? 17 : 28, start: desk.renames, fixed: gone, asked: { defer { desk.renamed = desk.renames }; return desk.renamed != desk.renames }) { desk.rename(note, to: $0) }
                    if !note.recording {
                        Button { desk.toggleDetails() } label: {
                            HStack(spacing: 6) {
                                Text(verbatim: summary).lineLimit(1).monospacedDigit()
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(desk.details ? 90 : 0))
                            }
                            .font(.system(size: 13)).foregroundStyle(Style.dim)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Steady())
                        .help(desk.details ? "Hide the details" : "Show the details")
                        .accessibilityLabel(Text("Details"))
                        .accessibilityValue(Text(verbatim: summary))
                        if desk.details {
                            NoteDetails(note: note)
                                .padding(.top, 10).padding(.bottom, 6)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                        }
                    }
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -10)))
            }
            if sheet {
                EmptyView()
            } else if note.recording {
                TimelineView(.periodic(from: note.started, by: 1)) { time in
                    // A minute from the start, so the first words do not fill it.
                    shape(max(60, note.duration(at: time.date)))
                }
            } else if !note.transcript.lines.isEmpty {
                shape(max(1, note.duration()))
            }
        }
        .padding(.top, desk.narrow || beneath ? 0 : 8)
    }

    private func shape(_ duration: Double) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            TraceBar(transcript: note.transcript, duration: duration, height: desk.narrow ? 18 : 24, reading: reading, shown: shots.isEmpty || ahead ? nil : shots[index].path,
                     peek: { peeked = $0.flatMap { note.transcript.shot(at: $0)?.path } }) { go($0) }
            if !beside, !shots.isEmpty { SlideThumb(shot: shots[index], zoom: zoom, away: desk.slide != nil) { show(shots[index].path) } }
        }
            .padding(.top, beneath ? 2 : desk.narrow ? 6 : 14)
            .padding(.bottom, desk.narrow ? 4 : 8)
    }

    private var summary: String {
        var parts: [String] = []
        if !note.untitled { parts.append(note.started.formatted(.dateTime.day().month(.wide).hour().minute())) }
        parts.append(Self.length(note.duration()))
        parts.append(String(localized: "\(note.transcript.words) words"))
        if !note.transcript.shots.isEmpty { parts.append(String(localized: "\(note.transcript.shots.count) slides")) }
        return parts.joined(separator: " · ")
    }

    /// "45 sec", "12 min", "1 hr, 5 min".
    static func length(_ seconds: Double) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(max(0, seconds.rounded())).formatted(.units(allowed: units, width: .abbreviated))
    }
}

/// That it records, and for how long: the only red there is.
private struct Clock: View {
    let note: NoteModel

    var body: some View {
        TimelineView(.periodic(from: note.started, by: 1)) { time in
            HStack(spacing: 8) {
                Circle().fill(Style.record).frame(width: 8, height: 8)
                Text(verbatim: MeetingTranscript.clock(note.duration(at: time.date))).font(.system(size: 13, weight: .medium).monospacedDigit())
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Recording a note"))
        }
        .fixedSize()
    }
}

/// The shared screens of the call, kept or not: the mark and the word turn green, as in the offer.
private struct SlidesSwitch: View {
    let on: Bool
    /// There is a call: without one it says what will be done.
    let linked: Bool
    /// Only the mark.
    let small: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: on ? "rectangle.fill.on.rectangle.fill" : "rectangle.on.rectangle")
                    .font(.system(size: 12, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                if !small { Text("Slides").font(.system(size: 13, weight: .medium)).fixedSize() }
            }
            .foregroundStyle(on ? Style.on : Style.dim)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.ink.opacity(hovering ? 0.13 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PillPress())
        .onHover { hovering = $0 }
        .animation(Style.fade, value: on)
        .animation(Style.fade, value: hovering)
        .accessibilityLabel(Text("Slides"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(Text(on ? "On" : "Off"))
        .help(!linked ? (on ? "When a call begins, its slides are kept in this note" : "Keep the slides of a call that begins later")
            : on ? "Keeping what is shared in the call. Click to stop." : "Keep what is shared in the call in this note")
    }
}

/// The share button, as the other symbols of the row.
private struct ShareSymbol: View {
    @State private var hovering = false

    var body: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Style.ink.opacity(hovering ? 1 : 0.7))
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.ink.opacity(hovering ? 0.13 : 0)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Style.fade, value: hovering)
            .accessibilityLabel(Text("Share…"))
    }
}

/// The note's name, written in place: Return or leaving it saves, Esc puts back what was there.
private struct TitleField: View {
    let title: String
    let size: CGFloat
    let start: Int
    let fixed: Bool
    let asked: () -> Bool
    let save: (String) -> Void
    @State private var written = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    /// Only words until a click: a field that is always there takes the keyboard by itself when the page comes.
    @State private var writing = false

    var body: some View {
        Group {
            if writing {
                TextField("", text: $written)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onAppear { DispatchQueue.main.async { focused = true } }
                    .onSubmit { focused = false }
                    .onExitCommand { written = title; focused = false }
                    .onChange(of: focused) { _, now in if !now { end() } }
                    .onDisappear { if writing { end() } }
            } else {
                Text(verbatim: title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture { begin() }
                    .allowsHitTesting(!fixed)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction { begin() }
            }
        }
            .font(.system(size: size, weight: .semibold))
            .tracking(size > 20 ? -0.4 : 0)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.ink.opacity(writing ? 0.08 : hovering && !fixed ? 0.06 : 0)))
            .padding(.horizontal, -8)
            .onHover { hovering = $0 }
            .animation(Style.fade, value: hovering)
            .onAppear { if asked() { begin() } }
            .onChange(of: start) { if asked() { begin() } }
            .help("Click to rename the note")
            .accessibilityLabel(Text("Name of the note"))
            .accessibilityValue(Text(verbatim: title))
    }

    private func begin() {
        guard !fixed else { return }
        written = title
        writing = true
    }

    private func end() {
        writing = false
        let new = written.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty, new != title { save(new) }
    }
}

/// The front matter of the note, in words, with what the owner wrote in it under its own keys; and who is in it, each known voice
/// with its body.
private struct NoteDetails: View {
    let note: NoteModel

    private var people: [VoiceBook.Person] {
        let names = Set(note.transcript.speakers.map(\.label))
        return VoiceNames.shared.book.people.filter { names.contains($0.name) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 7) {
                row("Status", state)
                row("Started", moment(note.started))
                // Without front matter the end is only a guess.
                if let ended = note.saved == nil ? note.ended : note.saved?.ended { row("Ended", moment(ended)) }
                row("Voices", voices)
                if let tags = note.saved?.tags, !tags.isEmpty { row("Tags", tags.joined(separator: ", ")) }
                ForEach(note.saved?.fields.filter { !SavedNote.ownKeys.contains($0.key) && !["tags", "tag"].contains($0.key) } ?? []) { field in
                    line(Text(verbatim: field.key), field.value)
                }
                if let file = note.file { row("File", file.lastPathComponent) }
            }
            .font(.system(size: 13))
            if !people.isEmpty {
                HStack(spacing: 20) {
                    ForEach(people.prefix(5), id: \.name) { person in
                        VStack(spacing: 4) {
                            VoiceprintView(prints: person.prints).frame(width: 64, height: 64)
                            Text(verbatim: person.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }
                        .frame(maxWidth: 88)
                    }
                }
            }
        }
    }

    private var state: String {
        note.saved?.open == true ? String(localized: "Interrupted: Undertone closed before the end") : String(localized: "Complete")
    }

    private var voices: String {
        // "Marco, Sara and you": a capital only at the head of the list.
        let names = note.transcript.speakers.enumerated().map { $0.element == .me && $0.offset > 0 ? $0.element.shown.localizedLowercase : $0.element.shown }
        return names.isEmpty ? String(localized: "None") : names.formatted(.list(type: .and))
    }

    private func moment(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()) }

    private func row(_ name: LocalizedStringKey, _ value: String) -> some View { line(Text(name), value) }

    private func line(_ name: Text, _ value: String) -> some View {
        GridRow {
            name.foregroundStyle(Style.dim)
            Text(verbatim: value).monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: The transcript

/// The part of a note on screen. On its own, so that scrolling draws the note's shape again and nothing else of the page.
@Observable @MainActor
final class Reading {
    /// In seconds; nil when all of the note is on the page.
    private(set) var span: ClosedRange<Double>?
    /// Whether there is a part: the page asks only this, which hardly ever changes.
    private(set) var partial = false

    func set(_ new: ClosedRange<Double>?) {
        if span != new { span = new }
        if partial != (new != nil) { partial = new != nil }
    }
}

/// What was said, as it was said. While the note is taken
/// it follows the words only at the end: scrolled back it stays, and a button says there is new text below.
private struct Transcript: View {
    let note: NoteModel
    let figure: Figure
    /// Left empty under the last words.
    let foot: CGFloat
    /// The words of the search result that led here.
    let marks: [String]
    let margin: CGFloat
    let trailing: CGFloat
    let target: NotePage.Target?
    @Binding var current: String?
    let reading: Reading
    @Binding var scrolled: Bool
    /// Only read: a voice is not a button.
    let fixed: Bool
    let name: (Int, String) -> Void
    /// How wide the words are.
    let wide: CGFloat
    /// Writes sentences with other marks in them.
    let mark: ([String: String]) -> Void

    @State private var text = NoteText()
    @State private var viewport: CGSize = .zero
    @State private var contentHeight: CGFloat = 0
    @State private var following = true
    @State private var unseen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated private static let scroll = "transcript"
    private static let end = "end"

    var body: some View {
        let beats = beats
        let rows = text.lay(beats, words: marks, width: wide)
        let tall = rows.reduce(0) { $0 + $1.height }
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy: the rows have to be exactly where the text has them, and they are empty.
                VStack(alignment: .leading, spacing: 0) {
                    if !note.preface.isEmpty { Preface(text: note.preface).padding(.bottom, 22) }
                    Places(rows: rows, version: text.version, fixed: fixed, learns: note.saved == nil, name: name).equatable()
                }
                .background(alignment: .bottom) { pane(tall) }
                .overlay(alignment: .bottom) { bar(tall) }
                .animation(Style.fade, value: text.chosen)
                .frame(maxWidth: NotePage.words, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, margin)
                .padding(.trailing, trailing)
                .padding(.bottom, foot)
                .textSelection(.enabled)
                .background(OverlayScroller())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.scroll)) } action: { follow($0, proxy) }
                Color.clear.frame(height: 1).id(Self.end)
            }
            // Not padding: what is gone to stops here too, clear of the fade.
            .contentMargins(.top, 18, for: .scrollContent)
            .coordinateSpace(.named(Self.scroll))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0; read() }
            // The words go out under the header, not against an edge.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                    Color.black
                }
            }
            .onAppear { text.write = fixed ? nil : mark }
            .task {
                if note.recording { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
            .onChange(of: target) { _, target in
                guard let target else { return }
                let beat = target.picture.flatMap { path in beats.first { $0.shots.contains { $0.path == path } } } ?? beats.last { $0.start <= target.time } ?? beats.first
                guard let beat else { return }
                following = false
                withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.9)) { proxy.scrollTo(beat.id, anchor: .top) }
                // The name goes up into the row at the top on the way, and the page with it: once there, to the exact place.
                Task {
                    try? await Task.sleep(for: .seconds(0.6))
                    if self.target == target, !following { proxy.scrollTo(beat.id, anchor: .top) }
                }
            }
            .onChange(of: note.transcript, initial: true) { read() }
            .onChange(of: following) { read() }
            .onChange(of: note.recording) { read() }
            .onDisappear { reading.set(nil) }
            .overlay { if note.transcript.lines.isEmpty { empty } }
            .overlay(alignment: .bottom) {
                if unseen {
                    NewTextButton { toEnd(proxy, animated: true) }
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Style.shape, value: unseen)
            .onChange(of: note.transcript) { if note.recording && !following { unseen = true } }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let call = note.call, note.recording {
                TimelineView(.periodic(from: note.started, by: 1)) { time in
                    // Half a minute of a call with nothing from this Mac: the other side is likely not let in. Without a call silence is
                    // normal, a meeting in the room.
                    if note.macSound == .waiting, time.date.timeIntervalSince(note.callSince ?? note.started) >= 30 { MacSoundHint(app: call) }
                }
            }
        }
    }

    /// The page has moved: which stretches are on it. One look at the rows' known places, for all of them: a row that watched its own place would
    /// be asked at every frame, and there are hundreds.
    private func read() {
        let rows = text.rows, up = text.scrolled, high = viewport.height
        // What is gone to stops 18 down: what ends there has been read.
        var low = 0, past = rows.count
        while low < past {
            let middle = (low + past) / 2
            if rows[middle].top + rows[middle].height + up > 30 { past = middle } else { low = middle + 1 }
        }
        let first = low < rows.count ? low : nil
        let shots = note.transcript.shots
        // At the end of a note being taken, the last picture; else the last one shown before the stretch at the top.
        let picture = following && note.recording ? shots.last?.path : first.flatMap { shots.isEmpty ? nil : note.transcript.shot(at: rows[$0].beat.start)?.path }
        if picture != current { current = picture }
        guard !note.recording, let first, high > 0 else { return reading.set(nil) }
        var last = first
        while last + 1 < rows.count, rows[last + 1].top + up < high - 12 { last += 1 }
        let whole = first == 0 && last == rows.count - 1
        let from = rows[first].beat.start
        reading.set(whole ? nil : from...max(from, last + 1 < rows.count ? rows[last + 1].beat.start : note.duration()))
    }

    private func pane(_ tall: CGFloat) -> some View {
        NoteTextPane(text: text).frame(height: tall)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.scroll)).minY } action: { text.scrolled = $0; read() }
    }

    /// Of the text's size, so the bar's place is counted from the text's corner.
    private func bar(_ tall: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if let chosen = text.chosen { SelectionBar(text: text, chosen: chosen, room: wide).transition(.opacity) }
        }
        .frame(height: tall)
    }

    /// Smaller in a low window, so the words under it are always there.
    private var figureSize: CGFloat { min(160, max(48, viewport.height - (note.linked ? 130 : 180))) }

    /// Pictures shown after the last sentence join the last stretch's mark, rather than hang on an empty row; the next sentence
    /// takes them.
    private var beats: [MeetingTranscript.Beat] {
        var beats = note.transcript.beats
        if beats.count >= 2, let last = beats.last, last.lines.isEmpty {
            beats.removeLast()
            beats[beats.count - 1].shots += last.shots
        }
        return beats
    }

    /// The content moved or grew. Grown while at the end, it goes to the new end; moved with its size unchanged, the reader
    /// scrolled, and whether it now ends at the bottom of the page says whether to follow.
    private func follow(_ frame: CGRect, _ proxy: ScrollViewProxy) {
        let grew = abs(frame.height - contentHeight) > 0.5
        contentHeight = frame.height
        // Only when so much is left to read that taking the name away does not bring all of it into the page, and the name back.
        if frame.minY < -48, frame.height - viewport.height > 200 { if !scrolled { scrolled = true } } else if frame.minY > -4, scrolled { scrolled = false }
        if grew {
            if following && note.recording { toEnd(proxy, animated: false) }
            return
        }
        let atEnd = frame.maxY - viewport.height < 40
        if atEnd != following { following = atEnd }
        if atEnd && unseen { unseen = false }
    }

    private func toEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        following = true
        unseen = false
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.25) : nil) { proxy.scrollTo(Self.end, anchor: .bottom) }
    }

    @ViewBuilder private var empty: some View {
        if note.recording {
            VStack(spacing: 0) {
                // It hears the microphone: a word said shows at once that it is on, before the first one is read.
                FigureView(figure: figure, lit: true).frame(width: figureSize, height: figureSize)
                Text("Listening").font(.system(size: 17, weight: .semibold)).padding(.top, 12)
                Text("What you say, and what plays on this Mac, appears here as it's said.")
                    .font(.system(size: 13)).foregroundStyle(Style.dim).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 280).padding(.top, 4)
                if !note.linked {
                    Text(note.slides == true ? "If a call begins, it goes in this note, slides too." : "If a call begins, it goes in this note.")
                        .font(.system(size: 13)).foregroundStyle(Style.dim).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 280).padding(.top, 10)
                }
            }
            .padding(24)
        } else if note.preface.isEmpty {
            Text("Nothing was heard").font(.system(size: 14)).foregroundStyle(Style.dim)
        }
    }
}

/// What stands before the transcript, a summary above all: its headings, its lists and the marks inside a line.
private struct Preface: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(NoteMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let words):
                    Text(inline(words)).font(.system(size: level < 3 ? 17 : 15, weight: .semibold))
                        .padding(.top, 8).accessibilityAddTraits(.isHeader)
                case .item(let mark, let depth, let words):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: mark).monospacedDigit().foregroundStyle(Style.dim)
                        Text(inline(words))
                    }
                    .padding(.leading, CGFloat(depth) * 18)
                case .code(let words):
                    Text(verbatim: words).font(.system(size: 13, design: .monospaced))
                case .words(let words):
                    Text(inline(words))
                }
            }
        }
        .font(.system(size: 15))
        .lineSpacing(5)
        .foregroundStyle(Style.ink.opacity(0.8))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ words: String) -> AttributedString {
        guard var out = try? AttributedString(markdown: words, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(words) }
        // An agent may have written it: a link goes to the web or to a mail, not to a file or another app.
        for run in out.runs where run.link != nil && !["http", "https", "mailto"].contains(run.link?.scheme?.lowercased() ?? "") { out[run.range].link = nil }
        return out
    }
}

/// Where each stretch is in the text: what is scrolled to, and where its speaker's name is a button. Made again only when the text is
/// another: there are hundreds of them.
private struct Places: View, Equatable {
    let rows: [NoteText.Row]
    let version: Int
    let fixed: Bool
    let learns: Bool
    let name: (Int, String) -> Void

    nonisolated static func == (a: Places, b: Places) -> Bool { a.version == b.version && a.fixed == b.fixed && a.learns == b.learns }

    var body: some View {
        // Its own stack: compared as one view, the rows are not in the page's, and the space SwiftUI puts between them would push the text down.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.beat.id) { row in
                Color.clear.frame(height: row.height)
                    .overlay(alignment: .topLeading) {
                        // Over the name as the text has it: only its line under the pointer is seen.
                        if !fixed, row.beat.opens, let voice = row.beat.voice, !row.lines.isEmpty {
                            SpeakerName(speaker: row.beat.speaker, voice: voice, learns: learns, name: name).offset(y: row.name.minY)
                        }
                    }
            }
        }
    }
}

/// Who speaks. A voice of the others is a button: a click asks who it is, with the voices already known to choose from.
private struct SpeakerName: View {
    let speaker: MeetingTranscript.Speaker
    let voice: Int?
    /// The voice is still at hand, so its name teaches it; in a note read again only the label changes.
    let learns: Bool
    let name: (Int, String) -> Void
    @State private var asking = false
    @State private var written = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if let voice {
            Button { asking = true } label: { label.foregroundStyle(.clear).underline(hovering || asking, color: Style.ink) }
                .buttonStyle(Steady())
                .onHover { hovering = $0 }
                .help("Name This Voice")
                .popover(isPresented: $asking, arrowEdge: .bottom) { question(voice) }
        } else {
            label
        }
    }

    private var label: Text { Text(verbatim: speaker.shown).font(.system(size: 13, weight: .semibold)) }

    private var known: [VoiceBook.Person] { VoiceNames.shared.book.people.filter { speaker != .named($0.name) } }

    private func question(_ voice: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Who is speaking?").font(.system(size: 15, weight: .semibold))
            NameField(name: $written, active: focused, key: nil, large: true)
                .focused($focused)
                .onSubmit { choose(written, voice) }
            if learns {
                Text("A voiceprint is biometric data. It stays on this Mac. Ask the person first.")
                    .font(.system(size: 12)).foregroundStyle(Style.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !known.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(known.prefix(6), id: \.name) { person in
                        KnownRow(person: person) { choose(person.name, voice) }
                    }
                }
                .padding(.horizontal, -8)
            }
        }
        .frame(width: 240)
        .padding(16)
        // Larger than the popover, so its arrow is of the same paper.
        .background { Style.paper.padding(-40) }
        .foregroundStyle(Style.ink)
        .onAppear {
            if case .named(let name) = speaker { written = name } else { written = "" }
            focused = true
        }
    }

    private func choose(_ person: String, _ voice: Int) {
        asking = false
        if !person.trimmingCharacters(in: .whitespaces).isEmpty { name(voice, person) }
    }

    private struct KnownRow: View {
        let person: VoiceBook.Person
        let choose: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: choose) {
                HStack(spacing: 10) {
                    VoiceprintView(prints: person.prints).frame(width: 32, height: 32).allowsHitTesting(false)
                    Text(verbatim: person.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.ink.opacity(hovering ? 0.13 : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(Steady())
            .onHover { hovering = $0 }
            .animation(Style.fade, value: hovering)
        }
    }
}

/// Over the end of the transcript while it is scrolled back and more was said: one click to the end.
private struct NewTextButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold))
                Text("New text").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Style.inverse)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Style.light))
            .contentShape(Capsule())
        }
        .buttonStyle(PillPress())
        .shadow(color: .black.opacity(0.4), radius: 12, y: 5)
        .help("Go to the end of the transcript")
        .keyboardShortcut(.downArrow, modifiers: .command)
    }
}

/// Under the transcript: the call is on but none of it comes from this Mac's sound.
private struct MacSoundHint: View {
    let app: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nothing heard from \(app) yet.").font(.system(size: 13)).foregroundStyle(Style.dim)
            QuietButton(title: "Allow System Audio Recording…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") { NSWorkspace.shared.open(url) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Style.paper)
    }
}

/// Everybody heard in the note so far, small, in the order they came, beside the figure of who is speaking: that one is lit.
private struct VoiceMap: View {
    static let most = 6
    let voices: [HeardVoice]
    let speaking: Int?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(voices.suffix(Self.most)) { voice in
                VoiceprintView(prints: voice.prints).frame(width: 26, height: 26)
                    .opacity(voice.id == speaking ? 1 : 0.42)
                    .help(Text(verbatim: voice.name ?? ""))
                    .transition(.opacity)
            }
        }
        .fixedSize()
        .animation(Style.fade, value: speaking)
        .accessibilityElement()
        .accessibilityLabel(Text("Voices in this note"))
        .accessibilityValue(Text(verbatim: voices.compactMap(\.name).joined(separator: ", ")))
    }
}

/// Asks before a slide is deleted, from wherever on the page it was chosen.
private struct SlideQuestion: ViewModifier {
    @Bindable var desk: Desk
    let note: NoteModel
    /// A deleted note is only read.
    let fixed: Bool

    private var asking: Binding<Bool> {
        Binding(get: { desk.doubted != nil }, set: { if !$0 { desk.doubted = nil } })
    }

    private var discard: (@MainActor @Sendable (MeetingTranscript.Shot) -> Void)? {
        if fixed { return nil }
        return { [desk] (shot: MeetingTranscript.Shot) in desk.doubted = shot }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.discardShot, discard)
            .alert("Delete this slide?", isPresented: asking, presenting: desk.doubted) { shot in
                Button("Delete", role: .destructive) { desk.delete(shot, from: note) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The picture and the text read in it are deleted right away. This can’t be undone. What was said stays in the note.")
            }
    }
}
