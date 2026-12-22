import AppKit
import SwiftUI
import UndertoneCore

/// The note's window: what is being said, as it is said, and the note once it ends. A plain macOS window: the note's name and its
/// state in the title bar, its actions in the toolbar, the transcript as the whole content, in the system's light or dark.
/// It shows itself without taking the focus from the call; a click makes it the window in front. While it is open Undertone is
/// an app like the others, in the Dock and in ⌘⇥, so the note can be found again; closed, Undertone is back in the menu bar only.
@MainActor
final class NoteWindow: NSObject, NSWindowDelegate {
    struct Actions {
        var stop: () -> Void
        var resume: () -> Void
        var copy: () -> Void
        var reveal: () -> Void
        var slides: (Bool) -> Void
        /// Who a voice of the note is.
        var name: (Int, String) -> Void
    }

    private var window: NSWindow?

    /// Whether a note was shown, so it can be shown again: the open one, or the last one taken.
    var hasNote: Bool { window?.contentViewController != nil }

    /// Puts the note in the window; `front` brings it over the other windows, without taking the focus.
    func show(_ model: NoteModel, front: Bool = true, actions: Actions) {
        let window = self.window ?? Self.make()
        window.delegate = self
        self.window = window
        let controller = NSHostingController(rootView: NoteView(model: model, actions: actions))
        // The view's title, subtitle and toolbar become the window's own.
        controller.sceneBridgingOptions = [.title, .toolbars]
        let frame = window.frame
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        if front {
            Self.inDock(true)
            window.orderFrontRegardless()
        }
    }

    /// Brings the window back to the front, focused.
    func focus() {
        guard let window, window.contentViewController != nil else { return }
        Self.inDock(true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        Self.inDock(false)
    }

    func windowWillClose(_ notification: Notification) {
        Self.inDock(false)
    }

    /// In the Dock and ⌘⇥ while a note is open, in the menu bar only after.
    private static func inDock(_ on: Bool) {
        let policy: NSApplication.ActivationPolicy = on ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private static func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 360, height: 300)
        window.collectionBehavior = [.fullScreenAuxiliary]
        // The first time on the right of the screen, beside the call rather than over it; after, where it was left.
        if !window.setFrameUsingName("Note"), let screen = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: screen.maxX - window.frame.width - 20, y: screen.maxY - window.frame.height - 20))
        }
        window.setFrameAutosaveName("Note")
        return window
    }
}

// MARK: The view

private struct NoteView: View {
    let model: NoteModel
    let actions: NoteWindow.Actions
    @State private var now = Date()

    var body: some View {
        transcript
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let call = model.call, unheard { MacSoundHint(app: call) }
            }
            .frame(minWidth: 360, minHeight: 280)
            .background(Color(nsColor: .textBackgroundColor))
            .navigationTitle(model.title)
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    /// A note taken from a call that has heard nothing from this Mac in half a minute: the other side is likely not let in.
    /// Without a call, silence from the Mac is normal (a meeting in the room) and nothing is said.
    private var unheard: Bool {
        model.recording && model.macSound == .waiting && now.timeIntervalSince(model.started) >= 30
    }

    /// While it records, that it does and for how long; after, how long it was and how many words.
    private var subtitle: String {
        if model.recording {
            return String(localized: "Recording · ") + MeetingTranscript.clock(now.timeIntervalSince(model.started))
        }
        let ended = model.ended ?? now
        let minutes = max(1, Int((ended.timeIntervalSince(model.started) / 60).rounded()))
        let words = model.transcript.lines.filter(\.final).reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        return String(localized: "\(minutes) min · \(words) words")
    }

    /// The design's `on`: a switch that is on.
    private static let on = Color(red: 0.24, green: 0.86, blue: 0.55)

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.recording, let slides = model.slides {
            ToolbarItem(placement: .primaryAction) {
                // One button, two states, as a card's switch: off an empty frame and the word in grey; on the frame full and
                // the word in `on` green (the One Green Rule: the mark and the word, never a fill).
                Button { actions.slides(!slides) } label: {
                    Label("Slides", systemImage: slides ? "rectangle.fill.on.rectangle.fill" : "rectangle.on.rectangle")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(slides ? AnyShapeStyle(Self.on) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .animation(.easeOut(duration: 0.15), value: slides)
                .accessibilityValue(Text(slides ? "On" : "Off"))
                .help(slides ? "Keeping what is shared in the call. Click to stop." : "Keep what is shared in the call in this note")
            }
        }
        if model.recording {
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.stop) {
                    Label("Stop", systemImage: "stop.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help("End the note and save it (\(Shortcuts.shared.text(.note)))")
            }
        } else {
            if model.canResume {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: actions.resume) {
                        Label("Resume", systemImage: "record.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Go on recording in this note")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.copy) {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .help("Copy the note as Markdown")
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            if model.file != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: actions.reveal) {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    .help("Show the note's file in Finder")
                }
            }
        }
    }

    /// The transcript, with each picture of the shared screen as a small mark where it was shown, and every picture in a strip
    /// above. The two move together: a click on a frame of the strip scrolls the transcript to it, and the strip lights and
    /// centres the picture of the part being read. The transcript follows what is said only while it is at the end: scrolled
    /// back, it stays, and a button says there is new text below.
    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(beats.enumerated()), id: \.element.id) { index, beat in
                        BeatView(beat: beat, current: current, name: actions.name)
                            .padding(.top, index == 0 ? 0 : beat.opens ? 20 : 6)
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.leading, 36)
                .padding(.trailing, 24)
                .padding(.top, 20)
                .padding(.bottom, 28)
                .textSelection(.enabled)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.scroll)) } action: { frame in
                    follow(frame, proxy)
                }
                Color.clear.frame(height: 1).id(Self.end)
            }
            .scrollPosition(id: $top)
            .coordinateSpace(.named(Self.scroll))
            // Opened while it records: at the end once, the text still from the top while it is short.
            .task { if model.recording { proxy.scrollTo(Self.end, anchor: .bottom) } }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !model.transcript.shots.isEmpty {
                    Filmstrip(shots: model.transcript.shots, current: current) { path in
                        following = false
                        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.9)) {
                            if let beat = beats.first(where: { $0.shots.contains { $0.path == path } }) {
                                proxy.scrollTo(beat.id, anchor: .top)
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .overlay {
                if model.transcript.lines.isEmpty && model.transcript.shots.isEmpty { empty }
            }
            .overlay(alignment: .bottom) {
                if unseen {
                    NewTextButton { toEnd(proxy, animated: true) }
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: unseen)
            .onChange(of: model.transcript) {
                if model.recording && !following { unseen = true }
            }
        }
    }

    private static let scroll = "transcript"
    private static let end = "end"

    @State private var viewport: CGSize = .zero
    @State private var contentHeight: CGFloat = 0
    @State private var following = true
    @State private var unseen = false
    /// The first entry at the top of the window.
    @State private var top: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The picture of the part being read: the last one shown before the entry at the top of the window; at the end, the last.
    private var current: String? {
        let shots = model.transcript.shots
        guard let last = shots.last else { return nil }
        if following { return last.path }
        guard let top, let beat = beats.first(where: { $0.id == top }) else { return nil }
        return shots.last { $0.start <= beat.start }?.path
    }

    /// The stretches as shown: pictures shown after the last sentence join the last stretch's mark, rather than hang on an
    /// empty row of their own; the next sentence takes them.
    private var beats: [MeetingTranscript.Beat] {
        var beats = model.transcript.beats
        if beats.count >= 2, let last = beats.last, last.lines.isEmpty {
            beats.removeLast()
            beats[beats.count - 1].shots += last.shots
        }
        return beats
    }

    /// The content moved or grew. Grown while at the end, it goes to the new end; moved with its size unchanged, the reader
    /// scrolled, and whether it now ends at the bottom of the window says whether to follow.
    private func follow(_ frame: CGRect, _ proxy: ScrollViewProxy) {
        let grew = abs(frame.height - contentHeight) > 0.5
        contentHeight = frame.height
        if grew {
            if following && model.recording { toEnd(proxy, animated: false) }
            return
        }
        let atEnd = frame.maxY - viewport.height < 40
        if atEnd != following { following = atEnd }
        if atEnd && unseen { unseen = false }
    }

    private func toEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        following = true
        unseen = false
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
        } else {
            proxy.scrollTo(Self.end, anchor: .bottom)
        }
    }

    @ViewBuilder private var empty: some View {
        if model.recording {
            ContentUnavailableView {
                Label("Listening", systemImage: "waveform")
            } description: {
                Text("What you say, and what plays on this Mac, appears here as it's said.")
            }
        } else {
            ContentUnavailableView("Nothing was heard", systemImage: "waveform.slash")
        }
    }
}

/// A stretch of a turn: who and when over the turn's first stretch, then its sentences as one paragraph, firm sentences in
/// the label colour and the one still being read in the secondary colour. The pictures shown just before it hang in the
/// margin at its first line, as one mark however many they are, so the text reads on uncut.
private struct BeatView: View {
    let beat: MeetingTranscript.Beat
    let current: String?
    let name: (Int, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if beat.opens {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SpeakerName(speaker: beat.speaker, voice: beat.voice, name: name)
                    Text(MeetingTranscript.clock(beat.turnStart))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            paragraph
                .overlay(alignment: .topLeading) { if !beat.opens { mark } }
        }
        // At a turn's start the mark stands at the row of who speaks; within a turn, at the stretch's first line.
        .overlay(alignment: .topLeading) { if beat.opens { mark } }
        .accessibilityElement(children: .contain)
    }

    /// In the margin, its right edge 8 points from the text.
    @ViewBuilder private var mark: some View {
        if !beat.shots.isEmpty {
            ShotMark(shots: beat.shots, lit: beat.shots.contains { $0.path == current })
                .frame(width: 28, alignment: .trailing)
                .offset(x: -36)
        }
    }

    @ViewBuilder private var paragraph: some View {
        if beat.lines.isEmpty {
            Color.clear.frame(height: 18)
        } else {
            beat.lines.enumerated().reduce(Text("")) { text, item in
                text + Text((item.offset == 0 ? "" : " ") + item.element.text)
                    .foregroundColor(item.element.final ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
            }
            .font(.system(size: 14))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Who speaks. A voice of the others is a button: a click asks who it is, with the voices already known to choose from.
private struct SpeakerName: View {
    let speaker: MeetingTranscript.Speaker
    let voice: Int?
    let name: (Int, String) -> Void
    @State private var asking = false
    @State private var written = ""
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if let voice {
            Button { asking = true } label: {
                label.underline(hovering || asking)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .onHover { hovering = $0 }
            .help("Name This Voice")
            .popover(isPresented: $asking, arrowEdge: .bottom) { question(voice) }
        } else {
            label.foregroundStyle(speaker == .me ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
        }
    }

    private var label: Text {
        let text = switch speaker {
        case .me: Text("You")
        case .them: Text("Them")
        case .voice(let number): Text("Voice \(number)")
        case .named(let name): Text(verbatim: name)
        }
        return text.font(.subheadline.weight(.semibold))
    }

    private var known: [String] {
        VoiceNames.shared.book.people.map(\.name).filter { speaker != .named($0) }
    }

    private func question(_ voice: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Who is speaking?").font(.headline)
            TextField("Name", text: $written)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .focused($focused)
                .onSubmit { choose(written, voice) }
            Text("A voiceprint is biometric data. It stays on this Mac. Ask the person first.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 240, alignment: .leading)
            if !known.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(known.prefix(6), id: \.self) { person in
                        Button { choose(person, voice) } label: {
                            Label { Text(verbatim: person) } icon: { Image(systemName: "person.wave.2") }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .onAppear {
            if case .named(let name) = speaker { written = name } else { written = "" }
            focused = true
        }
    }

    private func choose(_ person: String, _ voice: Int) {
        asking = false
        if !person.trimmingCharacters(in: .whitespaces).isEmpty { name(voice, person) }
    }
}

/// Every picture of the shared screen, in a row under the toolbar: a frame and its time each. The picture of the part being
/// read is lit and the others are dimmed; the row slides to keep it in the middle. A click goes to the picture in the
/// transcript. A new picture comes in with a short rise. When the row is longer than the window, it fades out on the side
/// where it goes on, and a round arrow there turns it by a window's width.
private struct Filmstrip: View {
    let shots: [MeetingTranscript.Shot]
    let current: String?
    let select: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var row: CGRect = .zero
    @State private var width: CGFloat = 0

    private static let step: CGFloat = 82  // a frame, 72, and the gap after it, 10
    private static let inset: CGFloat = 16

    private var before: Bool { row.minX < -1 }
    private var after: Bool { row.maxX > width + 1 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(shots, id: \.path) { shot in
                        StripFrame(shot: shot, lit: current == nil || shot.path == current, shots: shots) { select(shot.path) }
                            .id(shot.path)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .animation(.spring(response: 0.35, dampingFraction: 0.82), value: shots.map(\.path))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("strip")) } action: { row = $0 }
            }
            .coordinateSpace(.named("strip"))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [before ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 56)
                    Color.black
                    LinearGradient(colors: [.black, after ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 56)
                }
                .animation(.easeOut(duration: 0.2), value: before)
                .animation(.easeOut(duration: 0.2), value: after)
            }
            .overlay(alignment: .leading) {
                if before {
                    StripArrow(forward: false) { turn(proxy, forward: false) }
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .trailing) {
                if after {
                    StripArrow(forward: true) { turn(proxy, forward: true) }
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: before)
            .animation(.easeOut(duration: 0.2), value: after)
            .onChange(of: current) { _, path in
                guard let path else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.9)) {
                    proxy.scrollTo(path, anchor: .center)
                }
            }
            .task {
                // Once the row is laid out: straight to the picture being read.
                try? await Task.sleep(for: .milliseconds(60))
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
        .frame(height: 76)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Shared screen"))
    }

    /// A window's width of frames on, less one, so the last frame seen is still there to keep one's place.
    private func turn(_ proxy: ScrollViewProxy, forward: Bool) {
        guard !shots.isEmpty else { return }
        let first = Int(((-row.minX - Self.inset) / Self.step).rounded(.up)).clamped(0, shots.count - 1)
        let page = max(1, Int(width / Self.step) - 1)
        let target = (forward ? first + page : first - page).clamped(0, shots.count - 1)
        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.9)) {
            proxy.scrollTo(shots[target].path, anchor: .leading)
        }
    }
}

/// The round arrow at an end of the filmstrip, over the frames, at the height of the pictures.
private struct StripArrow: View {
    let forward: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(Round())
        .scaleEffect(hovered ? 1.08 : 1)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .padding(.horizontal, 8)
        .padding(.bottom, 14)
        .help(forward ? "Later pictures" : "Earlier pictures")
        .accessibilityLabel(Text(forward ? "Later pictures" : "Earlier pictures"))
    }

    private struct Round: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26, *) {
                content.glassEffect(.regular.interactive(), in: Circle())
            } else {
                content
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            }
        }
    }
}

private extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), high) }
}

/// A frame of the filmstrip: a click goes to it in the transcript; a double click, or the button that shows under the
/// pointer, opens it large, with the others of the note on either side.
private struct StripFrame: View {
    let shot: MeetingTranscript.Shot
    let lit: Bool
    let shots: [MeetingTranscript.Shot]
    let action: () -> Void
    @State private var hovered = false
    @State private var opened = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ShotImage(path: shot.path, size: 240)
                    .frame(width: 72, height: 45)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(lit ? Color.primary.opacity(0.9) : Color(nsColor: .separatorColor), lineWidth: lit ? 1.5 : 1)
                    }
                    .overlay(alignment: .topTrailing) {
                        if hovered {
                            Button { opened = true } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 18, height: 18)
                                    .background(.black.opacity(0.6), in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .padding(3)
                            .help("Open")
                            .accessibilityLabel(Text("Open"))
                            .transition(.opacity)
                        }
                    }
                Text(MeetingTranscript.clock(shot.start))
                    .font(.system(size: 10, weight: lit ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(lit ? .primary : .secondary)
            }
            .opacity(lit || hovered ? 1 : 0.5)
            .scaleEffect(lit ? 1 : 0.94, anchor: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { opened = true })
        .onHover { hovered = $0 }
        .popover(isPresented: $opened, arrowEdge: .bottom) {
            SlideViewer(shots: shots, start: shots.firstIndex { $0.path == shot.path } ?? 0)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: lit)
        .animation(.easeOut(duration: 0.15), value: hovered)
        .help(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
        .accessibilityLabel(Text("Shared screen at \(MeetingTranscript.clock(shot.start))"))
        .accessibilityAddTraits(lit ? .isSelected : [])
        .contextMenu {
            Button("Open") { opened = true }
            Button("Open in Preview") { NSWorkspace.shared.open(Notes.folder.appendingPathComponent(shot.path)) }
            if !shot.text.isEmpty {
                Button("Copy Text") { ScreenText.copy(shot.text) }
            }
        }
    }
}

/// The pictures shown at one point of the transcript, as one mark in the margin: a glyph, and how many when more than one.
/// Faint, lit when it holds the picture of the part being read. A click opens them large, one at a time.
private struct ShotMark: View {
    let shots: [MeetingTranscript.Shot]
    let lit: Bool
    @State private var opened = false
    @State private var hovered = false

    var body: some View {
        Button { opened = true } label: {
            HStack(spacing: 2) {
                if shots.count > 1 {
                    Text(verbatim: "\(shots.count)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                }
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(lit || hovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: lit || hovered)
        .help(Text(label))
        .accessibilityLabel(Text(label))
        .popover(isPresented: $opened, arrowEdge: .bottom) { SlideViewer(shots: shots) }
    }

    private var label: String {
        shots.map { String(localized: "Shared screen at \(MeetingTranscript.clock($0.start))") }.joined(separator: ", ")
    }
}

/// A picture large, over the transcript: a click opens it in Preview. Under it, the text read in it, to select or copy.
/// Pictures shown at one point, large: one at a time, with arrows (and the arrow keys) when there are more. A click opens
/// the picture in Preview. Under it, the text read in it, to select or copy.
///
/// Its size is set once, from the screen, and holds while the picture loads and from one picture to the next: a popover that
/// changes size is moved again by the system, and on a small screen it would shift from side to side.
private struct SlideViewer: View {
    let shots: [MeetingTranscript.Shot]
    @State private var index: Int
    private let stage: CGSize

    init(shots: [MeetingTranscript.Shot], start: Int = 0) {
        self.shots = shots
        _index = State(initialValue: min(max(0, start), shots.count - 1))
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let width = min(620, screen.width - 120)
        stage = CGSize(width: width, height: min(width * 10 / 16, screen.height - 380))
    }

    private var shot: MeetingTranscript.Shot { shots[min(index, shots.count - 1)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { NSWorkspace.shared.open(Notes.folder.appendingPathComponent(shot.path)) } label: {
                ShotImage(path: shot.path, size: nil)
                    .id(shot.path)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .frame(width: stage.width, height: stage.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in Preview")
            .padding(12)
            if shots.count > 1 {
                HStack(spacing: 12) {
                    Button { index -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .accessibilityLabel(Text("Earlier pictures"))
                    Text(verbatim: "\(index + 1) / \(shots.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44)
                    Button { index += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(index == shots.count - 1)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .accessibilityLabel(Text("Later pictures"))
                }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 10)
            }
            Divider()
            ScreenText(lines: shot.text, time: shot.start)
                .id(shot.path)
        }
        .frame(width: stage.width + 24)
        .fixedSize()
    }
}

/// "Copy Text", then "Copied" for a moment: the icon and the word cross-fade in place, the button keeps its width (that of
/// the longer word) and nothing leaves it.
private struct CopyLabel: View {
    let copied: Bool

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Image(systemName: "doc.on.doc").opacity(copied ? 0 : 1)
                Image(systemName: "checkmark").fontWeight(.semibold).opacity(copied ? 1 : 0)
            }
            .frame(width: 13, height: 13)
            ZStack(alignment: .leading) {
                Text("Copy Text").opacity(copied ? 0 : 1)
                Text("Copied").opacity(copied ? 1 : 0)
            }
        }
        .animation(.easeOut(duration: 0.15), value: copied)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(copied ? "Copied" : "Copy Text"))
    }
}

/// The text read in a picture, as lines to read and select, with one button to copy it all.
private struct ScreenText: View {
    let lines: [String]
    let time: Double
    @State private var copied = false

    /// The text's own height, the same with one line or a hundred, and while it is read: the viewer keeps its size.
    static let height: CGFloat = 150

    static func copy(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Text on the screen")
                    .font(.headline)
                Text(MeetingTranscript.clock(time))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 16)
                if !lines.isEmpty {
                    Button {
                        Self.copy(lines)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        CopyLabel(copied: copied)
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            if lines.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Reading text…")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .frame(height: Self.height)
            } else {
                ScrollView {
                    Text(lines.joined(separator: "\n"))
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
                .frame(height: Self.height)
            }
        }
    }
}

/// A picture of the shared screen from the note's folder, read off the main thread: shrunk to `size` pixels on its long side
/// for the small frames, whole when `size` is nil. Read once and kept.
private struct ShotImage: View {
    let path: String
    let size: Int?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: size == nil ? .fit : .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: path) { image = await ShotImages.shared.image(path, size: size) }
    }
}

@MainActor
private final class ShotImages {
    static let shared = ShotImages()
    private let cache = NSCache<NSString, NSImage>()

    func image(_ path: String, size: Int?) async -> NSImage? {
        let key = "\(path)@\(size ?? 0)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let url = Notes.folder.appendingPathComponent(path)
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
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

/// Over the end of the transcript while it is scrolled back and more was said: one click to the end.
private struct NewTextButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("New text", systemImage: "arrow.down")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(Floating())
        .help("Go to the end of the transcript")
        .keyboardShortcut(.downArrow, modifiers: .command)
    }

    private struct Floating: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26, *) {
                content.glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
        }
    }
}

/// Under the transcript: the call is on but none of it comes from this Mac's sound.
private struct MacSoundHint: View {
    let app: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.slash")
                .foregroundStyle(.secondary)
            Text("Nothing heard from \(app) yet.")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Allow System Audio Recording…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
