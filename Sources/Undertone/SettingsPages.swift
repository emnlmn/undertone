import AppKit
import FluidAudio
import ServiceManagement
import SwiftUI
import UndertoneCore

/// The settings' pages. No Save: a change is made the moment it is chosen. Everything works from the keyboard: ⌘1 to ⌘5 for the
/// pages, Tab through a page, Space for a switch, Esc back to the notes.
enum SettingsPage: String, CaseIterable {
    case general, dictation, microphones, shortcuts, voices, mcp

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .microphones: String(localized: "Microphones")
        case .shortcuts: String(localized: "Shortcuts")
        case .dictation: String(localized: "Dictation and Notes")
        case .voices: String(localized: "Voices")
        case .mcp: "MCP"
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .general: Image(systemName: "gearshape.fill")
        case .microphones: Image(systemName: "mic.fill")
        case .shortcuts: Image(systemName: "keyboard.fill")
        case .dictation: Image(systemName: "waveform")
        case .voices: Image(systemName: "person.wave.2.fill")
        case .mcp: CallMark.mcp.frame(width: 16, height: 16)
        }
    }
}

/// The page shown, and a count that goes up when a setting may have changed elsewhere: they live in UserDefaults, Core Audio
/// and macOS, which SwiftUI does not watch.
@Observable @MainActor
final class SettingsState {
    var page = SettingsPage.general {
        didSet { if oldValue == .microphones, page != .microphones { MicrophoneOrder.shared.seen() } }
    }
    var changes = 0
    /// A new voice is being recorded, over the page.
    var adding = false
}

/// The page chosen in the list.
struct SettingsPages: View {
    let controller: Controller
    let state: SettingsState
    let desk: Desk

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                Text(state.page.title)
                    .font(.system(size: 28, weight: .semibold))
                    .tracking(-0.5)
                    .padding(.bottom, -8)
                    .accessibilityAddTraits(.isHeader)
                page
            }
            .padding(.top, NotePage.bar + 11)
            .padding(.bottom, 48)
            .padding(.horizontal, NotePage.edge(desk))
            // The same column as a note's, in the middle of whatever room there is: from one to the other the title stays where it is.
            .frame(maxWidth: NotePage.words + 2 * NotePage.edge(desk), alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(OverlayScroller())
        }
        .scrollBounceBehavior(.basedOnSize)
        // Under the window's buttons the page goes out in a fade.
        .mask {
            VStack(spacing: 0) {
                Color.clear.frame(height: NotePage.bar - 14)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
            }
        }
        .id(state.page)
        .transition(.opacity)
        // AppKit gives the keyboard to the first control of a page, which may be a person's name: nothing has it until Tab or a click.
        .onAppear { DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) } }
        // A shortcut is not waited for on another page.
        .onChange(of: state.page) { Shortcuts.shared.cancel() }
        .onDisappear { Shortcuts.shared.cancel() }
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .general: GeneralPage(controller: controller, state: state, desk: desk)
        case .microphones: MicrophonesPage(order: MicrophoneOrder.shared, state: state)
        case .shortcuts: ShortcutsPage()
        case .dictation: DictationPage(controller: controller, state: state)
        case .voices: VoicesPage(names: VoiceNames.shared, state: state)
        case .mcp: MCPPage()
        }
    }
}

/// The voices model on its way, at the foot of the list, whatever page is open: nothing on a page moves for it. Gone a moment
/// after it is ready; if it failed it stays, with the way to try again.
struct VoicesStatus: View {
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
                        Button("Retry") { Voices.apply() }.buttonStyle(Steady()).fontWeight(.semibold).foregroundStyle(Style.ink)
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
    let state: SettingsState
    let desk: Desk

    private func changed() { state.changes += 1 }

    var body: some View {
        // Read here, in the page: read by the window alone, SwiftUI finds the page's inputs unchanged and leaves it as it was.
        let _ = state.changes
        Group {
            Section("Appearance", line: "For this window. The indicator at the top of the screen is always dark.") { LookPicker(desk: desk) }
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
                if Updates.isOn {
                    Switch(title: "Update Automatically", line: "Installs new versions when you aren’t using your Mac.", on: Updates.shared.isAutomatic) { Updates.shared.isAutomatic = $0; changed() }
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
    let state: SettingsState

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
    let state: SettingsState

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
                Switch(title: "Show Notes in Spotlight", line: "Finds your notes, and what was said in them, from the Mac’s search. The index stays on this Mac.", on: NoteIndex.shared.isOn) {
                    NoteIndex.shared.isOn = $0; changed()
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
    let state: SettingsState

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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 24)], spacing: 32) {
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

/// The notes given to AI agents: nothing is turned on here, an agent is told in its own settings how to start `Undertone --mcp`.
private struct MCPPage: View {
    private let list = AgentList.shared

    var body: some View {
        Group {
            Section("Connect an Agent", line: "Undertone adds itself to the agent's settings and changes nothing else in them.") {
                if let found = list.found {
                    if found.isEmpty { RowLabel(title: "No Agent Found on This Mac", line: "Set one up by hand, below.") }
                    if found.count > 1 { all }
                    VStack(spacing: 4) { ForEach(found) { AgentRow(found: $0, list: list) } }
                }
            }
            Section("Set Up by Hand", line: "For an agent that isn't above.") {
                CopyRow(title: "Claude Code", line: "A command to paste in Terminal.", button: "Copy Command") { AgentSetup.claudeCommand }
                CopyRow(title: "Other Clients", line: "For the configuration file of Claude Desktop, Cursor and other MCP clients.", button: "Copy JSON") { AgentSetup.json }
            }
            Section("What an Agent Can Do", line: "It can't delete a note or change a transcript.") {
                RowLabel(title: "Read and Search", line: "Titles, people, tags, summaries, what was said and the text on shared screens.")
                RowLabel(title: "Write in a Note", line: "A summary, a title or tags, also while the note is being taken.")
                RowLabel(title: "Start a Note", line: "You hear it and see it start, and have 5 seconds to stop it. It can end only a note it started.")
            }
            Section("Where Your Notes Go", line: "Undertone sends nothing anywhere. What an agent reads goes to the model it uses, which may be in the cloud.") { EmptyView() }
        }
        .task { await list.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await list.refresh() } }
    }

    /// Connects those that are not, then takes them all away: it stays where it is while the ones below it change.
    private var all: some View {
        let waiting = list.waiting, connected = list.connected
        return HStack(spacing: 20) {
            RowLabel(title: "All of Them", line: "An agent you connect can read all your notes.")
            if !list.busy.isEmpty {
                ProgressView().controlSize(.small).frame(height: 30)
            } else if !waiting.isEmpty {
                Button { list.connect(waiting) } label: { SmallLabel { Text("Connect All") } }.buttonStyle(PillPress())
            } else if !connected.isEmpty {
                Button { list.disconnect(connected) } label: { SmallLabel { Text("Disconnect All") } }.buttonStyle(PillPress())
            }
        }
        .frame(minHeight: 34)
    }
}

/// An agent on this Mac: its icon and a switch, on when it has the notes. The whole row takes the click, and lights under the pointer.
private struct AgentRow: View {
    let found: AgentConnections.Found
    let list: AgentList

    /// How far the light goes past the page's column, where the icon and the switch stay.
    private static let margin: CGFloat = 12

    @State private var hovering = false
    @FocusState private var focused: Bool
    /// The keyboard's place is shown only to who came with the keyboard.
    @State private var ringed = false

    private var name: String { found.agent.name }
    private var connected: Bool { found.state == .connected }
    private var busy: Bool { list.busy.contains(found.id) }

    var body: some View {
        HStack(spacing: 14) {
            icon.frame(width: 32, height: 32)
            HStack(spacing: 20) {
                // A name, the same in every language.
                RowLabel(title: LocalizedStringKey(name), line: line)
                ZStack {
                    if busy { ProgressView().controlSize(.small) } else { SwitchTrack(on: connected) }
                }
                .frame(width: 42, height: 24)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .padding(.horizontal, Self.margin)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Style.ink.opacity(hovering && !busy ? 0.06 : 0)) }
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Style.light, lineWidth: ringed ? 2 : 0) }
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .onHover { hovering = $0 }
        .animation(Style.fade, value: hovering)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.space) { toggle(); return .handled }
        .onChange(of: focused) { _, now in ringed = now && NSApp.currentEvent?.type == .keyDown }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(connected ? String(localized: "On") : String(localized: "Off"))
        .accessibilityHint(line.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityAction { toggle() }
        .padding(.horizontal, -Self.margin)
    }

    private func toggle() {
        guard !busy else { return }
        connected ? list.disconnect([found]) : list.connect([found])
    }

    @ViewBuilder private var icon: some View {
        if let app = found.app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable()
        } else {
            // The size an app's icon has inside its margin.
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Style.ink.opacity(0.1)).padding(3)
                .overlay { Image(systemName: "terminal").font(.system(size: 13, weight: .medium)).foregroundStyle(Style.dim) }
        }
    }

    private var line: LocalizedStringKey? {
        switch list.news[found.id] {
        case .connected(let open?): return "Connected. Quit and reopen \(open) to use it now."
        case .connected(nil): return "Connected, from the next time you open it."
        case .failed(.unreadable(let file)): return "\(file) can't be read. Nothing was changed."
        case .failed(.refused): return "\(name) didn't take the change. Set it up by hand, below."
        case .failed(.notInstalled): return "Move Undertone to the Applications folder first."
        case nil: break
        }
        switch found.state {
        case .off: return nil
        case .connected: return "Connected"
        case .stale: return "Turned off, or set up for another copy of Undertone."
        case .unreadable: return "\(list.settings(of: found.agent)) can't be read."
        }
    }
}

/// Something to paste elsewhere, and the button that copies it.
private struct CopyRow: View {
    let title: LocalizedStringKey
    let line: LocalizedStringKey
    let button: LocalizedStringKey
    let text: () -> String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 20) {
            RowLabel(title: title, line: line)
            Button {
                Inserter.copy(text())
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                SmallLabel { Text(copied ? "Copied" : button) }
            }
            .buttonStyle(PillPress())
        }
    }
}

/// What a client is given to start this app as an MCP server.
private enum AgentSetup {
    private static var path: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

    static var claudeCommand: String {
        // Quoted for the shell, whatever the folder is called.
        "claude mcp add --scope user undertone -- '" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "' --mcp"
    }

    /// As the clients that are set up with a file take it.
    static var json: String {
        let servers: [String: Any] = ["mcpServers": ["undertone": ["command": path, "args": ["--mcp"]] as [String: Any]]]
        let data = try? JSONSerialization.data(withJSONObject: servers, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data ?? Data(), as: UTF8.self)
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

/// The three looks, each as a small window of its own: a click dresses this one at once.
private struct LookPicker: View {
    let desk: Desk
    @Namespace private var ring

    var body: some View {
        HStack(spacing: 20) {
            ForEach(Look.allCases, id: \.self) { look in
                let on = desk.look == look
                Button { withAnimation(Style.slide) { desk.look = look } } label: {
                    VStack(spacing: 8) {
                        ZStack {
                            if look == .automatic {
                                Sheet(dark: false)
                                Sheet(dark: true).mask { GeometryReader { Rectangle().frame(width: $0.size.width / 2).offset(x: $0.size.width / 2) } }
                            } else { Sheet(dark: look == .dark) }
                        }
                        .frame(width: 112, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Style.ink.opacity(0.16), lineWidth: 1) }
                        .padding(4)
                        .overlay { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Style.light, lineWidth: 2).matchedGeometryEffect(id: "ring", in: ring) } }
                        Text(verbatim: look.name).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Style.ink : Style.dim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PillPress())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.leading, -4)
    }

    /// The window itself, small: the list with a row lit, a title, a note's shape.
    private struct Sheet: View {
        let dark: Bool

        var body: some View {
            let paper = dark ? Color(white: 0.05) : Color(red: 0.98, green: 0.975, blue: 0.96)
            let ink = dark ? Color(red: 0.93, green: 0.92, blue: 0.89) : Color(red: 0.09, green: 0.085, blue: 0.075)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
                func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ opacity: Double) {
                    context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: min(3, height / 2)), with: .color(ink.opacity(opacity)))
                }
                bar(8, 20, 28, 11, 0.2)
                for row in 0..<3 { bar(11, 24 + CGFloat(row) * 13, row == 1 ? 16 : 21, 3, row == 0 ? 0.9 : 0.4) }
                bar(46, 20, 34, 5, 0.95)
                for (index, height) in [4, 9, 6, -5, -10, -6, 3, 8, -7, -4, 6, 10].enumerated() {
                    let height = CGFloat(height)
                    bar(46 + CGFloat(index) * 4.6, height > 0 ? 42 - height : 42.5, 2, abs(height), 0.85)
                }
                bar(46, 58, 54, 3, 0.4)
            }
        }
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
            Capsule().strokeBorder(Style.ink.opacity(on ? 0 : 0.38), lineWidth: 2)
            Circle().fill(on ? Style.paper : Style.ink.opacity(0.75))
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
                .buttonStyle(Steady())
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
            .foregroundStyle(Style.ink.opacity(0.9))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(Capsule().fill(Style.ink.opacity(hovering ? 0.18 : 0.1)))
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
            .buttonStyle(Steady())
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
