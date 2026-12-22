import AppKit
import FluidAudio
import ServiceManagement
import SwiftUI
import UndertoneCore

/// The settings: one window of the island's paper, five pages, no Save. A change is made the moment it is chosen. Everything
/// works from the keyboard: ⌘1 to ⌘5 for the pages, Tab through a page, Space for a switch, Esc or ⌘W to close.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    enum Page: String, CaseIterable {
        case general, microphones, shortcuts, dictation, voices

        var title: String {
            switch self {
            case .general: String(localized: "General")
            case .microphones: String(localized: "Microphones")
            case .shortcuts: String(localized: "Shortcuts")
            case .dictation: String(localized: "Dictation and Notes")
            case .voices: String(localized: "Voices")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .microphones: "mic.fill"
            case .shortcuts: "keyboard.fill"
            case .dictation: "waveform"
            case .voices: "person.wave.2.fill"
            }
        }
    }

    /// The page shown, and a count that goes up when a setting may have changed elsewhere: they live in UserDefaults, Core Audio
    /// and macOS, which SwiftUI does not watch.
    @Observable @MainActor
    final class State {
        var page = Page.general
        var changes = 0
        /// A new voice is being recorded, over the page.
        var adding = false
    }

    private unowned let controller: Controller
    private let state = State()
    private var window: NSWindow?
    private var timer: Timer?

    init(controller: Controller) {
        self.controller = controller
    }

    func show(_ page: Page? = nil, front: Bool = true) {
        if let page { state.page = page }
        if CommandLine.arguments.contains("--add-voice") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [state] in state.adding = true } }
        let window = self.window ?? make()
        self.window = window
        state.changes += 1
        // A microphone plugged in, a permission given in System Settings, the voices model getting ready.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.changes += 1 }
        }
        if front {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
        settle()
    }

    /// What each page needs as it comes. AppKit gives the keyboard to the first control of a page, which may be a person's name:
    /// nothing has it until Tab or a click. Where rows are dragged, the paper must not drag the window with them.
    private func settle() {
        window?.isMovableByWindowBackground = state.page != .microphones
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }

    private func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsView.size),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = String(localized: "Undertone Settings")
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.02, alpha: 1)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        let host = NSHostingView(rootView: SettingsView(controller: controller, state: state) { [weak self] in
            self?.window?.performClose(nil)
        } settle: { [weak self] in
            self?.settle()
        })
        // The page runs under the clear title bar: without this the window grows by its height.
        host.safeAreaRegions = []
        window.contentView = host
        window.center()
        return window
    }

    /// Another window or app has the keyboard: a new shortcut is not waited for any more.
    func windowDidResignKey(_ notification: Notification) { Shortcuts.shared.cancel() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        // A name half written is kept: the field gives up the keyboard, which saves it.
        window?.makeFirstResponder(nil)
        if state.page == .microphones { MicrophoneOrder.shared.seen() }
    }
}

// MARK: The window

private struct SettingsView: View {
    static let size = CGSize(width: 840, height: 660)

    let controller: Controller
    let state: SettingsWindow.State
    let close: () -> Void
    let settle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lit

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    Text(state.page.title)
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.5)
                        .padding(.bottom, -8)
                        .accessibilityAddTraits(.isHeader)
                    page
                }
                .padding(.top, 44)
                .padding(.bottom, 48)
                .padding(.leading, 36)
                .padding(.trailing, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(state.page)
            .transition(.opacity)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Style.paper)
        .foregroundStyle(.white)
        .tint(Style.light)
        .background { shortcuts }
        .onChange(of: state.page) { settle() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SettingsWindow.Page.allCases, id: \.self) { page in
                let on = state.page == page
                Button { go(page) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: page.symbol).font(.system(size: 15, weight: .medium)).frame(width: 22)
                        Text(page.title).font(.system(size: 15, weight: on ? .semibold : .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? .white : .white.opacity(0.62))
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Style.light.opacity(0.17))
                                .matchedGeometryEffect(id: "lit", in: lit)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
            VoicesStatus(status: Voices.status)
                .padding(.bottom, 10)
            // Whose settings these are: the window has no title.
            HStack(spacing: 10) {
                MarkView(fill: 1, size: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Undertone").font(.system(size: 13, weight: .semibold))
                    Text("Version \(Updates.currentVersion)").font(.system(size: 12)).foregroundStyle(Style.dim)
                }
            }
            .padding(.leading, 10)
            .accessibilityElement(children: .combine)
        }
        .padding(.top, 56)
        .padding(.bottom, 24)
        .padding(.horizontal, 16)
        .frame(width: 256)
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .general: GeneralPage(controller: controller, state: state)
        case .microphones: MicrophonesPage(order: MicrophoneOrder.shared, state: state)
        case .shortcuts: ShortcutsPage()
        case .dictation: DictationPage(controller: controller, state: state)
        case .voices: VoicesPage(names: VoiceNames.shared, state: state)
        }
    }

    private func go(_ page: SettingsWindow.Page) {
        withAnimation(reduceMotion ? Style.fade : Style.slide) { state.page = page }
    }

    private var shortcuts: some View {
        Group {
            ForEach(Array(SettingsWindow.Page.allCases.enumerated()), id: \.offset) { index, page in
                Button("") { go(page) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button("", action: close).keyboardShortcut("w", modifiers: .command)
            Button("", action: close).keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// The voices model on its way, at the foot of the list, whatever page is open: nothing on a page moves for it. Gone a moment
/// after it is ready; if it failed it stays, with the way to try again.
private struct VoicesStatus: View {
    let status: Voices.Status
    /// It has just become ready, and says so.
    @State private var arrived = false

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
            if status.state.isUnderWay || status.state == .failed || arrived {
                HStack(spacing: 10) {
                    if status.state != .failed {
                        VoiceprintLoader(part: part, done: arrived).frame(width: 28, height: 28)
                    }
                    Text(words).monospacedDigit().lineLimit(1).contentTransition(.numericText())
                    if status.state == .failed {
                        Button("Retry") { Voices.apply() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(.white)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Style.dim)
                .transition(.opacity)
                .help(status.state == .preparing ? String(localized: "Preparing… a few minutes the first time") : "")
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 32)
        .padding(.leading, 9)
        .animation(.easeOut(duration: 0.3), value: status.state)
        .animation(.easeOut(duration: 0.3), value: arrived)
        .onChange(of: status.state) { old, new in arrived = old.isUnderWay && new == .ready }
        .task(id: arrived) {
            guard arrived else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { arrived = false }
        }
    }

    private var part: Double? {
        if case .downloading(let part) = status.state { part } else { nil }
    }

    private var words: String {
        switch status.state {
        case .downloading(let part): String(localized: "Downloading voices · \(Int((part * 100).rounded()))%")
        case .failed: String(localized: "Voices not ready")
        case .ready: String(localized: "Voices ready")
        case .off, .preparing: String(localized: "Preparing voices…")
        }
    }
}

// MARK: The pages

private struct GeneralPage: View {
    let controller: Controller
    let state: SettingsWindow.State

    private func changed() { state.changes += 1 }

    var body: some View {
        // Read here, in the page: read by the window alone, SwiftUI finds the page's inputs unchanged and leaves it as it was.
        let _ = state.changes
        Group {
            Section("Your Voice", line: "The language and words used to transcribe what you say.") {
                Choice(title: "Spoken Language", line: "Detected automatically. Choose one only if it gets confused with a similar language.",
                       value: SpokenLanguage.chosen.map(SpokenLanguage.name) ?? String(localized: "Automatic")) {
                    pick(String(localized: "Automatic"), SpokenLanguage.chosen == nil) { SpokenLanguage.chosen = nil }
                    Divider()
                    ForEach(Language.allCases.sorted { SpokenLanguage.name($0) < SpokenLanguage.name($1) }, id: \.self) { language in
                        pick(SpokenLanguage.name(language), SpokenLanguage.chosen == language) { SpokenLanguage.chosen = language }
                    }
                }
                Choice(title: "Vocabulary", line: "A text file with names and technical terms to spell correctly, one per line.",
                       button: "Edit…") { NSWorkspace.shared.open(Paths.vocabulary) }
            }
            Section("App", line: "Sounds, on-screen indicator, and startup.") {
                Switch(title: "Play Sounds", line: "Plays a sound when recording starts, ends, or is canceled.", on: Sounds.on) { Sounds.on = $0; changed() }
                Switch(title: "Show Pill When Idle", line: "Keeps the indicator visible at the top of the screen when you aren’t recording.", on: controller.showsPillWhenIdle) { controller.showsPillWhenIdle = $0; changed() }
                Switch(title: "Launch at Login", line: "Opens Undertone when you log in to your Mac.", on: SMAppService.mainApp.status == .enabled) { on in
                    let service = SMAppService.mainApp
                    if on { try? service.register() } else { try? service.unregister() }
                    changed()
                }
                Choice(title: "Welcome", line: "Review permissions and basic shortcuts.", button: "Show") { controller.showWelcome() }
            }
        }
    }

    private func pick(_ title: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { on }, set: { _ in run(); changed() }))
    }
}

private struct MicrophonesPage: View {
    let order: MicrophoneOrder
    let state: SettingsWindow.State

    var body: some View {
        Group {
            if order.priority.microphones.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No microphones").font(.system(size: 17, weight: .semibold))
                    Text("Connect one and it shows up here.").font(.system(size: 14)).foregroundStyle(Style.dim)
                }
            } else {
                Section("Priority", line: "Records from the highest one connected. Drag to reorder, or use **⌥↑** and **⌥↓**.") {
                    MicrophoneList(order: order)
                }
            }
        }
        .onAppear { order.refresh() }
        // The lid, which nothing announces.
        .onChange(of: state.changes) { order.refresh() }
        // The newcomers have been seen.
        .onDisappear { order.seen() }
    }
}

private struct ShortcutsPage: View {
    var body: some View {
        Section("Keys", line: "They work in every app. Click one, then press the keys you want.") {
            ShortcutList(shortcuts: Shortcuts.shared)
        }
        .onDisappear { Shortcuts.shared.cancel() }
    }
}

private struct DictationPage: View {
    let controller: Controller
    let state: SettingsWindow.State

    /// The calls notes can start in by themselves, and the apps each is seen in: Meet in any browser, so always listed; the
    /// others only when installed.
    private static let autoApps: [(name: String, bundles: Set<String>)] = [
        ("Google Meet", CallApps.browsers),
        ("Zoom", ["us.zoom.xos"]),
        ("Microsoft Teams", ["com.microsoft.teams", "com.microsoft.teams2"]),
        ("Webex", ["com.cisco.webexmeetingsapp", "Cisco-Systems.Spark"]),
        ("Slack", ["com.tinyspeck.slackmacgap"]),
        ("FaceTime", ["com.apple.FaceTime"]),
    ].filter { app in
        app.name == "Google Meet" || app.bundles.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    private func changed() { state.changes += 1 }

    var body: some View {
        // Read here, in the page: read by the window alone, SwiftUI finds the page's inputs unchanged and leaves it as it was.
        let _ = state.changes
        Group {
            Section("Dictation", line: "Hold \(Shortcuts.shared.text(.dictate)) and speak to type in any app.") {
                Switch(title: "Text Preview", line: "Shows the words above the cursor as you speak, before they are typed.", on: CaretLine.enabled) {
                    CaretLine.enabled = $0; changed()
                }
                if Smart.isAvailable {
                    Switch(title: "Smart Cleanup", line: "Uses Apple Intelligence on this Mac to remove slips and format lists. Those sentences take 1–2 seconds longer.", on: Smart.inDictation) {
                        Smart.inDictation = $0; Smart.warmUp(); changed()
                    }
                }
            }
            Section("Notes", line: "Press \(Shortcuts.shared.text(.note)) to transcribe a call and save it as a Markdown file.") {
                Switch(title: "Offer Notes for Calls", line: "Asks whether to take notes when it detects a call in Zoom, Teams, Meet, or another call app.", on: controller.offersNotesForCalls) { controller.offersNotesForCalls = $0; changed() }
                Switch(title: "Capture Shared Screens", line: "Saves the slides and documents shared in a call as images in the note, never the participants’ video. Requires Screen Recording.", on: controller.capturesSharedScreens) {
                    controller.capturesSharedScreens = $0; changed()
                }
                if controller.capturesSharedScreens, !SharedScreen.permitted {
                    Choice(title: "Needs Screen Recording", button: "Open Settings") { SharedScreen.requestPermission() }
                }
                if Smart.isAvailable {
                    Switch(title: "Smart Cleanup", line: "Uses Apple Intelligence on this Mac to remove slips and format lists in the transcript.", on: Smart.inNotes) { Smart.inNotes = $0; Smart.warmUp(); changed() }
                }
            }
            Section("Start Notes Automatically", line: "Notes start as soon as a call begins in these apps. You have 5 seconds to cancel.") {
                ForEach(Self.autoApps, id: \.name) { app in
                    Switch(title: LocalizedStringKey(app.name), on: !controller.autoNotes.isDisjoint(with: app.bundles)) { on in
                        if on { controller.autoNotes.formUnion(app.bundles) } else { controller.autoNotes.subtract(app.bundles) }
                        changed()
                    }
                }
            }
        }
    }
}

private struct VoicesPage: View {
    let names: VoiceNames
    let state: SettingsWindow.State

    /// The voices of the last dictation or note with no name yet.
    private var unnamed: [VoiceNames.Heard] { names.last.filter { $0.name == nil } }

    var body: some View {
        let _ = state.changes
        Group {
            Section("Tell Voices Apart", line: "Labels each speaker, with their name if known. Downloads 190 MB the first time.") {
                Switch(title: "In Dictation", line: "Starts a new line for each speaker when several people dictate together.", on: Voices.inDictation) {
                    Voices.setInDictation($0); state.changes += 1
                }
                Switch(title: "In Notes", line: "Tells apart the people in the call, and those in the room with you, as they speak. Click a voice in the note to name it.", on: Voices.inNotes) {
                    Voices.setInNotes($0); state.changes += 1
                }
            }
            if !unnamed.isEmpty {
                Section("New Voices", line: "A voiceprint is biometric data. It stays on this Mac. Ask the person first.") {
                    ForEach(unnamed, id: \.print) { heard in
                        HStack(spacing: 20) {
                            VoiceprintView(prints: [heard.print]).frame(width: 72, height: 72)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: "“\(VoiceNames.excerpt(heard.words, 90))”")
                                    .font(.system(size: 13)).foregroundStyle(Style.dim).lineLimit(1)
                                PersonField(name: heard.guess ?? "", saved: "", label: String(localized: "Name of voice \(heard.number)")) {
                                    names.teach(heard, $0)
                                }
                            }
                        }
                    }
                }
            }
            Section("Known Voices", line: "The people recognized in your dictations and notes. Only the voiceprint is kept, on this Mac, not the audio.") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 3), spacing: 32) {
                    AddVoiceCard { state.adding = true }
                    ForEach(names.book.people, id: \.name) { person in
                        PersonCard(person: person, names: names)
                    }
                }
                .padding(.top, 4)
            }
        }
        .sheet(isPresented: Binding(get: { state.adding }, set: { state.adding = $0 })) {
            AddVoice(names: names) { state.adding = false }
        }
    }
}

// MARK: The parts

/// Rows that belong together, under a name when they need one.
private struct Section<Content: View>: View {
    let title: LocalizedStringKey?
    let line: LocalizedStringKey?
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey? = nil, line: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.line = line
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let title {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .semibold)).tracking(-0.2).accessibilityAddTraits(.isHeader)
                    if let line {
                        Text(line).font(.system(size: 13)).foregroundStyle(Style.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The name of a setting, with a line under it when the name is not enough.
struct RowLabel: View {
    let title: LocalizedStringKey
    var line: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 14, weight: .medium))
            if let line {
                Text(line).font(.system(size: 13)).foregroundStyle(Style.dim).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A setting that is on or off. Only the switch takes the click; Tab reaches it and Space turns it.
struct Switch: View {
    let title: LocalizedStringKey
    var line: LocalizedStringKey?
    let on: Bool
    let set: (Bool) -> Void
    @FocusState private var focused: Bool
    /// The keyboard's place is shown only to who came with the keyboard, not after a click.
    @State private var ringed = false

    var body: some View {
        HStack(spacing: 24) {
            RowLabel(title: title, line: line)
            SwitchTrack(on: on)
            .padding(4)
            .overlay { Capsule().strokeBorder(Style.light, lineWidth: ringed ? 2 : 0) }
            .padding(-4)
            // Easier to hit than it looks.
            .contentShape(Rectangle().inset(by: -8))
            .onTapGesture { set(!on) }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.space) { set(!on); return .handled }
            .onChange(of: focused) { _, now in ringed = now && NSApp.currentEvent?.type == .keyDown }
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityValue(on ? String(localized: "On") : String(localized: "Off"))
        .accessibilityAction { set(!on) }
    }
}

/// On, a full green track with the knob cut out of it in paper; off, only an outline: nothing grey in either.
struct SwitchTrack: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(Style.on.opacity(on ? 1 : 0))
            Capsule().strokeBorder(.white.opacity(on ? 0 : 0.38), lineWidth: 2)
            Circle().fill(on ? Style.paper : .white.opacity(0.75))
                .frame(width: on ? 18 : 14, height: on ? 18 : 14)
                .padding(on ? 3 : 5)
        }
        .frame(width: 42, height: 24)
        .animation(reduceMotion ? Style.fade : Style.slide, value: on)
    }
}

/// A setting with a list to choose from, or a button that opens something.
private struct Choice<Items: View>: View {
    let title: LocalizedStringKey
    var line: LocalizedStringKey?
    var value: String?
    var button: LocalizedStringKey?
    var action: () -> Void = {}
    @ViewBuilder var items: Items

    init(title: LocalizedStringKey, line: LocalizedStringKey? = nil, value: String, @ViewBuilder items: () -> Items) {
        self.title = title
        self.line = line
        self.value = value
        self.items = items()
    }

    var body: some View {
        HStack(spacing: 20) {
            RowLabel(title: title, line: line)
            if let button {
                Button(action: action) { SmallLabel { Text(button) } }.buttonStyle(PillPress())
            } else {
                Menu { items } label: {
                    SmallLabel {
                        Text(verbatim: VoiceNames.excerpt(value ?? "", 36))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .frame(minHeight: 32)
    }
}

extension Choice where Items == EmptyView {
    init(title: LocalizedStringKey, line: LocalizedStringKey? = nil, button: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.line = line
        self.button = button
        self.action = action
        self.items = EmptyView()
    }
}

/// What a small control says, on the same pill as the welcome's quiet button; lighter under the pointer.
struct SmallLabel<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) { content }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(.white.opacity(hovering ? 0.18 : 0.1)))
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .animation(Style.fade, value: hovering)
    }
}

/// A person: their voiceprint and their name, nothing else until it is asked for. The name is changed by clicking it; the rest is
/// in a menu, from the "…" that comes with the pointer or the keyboard, or with a right click.
private struct PersonCard: View {
    let person: VoiceBook.Person
    let names: VoiceNames
    @State private var hovering = false
    @State private var editing = false
    /// Goes up when the menu asks for the name to be edited.
    @State private var renames = 0

    var body: some View {
        VStack(spacing: 10) {
            VoiceprintView(prints: person.prints).frame(width: 128, height: 128)
            PersonField(
                name: person.name, saved: person.name, label: String(localized: "Rename \(person.name)"),
                quiet: true, start: renames, editing: $editing
            ) { names.rename(person.name, to: $0) }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Style.light)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering || editing ? 1 : 0)
            .accessibilityLabel(String(localized: "Actions for \(person.name)"))
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Style.fade, value: hovering)
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Text("Samples: \(person.prints.count)")
        Divider()
        Button("Rename") { renames += 1 }
        Button("Forget This Voice", role: .destructive) { names.forget(person.name) }
    }
}

/// A name, written in place: Return or leaving the field saves it, Esc puts back what was there.
private struct PersonField: View {
    @State private var name: String
    let saved: String
    let label: String
    let quiet: Bool
    let start: Int
    @Binding var editing: Bool
    let save: (String) -> Void
    @FocusState private var focused: Bool

    /// `quiet`: only the name until it is pointed at. A new `start` puts the keyboard in it; `editing` says it is there.
    init(
        name: String, saved: String, label: String, quiet: Bool = false, start: Int = 0,
        editing: Binding<Bool> = .constant(false), save: @escaping (String) -> Void
    ) {
        self.quiet = quiet
        self.start = start
        _editing = editing
        _name = State(initialValue: name)
        self.saved = saved
        self.label = label
        self.save = save
    }

    var body: some View {
        NameField(name: $name, active: focused, key: nil, large: true, quiet: quiet)
            .focused($focused)
            .onSubmit { commit() }
            .onExitCommand { name = saved; focused = false }
            // Only a changed name is saved by leaving; a proposed one waits for Return.
            .onChange(of: focused) { _, now in
                editing = now
                if !now, !saved.isEmpty { commit() }
            }
            .onChange(of: start) { focused = true }
            .accessibilityLabel(label)
    }

    private func commit() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { name = saved; return }
        focused = false
        if new != saved { save(new) }
    }
}
