import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI
import UndertoneCore

/// What the welcome shows of the app: the speech model on its way, the two permissions, the owner's voice, the last dictation.
@Observable @MainActor
final class Setup {
    enum Model: Equatable {
        case finding
        case downloading(Double)
        case preparing
        case ready
        case failed(String)
    }

    struct Written: Equatable {
        var words: Int
        var seconds: Double
    }

    private(set) var model: Model = .finding
    private(set) var microphone = Permissions.microphone
    private(set) var accessibility = Permissions.accessibility
    /// The last dictation written, so the welcome's try-out knows it worked and how fast.
    var written: Written?
    /// The owner's voice, drawn on the first step and there until the last.
    let voice = FirstVoice()
    /// Starts the model's download again after a failure.
    var retry: () -> Void = {}
    /// For screenshots: a state that the real download does not overwrite.
    var frozen = false
    /// For the README's recording: permissions that the real ones do not overwrite.
    private var pretending = false
    /// For the README's recording: a dictation dropped into the try-out, as ⌘V would.
    var demoText: String?

    func update(_ model: Model) {
        guard !frozen else { return }
        self.model = model
    }

    func freeze(_ model: Model) {
        self.model = model
        frozen = true
    }

    func pretend(microphone: AVAuthorizationStatus, accessibility: Bool) {
        pretending = true
        self.microphone = microphone
        self.accessibility = accessibility
    }

    /// Reads the two permissions again: macOS says nothing when the owner grants one in System Settings.
    func refresh() {
        guard !pretending else { return }
        let microphone = Permissions.microphone
        let accessibility = Permissions.accessibility
        if microphone != self.microphone { self.microphone = microphone }
        if accessibility != self.accessibility { self.accessibility = accessibility }
    }

}

/// The welcome: a window of the island's paper and four moments, held together by one figure, the owner's voiceprint. It opens on a
/// question, answered by holding fn and speaking: the gesture is learnt and the figure drawn before anything is explained. The name
/// makes it theirs. Accessibility, the permission that costs most, is asked only then, for something already seen to work.
///
/// Inside its own window Undertone hears fn without any permission. The speech model downloads from the first second, behind every
/// step; no step waits for it. Closing the window is "later": it opens again at the next launch until Done.
@MainActor
final class Onboarding: NSObject, NSWindowDelegate {
    enum Step: String, CaseIterable {
        case voice, name, everywhere, done
    }

    private static let doneKey = "onboardingDone"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    private let setup: Setup
    private let flow = Flow()
    private var window: NSWindow?
    private var timer: Timer?
    private var monitor: Any?
    /// fn went down here: its release belongs here too, whatever is in front by then.
    private var holding = false

    init(setup: Setup) {
        self.setup = setup
    }

    func show(at step: Step = .voice) {
        flow.step = step
        if step == .voice { setup.voice.reset() }
        setup.voice.prepare()
        let window = self.window ?? make()
        self.window = window
        setup.refresh()
        startWatching()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: OnboardingView.size.width, height: OnboardingView.size.height),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = String(localized: "Welcome to Undertone")
        // The figure can be held with the mouse: only the top of the window moves it.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.02, alpha: 1)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        window.contentView = NSHostingView(rootView: OnboardingView(setup: setup, flow: flow, finish: { [weak self] in
            self?.finish()
        }))
        window.center()
        return window
    }

    /// While the window is open, the permissions are read again every second and whenever Undertone comes back in front.
    private func startWatching() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.setup.refresh() }
        }
        guard monitor == nil else { return }
        // Until Accessibility is granted fn comes this way, in this window only; afterwards the hotkey takes it first (`takes`).
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let (key, down, at) = (event.keyCode, event.modifierFlags.contains(.function), event.timestamp)
            if key == 63 { MainActor.assumeIsolated { _ = self?.takes(down ? .fnDown(at) : .fnUp(at)) } }
            return event
        }
    }

    /// fn on the first step draws the voice; anywhere else it is a dictation, as always.
    func takes(_ event: HoldGesture.Event) -> Bool {
        switch event {
        case .fnDown:
            guard flow.step == .voice, window?.isKeyWindow == true else { return false }
            holding = true
            flow.hold(setup)
            return true
        case .fnUp:
            guard holding else { return false }
            holding = false
            setup.voice.release()
            return true
        default:
            return false
        }
    }

    /// `--onboarding tour`: the whole welcome on its own, about 20 s, for the README's recording. Nothing is asked of macOS.
    func tour() {
        setup.freeze(.downloading(0.04))
        setup.pretend(microphone: .authorized, accessibility: false)
        setup.demoText = nil
        setup.written = nil
        flow.name = "Anna"
        show(at: .voice)
        window?.standardWindowButton(.closeButton)?.isHidden = true
        let said = String(localized: "Let’s move the review to Thursday afternoon and send the notes to the team.")
        Task { [weak self] in
            let start = Date()
            while let self {
                let t = Date().timeIntervalSince(start)
                // A step every half second, so each count can be read.
                let q = (t * 2).rounded(.down) / 2
                if t < 9 { self.setup.freeze(.downloading(min(1, 0.04 + q / 9 * 0.96))) }
                else if t < 11 { if self.setup.model != .preparing { self.setup.freeze(.preparing) } }
                else if self.setup.model != .ready { self.setup.freeze(.ready) }
                if t > 2, t < 6.5 { self.setup.voice.pretend(part: min(0.99, (t - 2) / 4.5)) }
                else if t >= 6.5, self.setup.voice.print == nil { self.setup.voice.pretend(part: 1, saying: said) }
                if t > 11 { return }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        let steps: [(Double, () -> Void)] = [
            (8.0, { [weak self] in self?.step(.name) }),
            (10.6, { [weak self] in self?.step(.everywhere) }),
            (12.4, { [weak self] in self?.setup.pretend(microphone: .authorized, accessibility: true) }),
            (15.2, { [weak self] in
                self?.setup.demoText = said
                self?.setup.written = .init(words: 14, seconds: 0.16)
            }),
            (17.4, { [weak self] in self?.step(.done) }),
        ]
        for (at, run) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + at, execute: run)
        }
    }

    private func step(_ step: Step) {
        withAnimation(Style.shape) { flow.step = step }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        setup.voice.close()
    }

    /// Another window in front while fn is held: its release would go there.
    func windowDidResignKey(_ notification: Notification) {
        setup.voice.release()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        setup.refresh()
    }
}

@Observable @MainActor
private final class Flow {
    var step: Onboarding.Step = .voice
    var name = ""

    /// Begins to draw the voice; the first time macOS asks for the microphone, and fn has to be held again.
    func hold(_ setup: Setup) {
        if setup.microphone == .notDetermined { allow(setup) } else { setup.voice.press() }
    }

    func allow(_ setup: Setup) {
        Task {
            _ = await Permissions.requestMicrophone()
            NSApp.activate()
            withAnimation(Style.shape) { setup.refresh() }
        }
    }
}

// MARK: The views

private struct OnboardingView: View {
    static let size = CGSize(width: 660, height: 600)

    let setup: Setup
    let flow: Flow
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launchAtLogin = !Onboarding.isDone || SMAppService.mainApp.status == .enabled
    @State private var cleansNotes = Smart.inNotes

    private var voice: FirstVoice { setup.voice }

    var body: some View {
        @Bindable var flow = flow
        VStack(spacing: 0) {
            FigureView(figure: voice.figure)
                .frame(width: figureSize, height: figureSize)
                // For a keyboard with no fn key: the figure itself can be held.
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if flow.step == .voice, voice.phase == .waiting { flow.hold(setup) } }
                    .onEnded { _ in voice.release() }, including: flow.step == .voice ? .all : .none)
                .accessibilityElement()
                .accessibilityLabel("Your voiceprint")
            ZStack(alignment: .top) {
                page
                    .id(flow.step)
                    .transition(.focus(reduceMotion))
            }
            .padding(.top, flow.step == .voice ? 24 : 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 28)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Style.paper)
        .foregroundStyle(.white)
        .tint(Style.light)
        .onChange(of: voice.settled) { _, settled in
            guard settled else { return }
            // The whole figure is looked at for a moment before its name is asked.
            DispatchQueue.main.asyncAfter(deadline: .now() + (voice.failed ? 0 : 1.6)) {
                if flow.step == .voice { go(voice.failed ? .everywhere : .name) }
            }
        }
    }

    /// Large while it is drawn, then it makes room for what is asked.
    private var figureSize: CGFloat {
        switch flow.step {
        case .voice: 296
        case .name: 216
        case .everywhere: 132
        case .done: 132
        }
    }

    @ViewBuilder private var page: some View {
        @Bindable var flow = flow
        switch flow.step {
        case .voice: VoicePage(setup: setup)
        case .name: NamePage(voice: voice, name: $flow.name)
        case .everywhere: EverywherePage(setup: setup, name: flow.name)
        case .done: DonePage(name: flow.name, words: voice.words, launchAtLogin: $launchAtLogin, cleansNotes: $cleansNotes)
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 16) {
            status
            Spacer(minLength: 12)
            actions.fixedSize()
        }
        .frame(height: 32)
    }

    @ViewBuilder private var status: some View {
        if flow.step == .everywhere, let written = setup.written {
            Text("Read in \(written.seconds, format: .number.precision(.fractionLength(2))) s, on this Mac")
                .font(.system(size: 12))
                .foregroundStyle(Style.dim)
                .transition(.opacity)
        } else if flow.step == .done, setup.model == .ready {
            HStack(spacing: 8) {
                MarkView(fill: 1, size: 14)
                Text("Undertone lives in the menu bar")
            }
            .font(.system(size: 12))
            .foregroundStyle(Style.dim)
        } else {
            ModelLine(model: setup.model, retry: setup.retry)
        }
    }

    @ViewBuilder private var actions: some View {
        switch flow.step {
        case .voice:
            HStack(spacing: 8) {
                if voice.phase == .waiting, setup.microphone != .notDetermined {
                    QuietButton(title: "Skip") { go(.everywhere) }
                }
                if setup.microphone == .notDetermined {
                    PrimaryButton(title: "Show Me") { flow.allow(setup) }
                } else if setup.microphone != .authorized {
                    PrimaryButton(title: "Open Settings") { Permissions.openMicrophoneSettings() }
                }
            }
        case .name:
            HStack(spacing: 8) {
                QuietButton(title: "Not Now") { flow.name = ""; go(.everywhere) }
                PrimaryButton(title: "That’s Me", enabled: !flow.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                    flow.name = flow.name.trimmingCharacters(in: .whitespaces)
                    if let print = voice.print, !voice.pretended { VoiceNames.shared.introduce(print, as: flow.name) }
                    go(.everywhere)
                }
            }
        case .everywhere:
            HStack(spacing: 8) {
                if setup.written != nil {
                    PrimaryButton(title: "Continue") { go(.done) }
                } else if setup.accessibility {
                    QuietButton(title: "Skip") { go(.done) }
                } else {
                    QuietButton(title: "Not Now") { go(.done) }
                    PrimaryButton(title: "Open Settings") {
                        // The prompt puts Undertone in the list, unticked; the button then opens the list.
                        Permissions.promptAccessibility()
                        Permissions.openAccessibilitySettings()
                    }
                }
            }
        case .done:
            PrimaryButton(title: "Start Using Undertone") {
                if !voice.pretended {
                    if launchAtLogin { try? SMAppService.mainApp.register() }
                    else if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
                    if Smart.isAvailable { Smart.inNotes = cleansNotes; Smart.warmUp() }
                }
                finish()
            }
        }
    }

    private func go(_ step: Onboarding.Step) {
        // The try-out waits for a dictation made in it, not one from before.
        if step == .everywhere { setup.written = nil }
        if step == .name, flow.name.isEmpty {
            // A voice already known is greeted by its name; otherwise the Mac's own user is a good guess.
            let known = voice.print.flatMap { VoiceNames.shared.book.names(for: [0: $0])[0] }
            flow.name = known ?? NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        }
        withAnimation(reduceMotion ? Style.fade : .spring(response: 0.5, dampingFraction: 0.88)) { flow.step = step }
    }
}

// MARK: The pages

/// A question first; the answer is the owner's own voice, drawn as they speak.
private struct VoicePage: View {
    let setup: Setup

    private var voice: FirstVoice { setup.voice }

    var body: some View {
        VStack(spacing: 0) {
            Title(title)
                .id(title.hashValue)
                .transition(.opacity)
            lead
            if setup.microphone == .authorized, voice.phase == .waiting, voice.spoken == 0 {
                Text("No fn key? Press and hold the figure.")
                    .font(.system(size: 12))
                    .foregroundStyle(Style.dim)
                    .padding(.top, 14)
            }
        }
        .animation(Style.fade, value: title)
    }

    private var title: String {
        switch setup.microphone {
        case .notDetermined: return String(localized: "What does your voice look like?")
        case .authorized: break
        default: return String(localized: "Undertone can’t hear you yet.")
        }
        switch voice.phase {
        case .drawn: return voice.settled ? String(localized: "There you are.") : String(localized: "One moment…")
        case .listening where voice.part >= 1: return String(localized: "Got it. Let go when you’re done.")
        case .listening where voice.part >= 0.55: return String(localized: "Almost there…")
        case .listening: return String(localized: "Keep talking…")
        case .waiting where voice.spoken > 0: return String(localized: "A little more.")
        case .waiting: return String(localized: "Hold fn and talk.")
        }
    }

    @ViewBuilder private var lead: some View {
        if setup.microphone == .notDetermined {
            Lead("It has a figure of its own. A few seconds of talking draw it,\nand the sound never leaves this Mac.")
        } else if setup.microphone != .authorized {
            Lead("Allow the microphone in System Settings, then come back here.")
        } else if let problem = voice.problem {
            Text(problem).font(.system(size: 15)).foregroundStyle(Style.dim).padding(.top, 10)
        } else if voice.missed {
            Lead("Nothing heard. Hold fn until you’ve finished talking.")
        } else if voice.phase == .waiting, voice.spoken > 0 {
            Lead("Your figure is waiting. Hold fn again and go on.")
        } else {
            Lead("What was the best part of your week?")
        }
    }
}

/// The figure is given a name, beside what it said.
private struct NamePage: View {
    let voice: FirstVoice
    @Binding var name: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Title(String(localized: "This is your voice. What’s your name?"))
            Words(words: voice.words)
                .padding(.top, 10)
            TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(Style.dim))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .medium))
                .focused($focused)
                // The selection is this colour: dark enough for the white name on it.
                .tint(Color(red: 0.45, green: 0.43, blue: 0.38))
                .padding(.horizontal, 16)
                .frame(width: 280, height: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.09)))
                .padding(.top, 22)
            Text("Only the voiceprint is saved, on this Mac. The recording isn’t.")
                .font(.system(size: 12))
                .foregroundStyle(Style.dim)
                .padding(.top, 14)
        }
        .onAppear { focused = true }
    }
}

/// What the owner said; until the speech model has read it, a promise of it.
private struct Words: View {
    let words: String?

    var body: some View {
        Group {
            if let words {
                Text("“\(words)”").foregroundStyle(.white.opacity(0.9))
            } else {
                Text("What you said appears as soon as the speech model is here.").foregroundStyle(Style.dim)
            }
        }
        .font(.system(size: 15))
        .lineSpacing(3)
        .lineLimit(2)
        .frame(height: 44, alignment: .top)
        .frame(maxWidth: 440)
    }
}

/// The one permission left, then the same gesture where it counts: in a text field.
private struct EverywherePage: View {
    let setup: Setup
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var trying = false

    var body: some View {
        ZStack(alignment: .top) {
            if trying {
                TryPart(setup: setup).transition(.focus(reduceMotion))
            } else {
                VStack(spacing: 0) {
                    Title(name.isEmpty ? String(localized: "Now in every app.") : String(localized: "Now in every app, \(name)."))
                    Lead("macOS asks you for one switch: Undertone, under Accessibility.\nIt lets fn work everywhere and puts the words where you’re typing.")
                    SwitchRow(on: setup.accessibility)
                        .padding(.top, 28)
                }
                .transition(.focus(reduceMotion))
            }
        }
        .onAppear { trying = setup.accessibility }
        .onChange(of: setup.accessibility) { _, granted in
            guard granted else { return }
            NSApp.activate()
            // After the switch has been seen to turn.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                withAnimation(reduceMotion ? Style.fade : Style.shape) { trying = true }
            }
        }
    }
}

/// The row to look for in System Settings, as it is there; its switch turns when the real one does.
private struct SwitchRow: View {
    let on: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            Text(verbatim: "Undertone").font(.system(size: 14, weight: .medium))
            Spacer()
            Capsule()
                .fill(on ? Style.on : .white.opacity(0.18))
                .frame(width: 38, height: 22)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(.white).padding(2)
                }
                .animation(Style.slide, value: on)
        }
        .padding(.horizontal, 14)
        .frame(width: 340, height: 52)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(on ? "Allowed" : "Not allowed yet")
    }
}

private struct TryPart: View {
    let setup: Setup
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Title(String(localized: setup.written == nil ? "Hold fn. Say anything." : "That’s all there is to it."))
            if setup.model == .ready {
                Lead("Your words land where the cursor is, here and in every app.")
            } else {
                Lead("The speech model is still on its way. Hold fn as soon as it’s here.")
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 12)
                if text.isEmpty {
                    Text(setup.model == .ready ? "Your words land here." : "Almost ready…")
                        .font(.system(size: 15))
                        .foregroundStyle(Style.dim)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(height: 112)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
            .padding(.top, 22)
        }
        .onAppear { focused = true }
        .onChange(of: setup.demoText) { _, demo in
            if let demo { text = demo }
        }
    }
}

private struct DonePage: View {
    let name: String
    let words: String?
    @Binding var launchAtLogin: Bool
    @Binding var cleansNotes: Bool

    var body: some View {
        VStack(spacing: 0) {
            Title(name.isEmpty ? String(localized: "It’s all yours.") : String(localized: "It’s all yours, \(name)."))
            if let words {
                Text("“\(words)”")
                    .font(.system(size: 15))
                    .lineSpacing(3)
                    .lineLimit(2)
                    .foregroundStyle(Style.dim)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                    .padding(.top, 10)
            }
            VStack(alignment: .leading, spacing: 18) {
                ShortcutRow(keys: ["fn", "fn"], title: "Speak without holding", line: "Tap fn twice, then once more when you’re done.")
                ShortcutRow(keys: ["⌥", "M"], title: "Notes for your meetings", line: "Undertone offers them when a call begins.")
            }
            .frame(width: 460, alignment: .leading)
            .padding(.top, 28)
            VStack(spacing: 12) {
                if Smart.isAvailable { Choice(title: "Clean up my notes with Apple Intelligence", on: $cleansNotes) }
                Choice(title: "Open Undertone at login", on: $launchAtLogin)
            }
            .frame(width: 460)
            .padding(.top, 26)
        }
        .multilineTextAlignment(.leading)
    }

    private struct Choice: View {
        let title: LocalizedStringKey
        @Binding var on: Bool

        var body: some View {
            Toggle(isOn: $on) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Style.on)
            .font(.system(size: 13))
        }
    }
}

// MARK: The parts

private struct Title: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 28, weight: .semibold))
            .tracking(-0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Lead: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 15))
            .lineSpacing(3)
            .foregroundStyle(Style.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
    }
}

private struct ShortcutRow: View {
    let keys: [String]
    let title: LocalizedStringKey
    let line: LocalizedStringKey

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    Text(key)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(minWidth: 26, minHeight: 26)
                        .padding(.horizontal, key.count > 1 ? 4 : 0)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.1)))
                }
            }
            .frame(width: 76, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(line).font(.system(size: 13)).foregroundStyle(Style.dim)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The speech model on its way, in one line under every step: the small mark fills as it downloads.
private struct ModelLine: View {
    let model: Setup.Model
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            MarkView(fill: model.fill, preparing: model == .preparing, size: 14)
            Text(text)
                .lineLimit(1)
                .monospacedDigit()
                .contentTransition(.numericText())
            if case .failed = model {
                Button("Retry", action: retry)
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Style.dim)
        .animation(.easeOut(duration: 0.2), value: model)
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        switch model {
        case .finding: String(localized: "Finding the speech model…")
        case .downloading(let fraction):
            String(localized: "Downloading the model · \(Int(fraction * 470)) of 470 MB")
        case .preparing: String(localized: "Preparing the speech model · about a minute")
        case .ready: String(localized: "Speech model ready, on this Mac")
        case .failed: String(localized: "The download stopped.")
        }
    }
}

private extension Setup.Model {
    var fill: Double {
        switch self {
        case .finding, .failed: 0
        case .downloading(let fraction): fraction
        case .preparing, .ready: 1
        }
    }
}

/// Undertone's mark, the island with its three bars cut out. It fills from the left as the model downloads, like the island at
/// rest; while the model is prepared it breathes.
struct MarkView: View {
    let fill: Double
    var preparing = false
    /// Its height; the width follows the mark's proportions.
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var width: CGFloat { size * Mark.rest.width / Mark.rest.height }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !preparing || reduceMotion)) { context in
            let breath = preparing && !reduceMotion
                ? 0.72 + 0.28 * (0.5 + 0.5 * cos(context.date.timeIntervalSinceReferenceDate * 2.4)) : 1
            ZStack(alignment: .leading) {
                MarkShape().fill(.white.opacity(0.16), style: FillStyle(eoFill: true))
                MarkShape().fill(.white, style: FillStyle(eoFill: true))
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: width * min(max(fill, 0), 1))
                    }
                    .opacity(breath)
            }
        }
        .frame(width: width, height: size)
        .animation(.easeOut(duration: 0.4), value: fill)
        .accessibilityHidden(true)
    }
}

private struct MarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(Mark.path(Mark.rest, in: rect))
    }
}

private struct PrimaryButton: View {
    let title: LocalizedStringKey
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .frame(height: 30)
                .background(Capsule().fill(Style.light))
                .contentShape(Capsule())
        }
        .buttonStyle(PillPress())
        .keyboardShortcut(.defaultAction)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.32)
        .animation(Style.fade, value: enabled)
    }
}

private struct QuietButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Capsule().fill(.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PillPress())
    }
}
