import AppKit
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
            menu.addItem(action("Allow Microphone…") { [weak controller] in controller?.askMicrophone() })
        }
        if !Permissions.accessibility {
            menu.addItem(action("Allow Accessibility…") { Permissions.promptAccessibility(); Permissions.openAccessibilitySettings() })
        }
        if menu.items.count > 0 { menu.addItem(.separator()) }

        menu.addItem(submenu("Past Notes", notesMenu()))
        let note = action(controller.isTakingNote ? "Stop Note" : "Start Note") { [weak controller] in controller?.toggleNote() }
        note.keyEquivalent = "m"
        note.keyEquivalentModifierMask = .option
        menu.addItem(note)
        if controller.isTakingNote {
            menu.addItem(action("Show Note") { [weak controller] in controller?.showNote() })
        }

        menu.addItem(.separator())
        let dictations = Array(controller.history.entries.prefix(20))
        let last = action("Copy Last Dictation") { if let text = dictations.first?.text { Inserter.copy(text) } }
        last.isEnabled = !dictations.isEmpty
        menu.addItem(last)
        let past = NSMenu()
        for entry in dictations {
            let row = action(Self.excerpt(entry.text)) { Inserter.copy(entry.text) }
            row.toolTip = entry.text
            past.addItem(row)
        }
        if !dictations.isEmpty { past.addItem(.separator()) }
        past.addItem(action("Show History File") { NSWorkspace.shared.activateFileViewerSelecting([Paths.history]) })
        menu.addItem(submenu("Past Dictations", past))

        menu.addItem(.separator())
        menu.addItem(submenu("Microphone", microphoneMenu()))
        menu.addItem(submenu("Settings", settingsMenu()))

        menu.addItem(.separator())
        if let update = Updates.shared.available {
            menu.addItem(action("Update available: \(update.version) — Download…") { Updates.shared.open() })
        }
        menu.addItem(action("Check for Updates…") { Updates.shared.checkNow() })
        menu.addItem(disabled("Undertone \(Updates.currentVersion)"))
        menu.addItem(action("Quit Undertone", key: "q") { NSApp.terminate(nil) })
    }

    private func notesMenu() -> NSMenu {
        let list = NSMenu()
        for note in Notes.recent(10) {
            list.addItem(action(Self.noteDate(note.date)) { NSWorkspace.shared.open(note.url) })
        }
        if list.items.isEmpty { list.addItem(disabled("No notes yet")) }
        list.addItem(.separator())
        list.addItem(action("Open Notes Folder") {
            try? FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Notes.folder)
        })
        return list
    }

    private func microphoneMenu() -> NSMenu {
        let list = NSMenu()
        let automatic = action("Automatic" + (Microphones.current().map { " (\($0.name))" } ?? "")) { Microphones.chosenUID = nil }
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

    private func settingsMenu() -> NSMenu {
        let list = NSMenu()
        let offers = action("Offer Notes for Calls") { [weak controller] in controller?.offersNotesForCalls.toggle() }
        offers.state = controller.offersNotesForCalls ? .on : .off
        list.addItem(offers)
        let pill = action("Show Pill When Idle") { [weak controller] in controller?.showsPillWhenIdle.toggle() }
        pill.state = controller.showsPillWhenIdle ? .on : .off
        list.addItem(pill)
        let sounds = action("Play Sounds") { Sounds.on.toggle() }
        sounds.state = Sounds.on ? .on : .off
        list.addItem(sounds)
        if Smart.isAvailable {
            let dictation = action("Smart Cleanup in Dictation") { Smart.inDictation.toggle(); Smart.warmUp() }
            dictation.state = Smart.inDictation ? .on : .off
            list.addItem(dictation)
            let notes = action("Smart Cleanup in Notes") { Smart.inNotes.toggle(); Smart.warmUp() }
            notes.state = Smart.inNotes ? .on : .off
            list.addItem(notes)
        }
        let login = action("Launch at Login") {
            let service = SMAppService.mainApp
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        list.addItem(login)
        list.addItem(.separator())
        list.addItem(action("Edit Vocabulary…") { NSWorkspace.shared.open(Paths.vocabulary) })
        list.addItem(action("Show Welcome…") { [weak controller] in controller?.showWelcome() })
        return list
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static let noteFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM, HH:mm"
        return f
    }()

    /// "Today, 17:42", "Yesterday, 09:10", "12 December, 14:00".
    private static func noteDate(_ date: Date) -> String {
        let text = noteFormat.string(from: date)
        let calendar = Calendar.current
        guard calendar.isDateInToday(date) || calendar.isDateInYesterday(date) else { return text }
        return (calendar.isDateInToday(date) ? "Today" : "Yesterday") + text[text.firstIndex(of: ",")!...]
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
