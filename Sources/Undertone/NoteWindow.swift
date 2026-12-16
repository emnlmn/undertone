import AppKit
import SwiftUI
import UndertoneCore

/// The note's window: what is being said, as it is said, and the note once it ends. A plain macOS window: the note's name and its
/// state in the title bar, its actions in the toolbar, the transcript as the whole content, in the system's light or dark.
/// It shows itself without taking the focus from the call; a click makes it the window in front.
@MainActor
final class NoteWindow {
    struct Actions {
        var stop: () -> Void
        var copy: () -> Void
        var reveal: () -> Void
    }

    private var window: NSWindow?

    func show(_ model: NoteModel, actions: Actions) {
        let window = self.window ?? Self.make()
        self.window = window
        let controller = NSHostingController(rootView: NoteView(model: model, actions: actions))
        // The view's title, subtitle and toolbar become the window's own.
        controller.sceneBridgingOptions = [.title, .toolbars]
        let frame = window.frame
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        window.orderFrontRegardless()
    }

    /// Brings the window back to the front, focused.
    func focus() {
        guard let window else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
    }

    private static func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 400, height: 320)
        window.collectionBehavior = [.fullScreenAuxiliary]
        if !window.setFrameUsingName("NoteWindow") { window.center() }
        window.setFrameAutosaveName("NoteWindow")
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
            .frame(minWidth: 400, minHeight: 280)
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

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.recording {
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.stop) {
                    Label("Stop", systemImage: "stop.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help("End the note and save it (⌥M)")
            }
        } else {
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

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(model.transcript.turns) { turn in
                        TurnView(turn: turn)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .textSelection(.enabled)
            }
            .overlay {
                if model.transcript.lines.isEmpty { empty }
            }
            .onChange(of: model.transcript) {
                guard model.recording else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
            }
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

/// One speaker's turn: who and when, then what they said as one paragraph. Firm sentences in the label colour, the one still
/// being read in the secondary colour.
private struct TurnView: View {
    let turn: MeetingTranscript.Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(LocalizedStringKey(turn.channel.label))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(turn.channel == .me ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                Text(MeetingTranscript.clock(turn.start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            turn.lines.enumerated().reduce(Text("")) { text, item in
                text + Text((item.offset == 0 ? "" : " ") + item.element.text)
                    .foregroundColor(item.element.final ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
            }
            .font(.system(size: 14))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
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
