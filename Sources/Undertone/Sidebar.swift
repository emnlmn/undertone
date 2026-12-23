import AppKit
import SwiftUI
import UndertoneCore

/// The left of the window. The notes are home; the deleted ones and the settings are one step in, each with the way back in the place
/// where "New Note" was, and slide in from the side they are on.
struct Sidebar: View {
    @Bindable var desk: Desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch desk.shelf {
            case .notes: NotesShelf(desk: desk).transition(side(.leading))
            case .deleted: DeletedShelf(desk: desk).transition(side(.trailing))
            case .settings: SettingsShelf(desk: desk).transition(side(.trailing))
            }
        }
        .padding(.top, NotePage.bar)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    private func side(_ edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .offset(x: edge == .leading ? -40 : 40).combined(with: .opacity)
    }
}

/// Every note: how to begin one or the one being taken, the search with its filters, the list, and at the foot the two other places.
private struct NotesShelf: View {
    @Bindable var desk: Desk
    @Namespace private var lit
    @FocusState private var searching: Bool

    var body: some View {
        let groups = desk.library.groups(desk.query, desk.filter, but: desk.live?.file)
        // Read here: the rows are made later, and what they read is not watched.
        let open = desk.note?.file
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                top
                search
                if !desk.filter.isEmpty { tokens.transition(.opacity) }
            }
            .padding(.horizontal, 12)
            Rows(desk: desk) {
                ForEach(groups) { group in
                    Text(verbatim: group.title)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Style.dim)
                        .padding(.leading, 12).padding(.top, group.id == groups.first?.id ? 4 : 20).padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.entries) { entry in
                        NoteRow(entry: entry, on: open == entry.url, lit: lit, query: desk.query) { desk.open(entry) }
                            .contextMenu { menu(entry) }
                            .id(entry.url)
                    }
                }
            }
            .overlay { if groups.isEmpty, desk.library.ready { nothing } }
            NoticeLine(desk: desk)
            foot
        }
        .animation(Style.fade, value: desk.filter)
        .onChange(of: desk.searches) { answer() }
        .onAppear(perform: answer)
    }

    private func answer() {
        guard desk.searched != desk.searches else { return }
        desk.searched = desk.searches
        // On the next turn: a field that has just come cannot have the keyboard yet.
        DispatchQueue.main.async { searching = true }
    }

    /// One place for both: the note being taken stands where it was started.
    @ViewBuilder private var top: some View {
        if let live = desk.live {
            Button { desk.show(live) } label: {
                TimelineView(.periodic(from: live.started, by: 1)) { time in
                    BarLabel(title: live.untitled ? String(localized: "Recording") : live.title, strong: true,
                             end: MeetingTranscript.clock(live.duration(at: time.date))) {
                        Circle().fill(Style.record).frame(width: 9, height: 9)
                    }
                }
                .modifier(BarRow(on: desk.note === live, lit: lit))
            }
            .buttonStyle(Steady())
            .accessibilityAddTraits(desk.note === live ? .isSelected : [])
        } else {
            Button(action: desk.actions.start) {
                BarLabel(title: String(localized: "New Note"), end: Shortcuts.shared.text(.note), key: true) { Image(systemName: "plus") }
                    .modifier(BarRow(on: false, lit: lit))
            }
            .buttonStyle(Steady())
            .help("Start recording a note")
        }
    }

    // MARK: Finding

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Style.dim)
            TextField("", text: $desk.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searching)
                .background(alignment: .leading) {
                    if desk.query.isEmpty { Text("Search").font(.system(size: 13)).foregroundStyle(Style.dim).accessibilityHidden(true) }
                }
                .onExitCommand { desk.query = ""; searching = false }
                .onKeyPress(.downArrow) { searching = false; desk.step(1); return .handled }
                .accessibilityLabel(Text("Search the notes"))
            if !desk.query.isEmpty {
                Button { desk.query = "" } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(Steady()).foregroundStyle(Style.dim)
                    .accessibilityLabel(Text("Clear the search"))
            }
            Menu { FilterMenu(desk: desk) } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(desk.filter.isEmpty ? Style.dim : Style.inverse)
                    .frame(width: 24, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Style.light.opacity(desk.filter.isEmpty ? 0 : 1)))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(Steady()).menuIndicator(.hidden).fixedSize()
            .help("Filter the notes")
            .accessibilityLabel(Text("Filter the notes"))
        }
        .padding(.leading, 11).padding(.trailing, 5)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Style.ink.opacity(searching ? 0.13 : 0.08)))
        .contentShape(Rectangle())
        .onTapGesture { searching = true }
        .animation(Style.fade, value: searching)
    }

    /// What the list is narrowed to, each with its way out.
    private var tokens: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let kind = desk.filter.kind { Token(text: kind.name) { desk.filter.kind = nil } }
                if desk.filter.slides { Token(text: String(localized: "With Slides")) { desk.filter.slides = false } }
                if let person = desk.filter.person { Token(text: person) { desk.filter.person = nil } }
                if let tag = desk.filter.tag { Token(text: "#" + tag) { desk.filter.tag = nil } }
            }
        }
        .frame(height: 26)
        // More than fit go on under the edge: they go out in a fade.
        .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16) } }
        .padding(.trailing, -12)
    }

    private struct Token: View {
        let text: String
        let remove: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: remove) {
                HStack(spacing: 6) {
                    Text(verbatim: text).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(hovering ? 1 : 0.6)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Style.chosen))
                .contentShape(Capsule())
            }
            .buttonStyle(PillPress())
            .onHover { hovering = $0 }
            .accessibilityLabel(Text("Remove the filter \(text)"))
        }
    }

    private var nothing: some View {
        VStack(spacing: 4) {
            if desk.query.isEmpty, desk.filter.isEmpty {
                Text("No notes yet").font(.system(size: 14, weight: .medium))
                Text("They stay on this Mac, as Markdown files.").font(.system(size: 13)).foregroundStyle(Style.dim)
            } else {
                Group { if desk.query.isEmpty { Text("No note like this") } else { Text("Nothing with “\(desk.query)”") } }
                    .font(.system(size: 14, weight: .medium)).lineLimit(2)
                if desk.filter.isEmpty {
                    Text("Search reads what was said, names and shared screens.").font(.system(size: 13)).foregroundStyle(Style.dim)
                } else {
                    QuietButton(title: "Clear the Filters") { desk.filter = .init() }.padding(.top, 8)
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
    }

    private var foot: some View {
        HStack(spacing: 4) {
            Button { desk.open(settings: nil) } label: {
                BarLabel(title: String(localized: "Settings")) { Image(systemName: "gearshape") }.modifier(BarRow(on: false, lit: lit, height: 36))
            }
            .buttonStyle(Steady())
            Button { desk.go(.deleted) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash").font(.system(size: 14, weight: .medium))
                    if !desk.deleted.entries.isEmpty {
                        Text(verbatim: "\(desk.deleted.entries.count)").font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Style.dim)
                            .contentTransition(.numericText())
                    }
                }
                .modifier(BarRow(on: false, lit: lit, height: 36))
            }
            .buttonStyle(Steady())
            .fixedSize()
            .help("Recently Deleted")
            .accessibilityLabel(Text("Recently Deleted"))
        }
        .animation(Style.fade, value: desk.deleted.entries.count)
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    @ViewBuilder private func menu(_ entry: NoteLibrary.Entry) -> some View {
        Button(entry.note.pinned ? "Unpin" : "Pin") { desk.pin(entry) }
        Button("Rename") { desk.open(entry); desk.beginRename() }
        Divider()
        Button("Copy as Markdown") { if let text = try? String(contentsOf: entry.url, encoding: .utf8) { Inserter.copy(text) } }
        ShareLink(item: entry.url) { Text("Share…") }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
        Divider()
        Button("Delete", role: .destructive) { desk.delete(entry.url) }
    }
}

/// Which notes to show, with how many there are of each; only what can be found is offered.
private struct FilterMenu: View {
    @Bindable var desk: Desk

    var body: some View {
        ForEach(NoteLibrary.Filter.Kind.allCases, id: \.self) { kind in
            Toggle(String("\(kind.name) (\(desk.library.count(.init(kind: kind))))"), isOn: is_(\.kind, kind))
        }
        Toggle(String("\(String(localized: "With Slides")) (\(desk.library.count(.init(slides: true))))"), isOn: $desk.filter.slides)
        let people = desk.library.people, tags = desk.library.tags
        if !people.isEmpty {
            Divider()
            Section("People") {
                ForEach(people, id: \.self) { person in Toggle(String("\(person) (\(desk.library.count(.init(person: person))))"), isOn: is_(\.person, person)) }
            }
        }
        if !tags.isEmpty {
            Divider()
            Section("Tags") {
                ForEach(tags, id: \.self) { tag in Toggle(String("\(tag) (\(desk.library.count(.init(tag: tag))))"), isOn: is_(\.tag, tag)) }
            }
        }
        if !desk.filter.isEmpty {
            Divider()
            Button("Clear the Filters") { desk.filter = .init() }
        }
    }

    private func is_<Value: Equatable>(_ part: WritableKeyPath<NoteLibrary.Filter, Value?>, _ value: Value) -> Binding<Bool> {
        Binding { desk.filter[keyPath: part] == value } set: { desk.filter[keyPath: part] = $0 ? value : nil }
    }
}

extension NoteLibrary.Filter.Kind {
    var name: String {
        switch self {
        case .conversations: String(localized: "Conversations")
        case .alone: String(localized: "Just You")
        }
    }
}

/// The notes deleted in the last 30 days, the last one first, with the days each has left.
private struct DeletedShelf: View {
    let desk: Desk
    @Namespace private var lit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackRow(desk: desk).padding(.horizontal, 12)
            ShelfTitle("Recently Deleted")
            Rows(desk: desk) {
                ForEach(desk.deletedNewestFirst) { entry in
                    NoteRow(entry: entry, on: desk.gone?.file == entry.url, lit: lit, left: Self.left(entry)) { desk.open(entry) }
                        .contextMenu {
                            Button("Put Back") { desk.putBack(entry.url) }
                            Divider()
                            Button("Move to the Mac’s Trash", role: .destructive) { desk.discard([entry.url]) }
                        }
                        .id(entry.url)
                }
            }
            NoticeLine(desk: desk).padding(.bottom, 8)
        }
    }

    static func left(_ entry: NoteLibrary.Entry) -> Int {
        max(1, Notes.keptDays - Int(Date().timeIntervalSince(entry.added) / 86_400))
    }
}

/// The settings' pages, in the place of the notes.
private struct SettingsShelf: View {
    let desk: Desk
    @Namespace private var lit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackRow(desk: desk)
            ShelfTitle("Settings").padding(.horizontal, -12)
            VStack(spacing: 2) {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    let on = desk.settings.page == page && !desk.narrow
                    Button { withAnimation(Style.slide) { desk.settings.page = page; desk.listing = false } } label: {
                        BarLabel(title: page.title) { Image(systemName: page.symbol) }.modifier(BarRow(on: on, lit: lit))
                    }
                    .buttonStyle(Steady())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer(minLength: 12)
            VoicesStatus(status: Voices.status).padding(.leading, 2).padding(.bottom, 10)
            HStack(spacing: 10) {
                MarkView(fill: 1, size: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Undertone").font(.system(size: 13, weight: .semibold))
                    Text("Version \(Updates.currentVersion)").font(.system(size: 12)).foregroundStyle(Style.dim)
                }
            }
            .padding(.leading, 12)
            .padding(.bottom, 20)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 12)
    }
}

// MARK: The parts

private struct ShelfTitle: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 17, weight: .semibold)).tracking(-0.2)
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Where "New Note" is among the notes. A note being taken goes on showing here.
private struct BackRow: View {
    let desk: Desk
    @Namespace private var lit

    var body: some View {
        Button { desk.go(.notes) } label: {
            Group {
                if let live = desk.live {
                    TimelineView(.periodic(from: live.started, by: 1)) { time in
                        HStack(spacing: 8) {
                            BarLabel(title: String(localized: "Notes"), end: MeetingTranscript.clock(live.duration(at: time.date))) { Image(systemName: "chevron.left") }
                            Circle().fill(Style.record).frame(width: 8, height: 8).accessibilityLabel(Text("Recording a note"))
                        }
                    }
                } else {
                    BarLabel(title: String(localized: "Notes")) { Image(systemName: "chevron.left") }
                }
            }
            .modifier(BarRow(on: false, lit: lit))
        }
        .buttonStyle(Steady())
        .help("Back to the notes")
    }
}

/// A list that scrolls under what is above it: it stops short of it, and goes out in a fade only when there is something above. The arrow
/// keys go through it.
private struct Rows<Content: View>: View {
    let desk: Desk
    @ViewBuilder let content: Content
    @State private var scrolled = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) { content }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                    .background(OverlayScroller())
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .named("rows")).minY < -1 } action: { scrolled = $0 }
            }
            .coordinateSpace(.named("rows"))
            .scrollBounceBehavior(.basedOnSize)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(scrolled ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                }
            }
            .padding(.top, 4)
            .animation(Style.fade, value: scrolled)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.upArrow) { step(-1, proxy) }
            .onKeyPress(.downArrow) { step(1, proxy) }
            .onChange(of: desk.shown?.file) { _, file in if let file { proxy.scrollTo(file) } }
        }
    }

    private func step(_ by: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !desk.narrow, let url = desk.step(by) else { return .ignored }
        proxy.scrollTo(url)
        return .handled
    }
}

/// What has just happened, and the way back from it.
private struct NoticeLine: View {
    let desk: Desk

    var body: some View {
        Group {
            switch desk.notice {
            case .deleted(let url):
                HStack(spacing: 10) {
                    Text("Note deleted").foregroundStyle(Style.dim)
                    Spacer(minLength: 0)
                    Button("Undo") { desk.putBack(url) }.buttonStyle(Steady()).fontWeight(.semibold)
                }
                .task(id: url) {
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled { withAnimation(Style.fade) { desk.notice = nil } }
                }
            case .problem(let words):
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("OK") { desk.notice = nil }.buttonStyle(Steady()).fontWeight(.semibold)
                }
            case nil: EmptyView()
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 24).padding(.vertical, 10).transition(.opacity)
        .frame(height: desk.notice == nil ? 0 : nil).clipped()
    }
}

/// A symbol, a name, and what there is at the end.
private struct BarLabel<Symbol: View>: View {
    let title: String
    var strong = false
    var end: String?
    var key = false
    @ViewBuilder let symbol: Symbol

    var body: some View {
        HStack(spacing: 10) {
            symbol.font(.system(size: 14, weight: .medium)).frame(width: 22)
            Text(verbatim: title).font(.system(size: 14, weight: strong ? .semibold : .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if let end { Text(verbatim: end).font(.system(size: 13, weight: key ? .bold : .regular).monospacedDigit()).foregroundStyle(Style.dim) }
        }
    }
}

private struct BarRow: ViewModifier {
    let on: Bool
    let lit: Namespace.ID
    var height: CGFloat = 40
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .frame(height: height)
            .background { RowLight(on: on, hovering: hovering, lit: lit) }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onHover { hovering = $0 }
    }
}

/// The warm light of the row open, which slides from one to the next; a fainter one under the pointer.
private struct RowLight: View {
    let on: Bool
    let hovering: Bool
    let lit: Namespace.ID

    var body: some View {
        if on {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Style.chosen).matchedGeometryEffect(id: "lit", in: lit)
        } else if hovering {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Style.ink.opacity(0.06))
        }
    }
}

private struct NoteRow: View {
    let entry: NoteLibrary.Entry
    let on: Bool
    let lit: Namespace.ID
    /// What is searched: the row says where it is.
    var query = ""
    /// The days a deleted note has left.
    var left: Int?
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: heading)
                    .font(.system(size: 14, weight: .medium)).lineLimit(1)
                    .foregroundStyle(Style.ink.opacity(on ? 1 : 0.88))
                if let excerpt {
                    HStack(spacing: 6) {
                        if let symbol = excerpt.symbol {
                            Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                                .accessibilityLabel(symbol == Self.screen ? Text("Shared screen") : symbol == "tag" ? Text("Tags") : Text("Voices"))
                        }
                        Text(excerpt.text).font(.system(size: 12)).lineLimit(1)
                    }
                    .foregroundStyle(Style.dim)
                }
                // The shape gets slimmer with the list, and goes before the time has to be cut.
                ViewThatFits(in: .horizontal) {
                    line(shape: 72)
                    line(shape: 48)
                    line(shape: nil)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: excerpt == nil ? 56 : 76)
            .background { RowLight(on: on, hovering: hovering, lit: lit) }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(Steady())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The words around what was searched, unless the name already has it: a list of results explains itself.
    private var excerpt: (text: AttributedString, symbol: String?)? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, !words.allSatisfy(heading.holds) else { return nil }
        func has(_ text: String) -> Bool { words.contains(where: text.holds) }
        let text: String, symbol: String?
        switch entry.note.transcript.match(query) {
        case .said(let line): (text, symbol) = (line.text, nil)
        case .slide(_, let line): (text, symbol) = (line, Self.screen)
        case nil:
            // Nobody said it: it is who spoke, or what the owner wrote in the file.
            if let who = entry.note.transcript.speakers.map(\.shown).first(where: has) { (text, symbol) = (who, "person.wave.2") }
            else if let tag = entry.note.tags.first(where: has) { (text, symbol) = (tag, "tag") }
            else if let line = entry.note.preface.split(separator: "\n").map(String.init).first(where: has) { (text, symbol) = (line, nil) }
            else { return nil }
        }
        guard let word = words.first(where: text.holds), let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        // From a word or two before it, so that it is in sight however slim the list.
        let start = text[..<found.lowerBound].split(separator: " ").suffix(2).first?.startIndex ?? found.lowerBound
        var out = AttributedString((start > text.startIndex ? "…" : "") + text[start..<found.lowerBound])
        var hit = AttributedString(text[found])
        hit.foregroundColor = Style.ink
        hit.font = .system(size: 12, weight: .semibold)
        out += hit + AttributedString(text[found.upperBound...].prefix(80))
        return (out, symbol)
    }

    private static let screen = "rectangle.on.rectangle"

    private func line(shape: CGFloat?) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: when).font(.system(size: 12).monospacedDigit()).foregroundStyle(Style.dim).lineLimit(1)
            // Said once in a row: the words found on a screen have the same mark.
            if !entry.note.transcript.shots.isEmpty, excerpt?.symbol != Self.screen {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 10, weight: .medium)).foregroundStyle(Style.dim)
                    .accessibilityLabel(Text("\(entry.note.transcript.shots.count) slides"))
            }
            Spacer(minLength: 0)
            if let shape {
                Trace(slices: entry.shape, above: Trace.above(entry.note.transcript.speakers), bar: 2)
                    .frame(width: shape)
                    .opacity(on || hovering ? 1 : 0.6)
            }
        }
        .frame(height: 16)
    }

    private var heading: String {
        if !entry.heading.isEmpty { return entry.heading }
        return entry.note.transcript.shots.isEmpty ? String(localized: "Nothing was heard") : String(localized: "Only slides")
    }

    /// The hour for the last two days, the day before; then how long.
    private var when: String {
        if let left { return String(localized: "\(left) days left") }
        let near = Calendar.current.isDateInToday(entry.date) || Calendar.current.isDateInYesterday(entry.date)
        let date = near ? entry.date.formatted(.dateTime.hour().minute()) : entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return "\(date) · \(NotePage.length(entry.note.duration))"
    }
}
