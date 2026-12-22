import AppKit
import FluidAudio
import ServiceManagement
import UndertoneCore

/// The menu bar item: what is missing, the notes, the dictations, the microphone, Settings, Quit.
/// Built again each time it opens, from what the controller says now.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    /// Always the same icon: the island on the screen shows the recording.
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private unowned let controller: Controller

    init(controller: Controller) {
        self.controller = controller
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        item.button?.image = Mark.menuBarImage()
    }

    /// Opens the menu, as a click on the item does: for "Change" when the microphone heard nothing.
    func open() {
        item.button?.performClick(nil)
    }

    /// As short as it can be: what is wrong, if anything; past notes and the note; the last dictation and the earlier ones;
    /// the microphone; Settings; Quit. Dictation itself is fn, anywhere, and needs no item.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if let problem = controller.problem { menu.addItem(disabled(problem)) }
        if Permissions.microphone != .authorized {
            menu.addItem(action(String(localized: "Allow Microphone…")) { [weak controller] in controller?.askMicrophone() })
        }
        if !Permissions.accessibility {
            menu.addItem(action(String(localized: "Allow Accessibility…")) { Permissions.promptAccessibility(); Permissions.openAccessibilitySettings() })
        }
        if menu.items.count > 0 { menu.addItem(.separator()) }

        let note = action(controller.isTakingNote ? String(localized: "Stop Note") : String(localized: "Start Note")) { [weak controller] in controller?.toggleNote() }
        note.keyEquivalent = "m"
        note.keyEquivalentModifierMask = .option
        menu.addItem(note)
        if controller.hasNote {
            let title = controller.isTakingNote ? String(localized: "Show Note") : String(localized: "Show Last Note")
            menu.addItem(action(title) { [weak controller] in controller?.showNote() })
        }
        menu.addItem(submenu(String(localized: "Past Notes"), notesMenu()))

        menu.addItem(.separator())
        let dictations = Array(controller.history.entries.prefix(20))
        let last = action(String(localized: "Copy Last Dictation")) { if let text = dictations.first?.text { Inserter.copy(text) } }
        last.isEnabled = !dictations.isEmpty
        menu.addItem(last)
        let past = NSMenu()
        for entry in dictations {
            let row = action(Self.excerpt(entry.text)) { Inserter.copy(entry.text) }
            row.toolTip = entry.text
            past.addItem(row)
        }
        if !dictations.isEmpty { past.addItem(.separator()) }
        past.addItem(action(String(localized: "Show History File")) { NSWorkspace.shared.activateFileViewerSelecting([Paths.history]) })
        menu.addItem(submenu(String(localized: "Past Dictations"), past))

        menu.addItem(.separator())
        menu.addItem(submenu(String(localized: "Microphone"), microphoneMenu()))
        menu.addItem(submenu(String(localized: "Spoken Language") + (SpokenLanguage.chosen.map { ": " + SpokenLanguage.name($0) } ?? ""), languageMenu()))
        if Voices.enabled || !VoiceNames.shared.book.people.isEmpty {
            menu.addItem(submenu(String(localized: "Voices"), voicesMenu()))
        }
        menu.addItem(submenu(String(localized: "Settings"), settingsMenu()))

        menu.addItem(.separator())
        if let update = Updates.shared.available {
            menu.addItem(action(String(localized: "Download Undertone \(update.version)…")) { Updates.shared.open() })
        }
        menu.addItem(action(String(localized: "Check for Updates…")) { Updates.shared.checkNow() })
        menu.addItem(disabled(String(localized: "Version \(Updates.currentVersion)")))

        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Quit Undertone"), key: "q") { NSApp.terminate(nil) })
    }

    private func notesMenu() -> NSMenu {
        let list = NSMenu()
        for note in Notes.recent(10) {
            list.addItem(action(Self.noteDate(note.date)) { NSWorkspace.shared.open(note.url) })
        }
        if list.items.isEmpty { list.addItem(disabled(String(localized: "No notes yet"))) }
        list.addItem(.separator())
        list.addItem(action(String(localized: "Open Notes Folder")) {
            try? FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Notes.folder)
        })
        return list
    }

    private func microphoneMenu() -> NSMenu {
        let list = NSMenu()
        let automatic = action(String(localized: "Automatic") + (Microphones.current().map { " (\($0.name))" } ?? "")) { Microphones.chosenUID = nil }
        automatic.state = Microphones.chosenUID == nil ? .on : .off
        list.addItem(automatic)
        list.addItem(.separator())
        for input in Microphones.inputs() {
            let uid = input.device.uid
            let row = action(input.name) { Microphones.chosenUID = uid }
            row.state = Microphones.chosenUID == uid ? .on : .off
            list.addItem(row)
        }
        return list
    }

    private func languageMenu() -> NSMenu {
        let list = NSMenu()
        let automatic = action(String(localized: "Automatic")) { SpokenLanguage.chosen = nil }
        automatic.state = SpokenLanguage.chosen == nil ? .on : .off
        list.addItem(automatic)
        list.addItem(.separator())
        for language in Language.allCases.sorted(by: { SpokenLanguage.name($0) < SpokenLanguage.name($1) }) {
            let row = action(SpokenLanguage.name(language)) { SpokenLanguage.chosen = language }
            row.state = SpokenLanguage.chosen == language ? .on : .off
            list.addItem(row)
        }
        return list
    }

    /// The voices of the last dictation, to give each a name, and the named ones, to rename or forget.
    private func voicesMenu() -> NSMenu {
        let names = VoiceNames.shared
        let list = NSMenu()
        list.addItem(.sectionHeader(title: String(localized: "Last Dictation")))
        for heard in names.last {
            let label = heard.name ?? String(localized: "Voice \(heard.number)")
            let row = action("\(label): “\(VoiceNames.excerpt(heard.words))”") { [weak controller] in controller?.nameVoice(heard) }
            row.toolTip = String(localized: "Click to say whose voice it is")
            list.addItem(row)
        }
        if names.last.isEmpty { list.addItem(disabled(String(localized: "Dictate with someone, then name the voices here"))) }
        guard !names.book.people.isEmpty else { return list }
        list.addItem(.sectionHeader(title: String(localized: "Known Voices")))
        for person in names.book.people.map(\.name) {
            let choices = NSMenu()
            choices.addItem(action(String(localized: "Rename…")) { [weak controller] in controller?.renameVoice(person) })
            choices.addItem(action(String(localized: "Forget This Voice")) { names.forget(person) })
            list.addItem(submenu(person, choices))
        }
        return list
    }

    /// The calls notes can start in by themselves, and the apps each is seen in: Meet in any browser, so always listed; the
    /// others only when installed.
    private static let autoApps: [(name: String, bundles: Set<String>)] = [
        ("Google Meet", CallApps.browsers),
        ("Zoom", ["us.zoom.xos"]),
        ("Microsoft Teams", ["com.microsoft.teams", "com.microsoft.teams2"]),
        ("Webex", ["com.cisco.webexmeetingsapp", "Cisco-Systems.Spark"]),
        ("Slack", ["com.tinyspeck.slackmacgap"]),
        ("FaceTime", ["com.apple.FaceTime"]),
    ]

    /// One level, in sections: what notes do, where they start by themselves, dictation, and Undertone itself. A setting's
    /// state is its checkmark; a line under it only when it needs something.
    private func settingsMenu() -> NSMenu {
        let list = NSMenu()

        list.addItem(.sectionHeader(title: String(localized: "Notes")))
        list.addItem(toggle(String(localized: "Offer Notes for Calls"), controller.offersNotesForCalls) { [weak controller] in
            controller?.offersNotesForCalls.toggle()
        })
        list.addItem(toggle(String(localized: "Capture Shared Screens"), controller.capturesSharedScreens) { [weak controller] in
            controller?.capturesSharedScreens.toggle()
        })
        if controller.capturesSharedScreens, !SharedScreen.permitted {
            let needs = action(String(localized: "Needs Screen Recording · Open Settings…")) { SharedScreen.requestPermission() }
            needs.indentationLevel = 1
            list.addItem(needs)
        }
        if Smart.isAvailable {
            list.addItem(toggle(String(localized: "Smart Cleanup"), Smart.inNotes) { Smart.toggle(Smart.notesKey) })
        }

        // Where notes start by themselves, with 5 seconds to stop them: the same choice as Yes after the first notes.
        list.addItem(.sectionHeader(title: String(localized: "Start Notes Automatically")))
        for app in Self.autoApps where app.name == "Google Meet"
            || app.bundles.contains(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
            let on = !controller.autoNotes.isDisjoint(with: app.bundles)
            list.addItem(toggle(app.name, on) { [weak controller] in
                guard let controller else { return }
                if on { controller.autoNotes.subtract(app.bundles) } else { controller.autoNotes.formUnion(app.bundles) }
            })
        }

        list.addItem(.sectionHeader(title: String(localized: "Dictation")))
        let preview = toggle(String(localized: "Text Preview"), CaretLine.enabled) { CaretLine.enabled.toggle() }
        preview.view?.toolTip = String(localized: "Shows what you say above the cursor while you dictate")
        list.addItem(preview)
        if Smart.isAvailable {
            list.addItem(toggle(String(localized: "Smart Cleanup"), Smart.inDictation) { Smart.toggle(Smart.dictationKey) })
        }

        let voices = toggle(String(localized: "Tell Voices Apart"), Voices.enabled) { Voices.toggle() }
        voices.view?.toolTip = String(localized: "When two or more people speak in a dictation, writes each one on their own line")
        list.addItem(voices)
        if Voices.state == .preparing || Voices.state == .failed {
            let state = disabled(Voices.state == .preparing
                ? String(localized: "Preparing… a few minutes the first time")
                : String(localized: "Not ready. Turn it off and on to try again."))
            state.indentationLevel = 1
            list.addItem(state)
        }

        list.addItem(.sectionHeader(title: "Undertone"))
        list.addItem(toggle(String(localized: "Show Pill When Idle"), controller.showsPillWhenIdle) { [weak controller] in
            controller?.showsPillWhenIdle.toggle()
        })
        list.addItem(toggle(String(localized: "Play Sounds"), Sounds.on) { Sounds.on.toggle() })
        list.addItem(toggle(String(localized: "Launch at Login"), SMAppService.mainApp.status == .enabled) {
            let service = SMAppService.mainApp
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        })
        // The files and screens that open elsewhere, apart from the switches. The vocabulary is for dictation and notes alike.
        list.addItem(.separator())
        let vocabulary = action(String(localized: "Edit Vocabulary…")) { NSWorkspace.shared.open(Paths.vocabulary) }
        vocabulary.toolTip = String(localized: "Names and words to write the way you spell them, in dictation and notes")
        list.addItem(vocabulary)
        list.addItem(action(String(localized: "Show Welcome…")) { [weak controller] in controller?.showWelcome() })
        return list
    }

    /// A setting with its checkmark. A click turns it on or off and the menu stays open, so several can be changed at once.
    private func toggle(_ title: String, _ on: Bool, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = ToggleRow(title: title, on: on, run: run)
        return item
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static let noteFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "d MMMM, HH:mm"
        return f
    }()

    /// "Today, 17:42", "Yesterday, 09:10", "12 December, 14:00".
    private static func noteDate(_ date: Date) -> String {
        let text = noteFormat.string(from: date)
        let calendar = Calendar.current
        guard calendar.isDateInToday(date) || calendar.isDateInYesterday(date) else { return text }
        return (calendar.isDateInToday(date) ? String(localized: "Today") : String(localized: "Yesterday")) + text[text.firstIndex(of: ",")!...]
    }

    private static func excerpt(_ text: String) -> String {
        text.count <= 60 ? text : String(text.prefix(57)) + "…"
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, key: String = "", _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = ClosureItem(title: title, key: key, run: run)
        return item
    }
}

/// A menu item that runs a closure.
@MainActor
private final class ClosureItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(title: String, key: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// A menu row that stays open when clicked: a checkmark, the title, the menu's highlight under the pointer. AppKit closes a
/// menu on any click of a plain item; a click on an item's own view does not.
@MainActor
private final class ToggleRow: NSView {
    private let run: @MainActor () -> Void
    private var on: Bool
    private var hovering = false { didSet { needsDisplay = true } }
    private let check = NSTextField(labelWithString: "✓")
    private let label: NSTextField

    init(title: String, on: Bool, run: @escaping @MainActor () -> Void) {
        self.run = run
        self.on = on
        label = NSTextField(labelWithString: title)
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        autoresizingMask = .width
        for field in [check, label] {
            field.font = .menuFont(ofSize: 0)
            field.translatesAutoresizingMaskIntoConstraints = false
            addSubview(field)
        }
        check.font = .menuFont(ofSize: 0).withWeight(.semibold)
        NSLayoutConstraint.activate([
            check.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            check.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        // As wide as its title asks; the menu then widens every row to its widest.
        setFrameSize(intrinsicContentSize)
        update()
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 26 + label.intrinsicContentSize.width + 30, height: 22)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; update() }
    override func mouseExited(with event: NSEvent) { hovering = false; update() }
    override func viewDidMoveToWindow() { hovering = false; update() }

    override func mouseUp(with event: NSEvent) {
        on.toggle()
        run()
        update()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 4, yRadius: 4).fill()
    }

    private func update() {
        check.isHidden = !on
        let color: NSColor = hovering ? .selectedMenuItemTextColor : .labelColor
        check.textColor = color
        label.textColor = color
        setAccessibilityValue(on)
    }
}

private extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        .systemFont(ofSize: pointSize, weight: weight)
    }
}
