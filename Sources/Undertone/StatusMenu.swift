import AppKit
import ServiceManagement
import UndertoneCore

/// The menu bar item: the state, the recent dictations, the vocabulary, the permissions still missing, Launch at Login, Quit.
/// Built again each time it opens, from what the controller says now.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let controller: Controller

    init(controller: Controller) {
        self.controller = controller
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        setIcon(recording: false)
    }

    func setIcon(recording: Bool) {
        let name = recording ? "waveform.circle.fill" : "waveform"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Undertone")
        image?.isTemplate = true
        item.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(disabled(controller.stateLine))

        if Permissions.microphone != .authorized {
            menu.addItem(action("Allow Microphone…") { [weak controller] in controller?.askMicrophone() })
        }
        if !Permissions.accessibility {
            menu.addItem(action("Allow Accessibility…") { Permissions.promptAccessibility(); Permissions.openAccessibilitySettings() })
        }
        if let usage = Permissions.fnUsage, usage != 0 {
            menu.addItem(action("Set “Press 🌐 key to” to “Do Nothing”…") { Permissions.openKeyboardSettings() })
        }

        menu.addItem(.separator())

        let recent = controller.history.entries.prefix(10)
        if let last = recent.first {
            menu.addItem(action("Copy Last Dictation") { Inserter.copy(last.text) })
        }
        let recentItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        if recent.isEmpty {
            sub.addItem(disabled("Nothing dictated yet"))
        } else {
            for entry in recent {
                let row = action(Self.excerpt(entry.text)) { Inserter.copy(entry.text) }
                row.toolTip = entry.text
                sub.addItem(row)
            }
            sub.addItem(.separator())
            sub.addItem(disabled("Click a line to copy it"))
        }
        recentItem.submenu = sub
        menu.addItem(recentItem)
        menu.addItem(action("Show History File") { NSWorkspace.shared.activateFileViewerSelecting([Paths.history]) })

        let note = action(controller.isTakingNote ? "Save Note" : "Start Notetaker") { [weak controller] in controller?.toggleNote() }
        note.keyEquivalent = "m"
        note.keyEquivalentModifierMask = NSEvent.ModifierFlags.option
        menu.addItem(note)
        menu.addItem(action("Open Notes Folder") {
            try? FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Notes.folder)
        })

        let microphones = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        let list = NSMenu()
        let current = Microphones.current()
        let automatic = action("Automatic" + (current.map { " (\($0.name))" } ?? "")) { Microphones.chosenUID = nil }
        automatic.state = Microphones.chosenUID == nil ? .on : .off
        list.addItem(automatic)
        list.addItem(.separator())
        for input in Microphones.inputs() {
            let uid = input.device.uid
            let row = action(input.name) { Microphones.chosenUID = uid }
            row.state = Microphones.chosenUID == uid ? .on : .off
            list.addItem(row)
        }
        microphones.submenu = list
        menu.addItem(microphones)

        menu.addItem(.separator())
        menu.addItem(action("Edit Vocabulary…") { NSWorkspace.shared.open(Paths.vocabulary) })

        let login = action("Launch at Login") {
            let service = SMAppService.mainApp
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let pill = action("Show Pill When Idle") { [weak controller] in
            guard let controller else { return }
            controller.showsPillWhenIdle.toggle()
        }
        pill.state = controller.showsPillWhenIdle ? .on : .off
        menu.addItem(pill)

        menu.addItem(.separator())
        menu.addItem(disabled("Hold fn to dictate · double-tap fn or click the pill for hands-free · Esc cancels"))
        menu.addItem(action("Quit Undertone", key: "q") { NSApp.terminate(nil) })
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
