import AppKit
import SwiftUI
import UndertoneCore

extension String {
    /// As the search reads: whatever the case and the accents.
    func holds(_ word: String) -> Bool { range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
}

extension MeetingTranscript {
    /// The picture on the shared screen at `time`: each stays until the next one.
    func shot(at time: Double) -> Shot? { shots.last { $0.start <= time } }

    /// Where most of the words searched are together: in a sentence, or else on a shared screen.
    enum Match {
        case said(Line)
        case slide(Shot, String)
    }

    func match(_ query: String) -> Match? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        var best: Match?, most = 0
        /// Whether it has them all: there is nothing better to look for.
        func weigh(_ text: String, _ match: Match) -> Bool {
            let count = words.count { text.holds($0) }
            if count > most { (best, most) = (match, count) }
            return most == words.count
        }
        for line in lines where weigh(line.text, .said(line)) { return best }
        for shot in shots { for text in shot.text where weigh(text, .slide(shot, text)) { return best } }
        return best
    }

    /// Whoever spoke while the picture at `index` was shown, a turn each.
    func said(during index: Int) -> [(who: String, text: String)] {
        let from = shots[index].start, until = index + 1 < shots.count ? shots[index + 1].start : .infinity
        return turns.compactMap { turn in
            let text = turn.lines.filter { $0.start >= from && $0.start < until }.map(\.text).joined(separator: " ")
            return text.isEmpty ? nil : (turn.speaker.shown, text)
        }
    }
}

/// The screen beside the words: the picture that was up while the part being read was said. It changes as one reads, follows the pointer along the
/// note's shape, and a click makes it large. It is the only picture on the page.
struct SlideCompanion: View {
    static let pixels = 1000
    let shots: [MeetingTranscript.Shot]
    let index: Int
    /// Not up yet at the part being read.
    let ahead: Bool
    let zoom: Namespace.ID
    /// It is open large: here its place is kept, empty.
    let away: Bool
    let turn: (Int) -> Void
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let shot = shots[index]
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                ShotImage(path: shot.path, size: Self.pixels)
                    .modifier(PictureEdge(lit: hovering))
                    .matchedGeometryEffect(id: shot.path, in: zoom, isSource: !away)
                    .id(shot.path)
                    .transition(.opacity)
                    .opacity(ahead && !hovering ? 0.4 : 1)
            }
            .buttonStyle(Steady())
            .onHover { hovering = $0 }
            .help("Open")
            .accessibilityLabel(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
            .contextMenu { ShotMenu(shot: shot, open: open) }
            HStack(spacing: 2) {
                Text(verbatim: MeetingTranscript.clock(shot.start)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                if shots.count > 1 {
                    Text("\(index + 1) of \(shots.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Style.dim).padding(.leading, 6)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: "chevron.left", label: "Previous slide", small: true) { turn(index - 1) }.disabled(index == 0)
                    SymbolButton(symbol: "chevron.right", label: "Next slide", small: true) { turn(ahead ? 0 : index + 1) }.disabled(index == shots.count - 1)
                }
            }
            .frame(height: 24)
        }
        .animation(Style.fade, value: shot.path)
        .animation(Style.fade, value: ahead)
        .animation(Style.fade, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Shared screen"))
    }
}

/// The same, where there is no room beside the words: a small frame at the end of the note's shape.
struct SlideThumb: View {
    let shot: MeetingTranscript.Shot
    let zoom: Namespace.ID
    let away: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            ShotImage(path: shot.path, size: SlideCompanion.pixels, fills: true)
                .frame(width: 72, height: 45)
                .modifier(PictureEdge(lit: hovering, radius: 6))
                .matchedGeometryEffect(id: shot.path, in: zoom, isSource: !away)
                .id(shot.path)
                .transition(.opacity)
        }
        .buttonStyle(Steady())
        .onHover { hovering = $0 }
        .animation(Style.fade, value: hovering)
        .animation(Style.fade, value: shot.path)
        .help(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
        .accessibilityLabel(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
        .contextMenu { ShotMenu(shot: shot, open: open) }
    }
}

/// Every picture of the note at once, each over the first words said while it was shown.
struct SlideSheet: View {
    static let pixels = 640
    let transcript: MeetingTranscript
    let margin: CGFloat
    let zoom: Namespace.ID
    let opened: String?
    let open: (MeetingTranscript.Shot) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: margin > 30 ? 200 : 170, maximum: 340), spacing: 20, alignment: .top)], alignment: .leading, spacing: 28) {
                ForEach(Array(transcript.shots.enumerated()), id: \.element.path) { index, shot in
                    Tile(shot: shot, said: transcript.said(during: index).first, zoom: zoom, away: opened == shot.path) { open(shot) }
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, 18)
            .padding(.bottom, 40)
            .background(OverlayScroller())
        }
        .scrollBounceBehavior(.basedOnSize)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                Color.black
            }
        }
    }

    private struct Tile: View {
        let shot: MeetingTranscript.Shot
        let said: (who: String, text: String)?
        let zoom: Namespace.ID
        let away: Bool
        let open: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 8) {
                    Color.clear.aspectRatio(16 / 10, contentMode: .fit)
                        .overlay { ShotImage(path: shot.path, size: SlideSheet.pixels, fills: true) }
                        .modifier(PictureEdge(lit: hovering))
                        .matchedGeometryEffect(id: shot.path, in: zoom, isSource: !away)
                    (Text(verbatim: MeetingTranscript.clock(shot.start)).fontWeight(.semibold).monospacedDigit()
                        + Text(verbatim: said.map { "  " + $0.text } ?? "").foregroundColor(Style.dim))
                        .font(.system(size: 12)).lineSpacing(2).lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Steady())
            .onHover { hovering = $0 }
            .animation(Style.fade, value: hovering)
            .accessibilityLabel(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
            .contextMenu { ShotMenu(shot: shot, open: open) }
        }
    }
}

/// A picture is cut from the page by the faintest line, since a white screen on light paper has no edge of its own; brighter under the pointer.
private struct PictureEdge: ViewModifier {
    let lit: Bool
    var radius: CGFloat = 8

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Style.ink.opacity(lit ? 0.5 : 0.12), lineWidth: lit ? 1.5 : 1) }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ShotMenu: View {
    @Environment(\.pictures) private var pictures
    let shot: MeetingTranscript.Shot
    let open: () -> Void

    var body: some View {
        Button("Open", action: open)
        Button("Open in Preview") { NSWorkspace.shared.open(pictures.appendingPathComponent(shot.path)) }
        if !shot.text.isEmpty { Button("Copy Text") { Inserter.copy(shot.text.joined(separator: "\n")) } }
    }
}

/// A picture large, in the place of the page, with what was being said while it was shown and the text read in it, when there is any. What can be
/// done with it is in the row at the top. Esc, or a click beside it, goes back.
struct SlideStage: View {
    @Environment(\.pictures) private var pictures
    let transcript: MeetingTranscript
    let index: Int
    let narrow: Bool
    let zoom: Namespace.ID
    /// By one, back or on.
    let turn: (Int) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let shot = transcript.shots[index], said = transcript.said(during: index)
        VStack(alignment: .leading, spacing: 20) {
            ShotImage(path: shot.path, size: nil)
                .modifier(PictureEdge(lit: false))
                .matchedGeometryEffect(id: shot.path, in: zoom)
                .id(shot.path)
                .transition(.opacity)
                .frame(maxWidth: .infinity)
                // As large as it can be over a few lines of words; what is left is theirs.
                .layoutPriority(1)
                .onTapGesture(count: 2) { NSWorkspace.shared.open(pictures.appendingPathComponent(shot.path)) }
                .accessibilityLabel(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
            if !said.isEmpty || !shot.text.isEmpty {
                let columns = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20)) : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                ScrollView {
                    columns {
                        if !said.isEmpty {
                            column("Meanwhile", spacing: 12) {
                                ForEach(Array(said.enumerated()), id: \.offset) { _, turn in
                                    (Text(verbatim: turn.who).fontWeight(.semibold) + Text(verbatim: "  " + turn.text).foregroundColor(Style.ink.opacity(0.86)))
                                }
                            }
                        }
                        if !shot.text.isEmpty {
                            column("Text on the screen") { Text(verbatim: shot.text.joined(separator: "\n")).foregroundStyle(Style.ink.opacity(0.86)) }
                        }
                    }
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.vertical, 12)
                    .background(OverlayScroller())
                }
                .id(shot.path)
                .scrollBounceBehavior(.basedOnSize)
                .frame(minHeight: narrow ? 130 : 150, maxHeight: .infinity)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    }
                }
            }
        }
        .padding(.horizontal, narrow ? 24 : 40)
        .padding(.top, 4)
        .padding(.bottom, said.isEmpty && shot.text.isEmpty ? 32 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { Style.paper.onTapGesture(perform: close) }
        .animation(Style.fade, value: shot.path)
        // Only while the keyboard is here: in the search field the arrows move the caret.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.leftArrow) { turn(-1); return .handled }
        .onKeyPress(.rightArrow) { turn(1); return .handled }
    }

    private func column(_ title: LocalizedStringKey, spacing: CGFloat = 0, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Style.dim).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: spacing, content: content).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The note as words or as pictures, in the row at the top.
struct PageSwitch: View {
    let slides: Bool
    let count: Int
    let set: (Bool) -> Void
    @Namespace private var lit

    var body: some View {
        HStack(spacing: 0) {
            part(Text("Text"), on: !slides) { set(false) }
            part(Text("Slides") + Text(verbatim: "  \(count)").foregroundColor(Style.dim), on: slides) { set(true) }
        }
        .background(Capsule().fill(Style.ink.opacity(0.06)))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }

    private func part(_ name: Text, on: Bool, _ choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            name.font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(on ? Style.ink : Style.dim)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background { if on { Capsule().fill(Style.chosen).matchedGeometryEffect(id: "lit", in: lit) } }
                .contentShape(Capsule())
        }
        .buttonStyle(Steady())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A picture of the shared screen from the note's folder, read off the main thread: shrunk to `size` pixels on its long side
/// for the small frames, whole when `size` is nil. Read once and kept.
struct ShotImage: View {
    @Environment(\.pictures) private var pictures
    let path: String
    let size: Int?
    /// Cut to the frame it is given, rather than whole inside it.
    var fills = false
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: fills ? .fill : .fit)
            } else {
                Rectangle().fill(Style.ink.opacity(0.08)).aspectRatio(16 / 10, contentMode: .fit)
            }
        }
        // Large, it begins from the small one already here, so it never opens on an empty frame.
        .onAppear { if image == nil { image = ShotImages.shared.ready(pictures.appendingPathComponent(path)) } }
        .task(id: path) { image = await ShotImages.shared.image(pictures.appendingPathComponent(path), size: size) }
    }
}

@MainActor
private final class ShotImages {
    static let shared = ShotImages()
    private let cache = NSCache<NSString, NSImage>()

    init() { cache.totalCostLimit = 240 << 20 }

    /// Any size of it that is already read.
    func ready(_ url: URL) -> NSImage? {
        [0, SlideCompanion.pixels, SlideSheet.pixels].lazy.compactMap { self.cache.object(forKey: "\(url.path)@\($0)" as NSString) }.first
    }

    func image(_ url: URL, size: Int?) async -> NSImage? {
        let key = "\(url.path)@\(size ?? 0)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let size else { return NSImage(contentsOf: url) }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: size,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary)
            else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }.value
        if let image { cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4) }
        return image
    }
}
