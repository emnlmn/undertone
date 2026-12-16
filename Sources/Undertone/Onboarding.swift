import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// What the welcome shows of the app: the speech model on its way, the two permissions, the last dictation.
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

    var permitted: Bool { microphone == .authorized && accessibility }
}

/// The welcome: a small window of the island's paper, one thing at a time. The model downloads from the first second, behind
/// every step; only the try-out waits for it. Closing the window is "later": it opens again at the next launch until Done.
@MainActor
final class Onboarding: NSObject, NSWindowDelegate {
    enum Step: String, CaseIterable {
        case welcome, permissions, tryIt = "try", polish, done
    }

    private static let doneKey = "onboardingDone"
    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    private let setup: Setup
    private let flow = Flow()
    private var window: NSWindow?
    private var timer: Timer?

    init(setup: Setup) {
        self.setup = setup
    }

    func show(at step: Step = .welcome) {
        flow.step = step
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
        window.isMovableByWindowBackground = true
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
    }

    /// `--onboarding tour`: the whole welcome on its own, about 18 s, for the README's recording. Nothing is asked of macOS.
    func tour() {
        setup.freeze(.downloading(0.04))
        setup.pretend(microphone: .notDetermined, accessibility: false)
        setup.demoText = nil
        setup.written = nil
        show(at: .welcome)
        window?.standardWindowButton(.closeButton)?.isHidden = true
        Task { [weak self] in
            let start = Date()
            while let self {
                let t = Date().timeIntervalSince(start)
                // A step every half second, so each count can be read.
                let q = (t * 2).rounded(.down) / 2
                if t < 5.2 { self.setup.freeze(.downloading(min(1, 0.04 + q / 5.2 * 0.96))) }
                else if t < 6.6 { if self.setup.model != .preparing { self.setup.freeze(.preparing) } }
                else { self.setup.freeze(.ready); return }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        let steps: [(Double, () -> Void)] = [
            (2.6, { [weak self] in self?.step(.permissions) }),
            (3.7, { [weak self] in self?.setup.pretend(microphone: .authorized, accessibility: false) }),
            (4.5, { [weak self] in self?.setup.pretend(microphone: .authorized, accessibility: true) }),
            // The view goes on to the try-out by itself 0.8 s after both are granted.
            (8.2, { [weak self] in
                self?.setup.demoText = String(localized: "Let’s move the review to Thursday afternoon and send the notes to the team.")
                self?.setup.written = .init(words: 14, seconds: 0.16)
            }),
            (10.6, { [weak self] in self?.step(.polish) }),
            (16.0, { [weak self] in self?.step(.done) }),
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
    }

    func windowDidBecomeKey(_ notification: Notification) {
        setup.refresh()
    }
}

@Observable @MainActor
private final class Flow {
    var step: Onboarding.Step = .welcome
}

// MARK: The views

private struct OnboardingView: View {
    static let size = CGSize(width: 540, height: 460)

    let setup: Setup
    let flow: Flow
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launchAtLogin = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                page
                    .id(flow.step)
                    .transition(.focus(reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(.horizontal, 44)
        .padding(.top, 64)
        .padding(.bottom, 32)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Style.paper)
        .foregroundStyle(.white)
        .tint(Style.light)
        .onChange(of: setup.permitted) { _, permitted in
            // Both granted: on to the try-out on its own, after the tick has been seen.
            guard permitted, flow.step == .permissions else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if flow.step == .permissions { go(.tryIt) }
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch flow.step {
        case .welcome: WelcomePage(model: setup.model)
        case .permissions: PermissionsPage(setup: setup)
        case .tryIt: TryPage(setup: setup)
        case .polish: PolishPage()
        case .done: DonePage(launchAtLogin: $launchAtLogin)
        }
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 16) {
            status
            Spacer(minLength: 12)
            actions
        }
        .frame(height: 32)
    }

    @ViewBuilder private var status: some View {
        if flow.step == .tryIt, let written = setup.written {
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
        case .welcome:
            PrimaryButton(title: "Get Started") { go(.permissions) }
        case .permissions:
            HStack(spacing: 8) {
                if !setup.permitted {
                    QuietButton(title: "Not Now") { go(.done) }
                }
                PrimaryButton(title: "Continue", enabled: setup.permitted) { go(.tryIt) }
            }
        case .tryIt:
            if setup.written == nil {
                QuietButton(title: "Skip") { go(afterTry) }
            } else {
                PrimaryButton(title: "Continue") { go(afterTry) }
            }
        case .polish:
            HStack(spacing: 8) {
                QuietButton(title: "Not Now") { choosePolish(false) }
                PrimaryButton(title: "Turn On") { choosePolish(true) }
            }
        case .done:
            PrimaryButton(title: "Done") {
                if launchAtLogin { try? SMAppService.mainApp.register() }
                finish()
            }
        }
    }

    /// The clean-up page only where Apple Intelligence can run it.
    private var afterTry: Onboarding.Step { Smart.isAvailable ? .polish : .done }

    private func choosePolish(_ on: Bool) {
        // Dictation stays as it is said until the owner turns it on in Settings; the notes are what this page offers.
        Smart.inNotes = on
        // Said on this page already: the menu need not say it again.
        UserDefaults.standard.set(true, forKey: "polishNoteShown")
        Smart.warmUp()
        go(.done)
    }

    private func go(_ step: Onboarding.Step) {
        // The try-out waits for a dictation made in it, not one from before.
        if step == .tryIt { setup.written = nil }
        withAnimation(reduceMotion ? Style.fade : Style.shape) { flow.step = step }
    }
}

// MARK: The pages

private struct WelcomePage: View {
    let model: Setup.Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MarkView(fill: model.fill, preparing: model == .preparing, size: 64)
                .padding(.bottom, 40)
            Title("Hold fn and speak.")
            Lead("The words appear wherever you’re typing.\nYour voice never leaves this Mac.")
        }
    }
}

private struct PermissionsPage: View {
    let setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Title("Two permissions")
            Lead("Undertone asks once. Nothing you say leaves this Mac.")
                .padding(.bottom, 32)
            VStack(alignment: .leading, spacing: 22) {
                PermissionRow(
                    symbol: "mic.fill", title: "Microphone", line: "To hear you.",
                    granted: setup.microphone == .authorized,
                    action: setup.microphone == .notDetermined ? "Allow" : "Open Settings"
                ) {
                    if setup.microphone == .notDetermined {
                        Task {
                            _ = await Permissions.requestMicrophone()
                            setup.refresh()
                        }
                    } else {
                        Permissions.openMicrophoneSettings()
                    }
                }
                PermissionRow(
                    symbol: "keyboard", title: "Accessibility", line: "To hear fn in every app, and to type where you are.",
                    granted: setup.accessibility, action: "Open Settings"
                ) {
                    // The prompt puts Undertone in the list, unticked; the button then opens the list.
                    Permissions.promptAccessibility()
                    Permissions.openAccessibilitySettings()
                }
            }
        }
    }
}

private struct TryPage: View {
    let setup: Setup
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Title("Try it.")
            lead
                .padding(.bottom, 24)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .focused($focused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 12)
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.42))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 128)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
        }
        .onAppear { focused = true }
        .onChange(of: setup.demoText) { _, demo in
            if let demo { text = demo }
        }
    }

    @ViewBuilder private var lead: some View {
        if setup.model == .ready {
            Text("Hold **fn**, say a sentence, let go.")
                .font(.system(size: 15))
                .foregroundStyle(Style.dim)
                .padding(.top, 10)
        } else {
            Lead("The speech model is still on its way. Hold fn as soon as it’s here.")
        }
    }

    private var placeholder: LocalizedStringKey {
        setup.model == .ready ? "Your words land here." : "Almost ready…"
    }
}

private struct PolishPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cleaned = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Title("Say it messy.")
            Lead("In your notes, Apple Intelligence keeps the meaning and drops the stumbles.\nOn this Mac, like everything else.")
                .padding(.bottom, 28)
            VStack(alignment: .leading, spacing: 12) {
                Sample(spoken: [(String(localized: "Let’s meet at "), false), (String(localized: "five, sorry, at "), true), (String(localized: "six."), false)],
                       written: String(localized: "Let’s meet at six."), cleaned: cleaned)
                Sample(spoken: [(String(localized: "For Monday we need the report, the slides and the budget."), false)],
                       written: String(localized: "For Monday we need:\n• The report\n• The slides\n• The budget"), cleaned: cleaned)
            }
            Label(Smart.slowerNote, systemImage: "clock")
                .font(.system(size: 11.5))
                .foregroundStyle(Style.dim)
                .padding(.top, 14)
                .padding(.leading, 2)
        }
        // The tallest page: it starts higher, so the samples have room and the title is not sunk below the bar.
        .padding(.top, -28)
        .accessibilityElement(children: .contain)
        .task {
            // Said, then written: the change plays once the page has settled, then again every few seconds.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(cleaned ? 3.2 : 1.4))
                withAnimation(reduceMotion ? Style.fade : .spring(duration: 0.55, bounce: 0.12)) { cleaned.toggle() }
            }
        }
    }

    private struct Sample: View {
        let spoken: [(String, Bool)]
        let written: String
        let cleaned: Bool

        var body: some View {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: cleaned ? "text.alignleft" : "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(cleaned ? Style.light : Style.dim)
                    .frame(width: 18, height: 20)
                    .contentTransition(.symbolEffect(.replace))
                ZStack(alignment: .topLeading) {
                    spokenText.opacity(cleaned ? 0 : 1).blur(radius: cleaned ? 4 : 0)
                    Text(written).opacity(cleaned ? 1 : 0).blur(radius: cleaned ? 0 : 4)
                }
                .font(.system(size: 14))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(cleaned ? 0.09 : 0.05)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cleaned ? written : spoken.map(\.0).joined())
        }

        private var spokenText: Text {
            spoken.reduce(Text("")) { line, part in
                line + Text(part.0).foregroundStyle(part.1 ? Style.dim : .white).strikethrough(part.1, color: Style.dim)
            }
        }
    }
}

private struct DonePage: View {
    @Binding var launchAtLogin: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Title("Two more things")
                .padding(.bottom, 32)
            VStack(alignment: .leading, spacing: 22) {
                ShortcutRow(keys: ["fn", "fn"], title: "Speak without holding", line: "Tap fn twice, then once more when you’re done.")
                ShortcutRow(keys: ["⌥", "M"], title: "Notes for your meetings", line: "Undertone offers them when a call begins.")
            }
            Toggle("Open Undertone at login", isOn: $launchAtLogin)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 13))
                .padding(.top, 36)
        }
    }
}

// MARK: The parts

private struct Title: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 30, weight: .semibold))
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

private struct PermissionRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let line: LocalizedStringKey
    let granted: Bool
    let action: LocalizedStringKey
    let run: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 34, height: 34)
                .background(Circle().fill(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(line).font(.system(size: 13)).foregroundStyle(Style.dim)
            }
            Spacer(minLength: 12)
            ZStack {
                if granted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Style.light))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                        .accessibilityLabel("Allowed")
                } else {
                    QuietButton(title: action, action: run)
                        .transition(.opacity)
                }
            }
            .animation(Style.slide, value: granted)
        }
        .accessibilityElement(children: .contain)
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
            .frame(width: 64, alignment: .leading)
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
private struct MarkView: View {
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
