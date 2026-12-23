import SwiftUI
import UndertoneCore

/// ⌘K, over whatever is open: one field for everything Undertone keeps. The arrows go through what is found, Return opens it where it is.
struct SeekPanel: View {
    let desk: Desk
    @Bindable var seeker: Seeker
    @FocusState private var writing: Bool
    @Namespace private var lit
    /// Where the pointer was: rows that scroll under a still pointer do not take the light from the arrows.
    @State private var pointer = NSEvent.mouseLocation

    var body: some View {
        ZStack(alignment: .top) {
            Style.paper.opacity(0.72).contentShape(Rectangle()).onTapGesture { desk.seek(false) }.accessibilityHidden(true)
            VStack(spacing: 0) {
                field
                if !seeker.sections.isEmpty {
                    Rectangle().fill(Style.ink.opacity(0.1)).frame(height: 1)
                    list
                } else if seeker.ready, !seeker.query.isEmpty {
                    Rectangle().fill(Style.ink.opacity(0.1)).frame(height: 1)
                    Text("Nothing found").font(.system(size: 14)).foregroundStyle(Style.dim).frame(height: 88)
                }
            }
            .background(shape.fill(Style.raised))
            .clipShape(shape)
            .overlay { shape.strokeBorder(Style.ink.opacity(0.16), lineWidth: 1) }
            .frame(maxWidth: 640)
            .padding(.horizontal, 24)
            .padding(.top, NotePage.bar + 8)
            .padding(.bottom, 24)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .onAppear { DispatchQueue.main.async { writing = true } }
        .onChange(of: desk.library.entries.map(\.changed)) { desk.feed() }
        .onChange(of: desk.deleted.entries.map(\.url)) { desk.feed() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    private var field: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(Style.dim)
            TextField("", text: $seeker.query)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .focused($writing)
                .background(alignment: .leading) {
                    if seeker.query.isEmpty {
                        Text("Notes, slides, dictations, settings").font(.system(size: 18)).foregroundStyle(Style.dim).lineLimit(1).accessibilityHidden(true)
                    }
                }
                .onKeyPress(.downArrow) { seeker.step(1); return .handled }
                .onKeyPress(.upArrow) { seeker.step(-1); return .handled }
                .onSubmit { if let result = seeker.results.first(where: { $0.id == seeker.chosen }) { desk.open(result) } }
                .onExitCommand { desk.seek(false) }
                .accessibilityLabel(Text("Search Everywhere"))
            if !seeker.query.isEmpty { SymbolButton(symbol: "xmark", label: "Clear the search", small: true) { seeker.query = ""; writing = true } }
        }
        .padding(.leading, 18).padding(.trailing, 14)
        .frame(height: 54)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(seeker.sections) { section in
                        HStack(spacing: 8) {
                            Text(verbatim: section.kind.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Style.dim).frame(height: 15).accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 8)
                            if section.count > section.results.count {
                                Button { seeker.showAll(section.kind) } label: {
                                    Text("Show all \(section.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Style.dim).contentShape(Rectangle())
                                }
                                .buttonStyle(Steady())
                            }
                        }
                        .padding(.horizontal, 12).padding(.top, section.id == seeker.sections.first?.id ? 6 : 16).padding(.bottom, 4)
                        ForEach(section.results) { result in
                            SeekRow(result: result, on: seeker.chosen == result.id, copied: seeker.copied == result.id, lit: lit) { desk.open(result) }
                                .onHover { inside in
                                    guard inside, NSEvent.mouseLocation != pointer else { return }
                                    pointer = NSEvent.mouseLocation
                                    seeker.chosen = result.id
                                }
                                .id(result.id)
                        }
                    }
                }
                .padding(8)
                .background(OverlayScroller())
                .animation(Style.slide, value: seeker.chosen)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: seeker.chosen) { _, chosen in
                pointer = NSEvent.mouseLocation
                if let chosen { proxy.scrollTo(chosen) }
            }
        }
        // As tall as what was found, up to a point.
        .frame(maxHeight: min(520, seeker.sections.enumerated().reduce(16) { $0 + CGFloat($1.element.results.count) * Self.row + ($1.offset == 0 ? 25 : 35) }))
    }

    static let row: CGFloat = 50
}

/// What was found, with the words around it, and in small where it is.
private struct SeekRow: View {
    let result: Seeker.Result
    let on: Bool
    let copied: Bool
    let lit: Namespace.ID
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                mark.frame(width: 48, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(excerpt).font(.system(size: 14)).lineLimit(1)
                    Text(verbatim: result.line).font(.system(size: 12).monospacedDigit()).foregroundStyle(Style.dim).lineLimit(1)
                }
                Spacer(minLength: 8)
                if on || copied { Text(end).font(.system(size: 12)).foregroundStyle(Style.dim).fixedSize() }
            }
            .padding(.leading, 6).padding(.trailing, 12)
            .frame(height: SeekPanel.row)
            .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Style.chosen).matchedGeometryEffect(id: "lit", in: lit) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(Steady())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var end: LocalizedStringKey {
        if copied { return "Copied" }
        if case .dictation = result.place { return "Copy" }
        return "Open"
    }

    @ViewBuilder private var mark: some View {
        if case .note(_, _, let picture?) = result.place {
            ShotImage(path: picture, size: 160, fills: true)
                .frame(width: 48, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Style.ink.opacity(0.16), lineWidth: 1) }
                .environment(\.pictures, result.kind == .deleted ? Notes.deleted : Notes.folder)
        } else {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Style.dim)
        }
    }

    private var symbol: String {
        switch result.kind {
        case .recent, .notes: "doc.text"
        case .said: "text.quote"
        case .screens: "rectangle.on.rectangle"
        case .dictations: "mic"
        case .settings: "gearshape"
        case .deleted: "trash"
        }
    }

    /// From a few words before the first one found, so that it is in sight.
    private var excerpt: AttributedString {
        let flat = result.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let first = result.forms.compactMap { flat.range(of: $0, options: options)?.lowerBound }.min() ?? flat.startIndex
        let before = flat[..<first]
        let start = before.count > 24 ? before.split(separator: " ").suffix(3).first?.startIndex ?? first : flat.startIndex
        var out = AttributedString((start > flat.startIndex ? "…" : "") + String(flat[start...].prefix(200)))
        for form in result.forms {
            var from = out.startIndex
            while let found = out[from...].range(of: form, options: options) {
                out[found].font = .system(size: 14, weight: .semibold)
                from = found.upperBound
            }
        }
        return out
    }
}
