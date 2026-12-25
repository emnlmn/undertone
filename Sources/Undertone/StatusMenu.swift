import AppKit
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

    /// As short as it can be: what is wrong, if anything; the note and the notes; the last dictation and the earlier ones;
    /// the microphone; Settings; Quit. Dictation itself is a key, anywhere, and needs no item.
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
        show(.note, beside: note)
        menu.addItem(note)
        menu.addItem(action(String(localized: "Notes…")) { [weak controller] in controller?.showNotes() })
        menu.addItem(action(String(localized: "Search Everywhere…")) { [weak controller] in controller?.window.seek() })

        menu.addItem(.separator())
        let dictations = Array(controller.history.entries.prefix(20))
        let paste = action(String(localized: "Paste Last Dictation")) { [weak controller] in controller?.pasteLastDictation() }
        show(.paste, beside: paste)
        paste.isEnabled = !dictations.isEmpty
        menu.addItem(paste)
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
        menu.addItem(action(String(localized: "Settings…"), key: ",") { [weak controller] in controller?.showSettings() })

        menu.addItem(.separator())
        if let version = Updates.shared.ready {
            let title = String(localized: "Restart to Update to \(version)")
            menu.addItem(Updates.shared.canRestart ? action(title) { Updates.shared.restartNow() } : disabled(title))
        } else if let version = Updates.shared.found {
            menu.addItem(action(String(localized: "Update to Undertone \(version)…")) { Updates.shared.checkNow() })
        } else if Updates.isOn {
            menu.addItem(action(String(localized: "Check for Updates…")) { Updates.shared.checkNow() })
        }
        menu.addItem(disabled(String(localized: "Version \(Updates.currentVersion)")))

        menu.addItem(.separator())
        menu.addItem(action(String(localized: "Quit Undertone"), key: "q") { NSApp.terminate(nil) })
    }

    private func show(_ shortcut: Shortcuts.Action, beside item: NSMenuItem) {
        item.keyEquivalent = KeyName.equivalent(Shortcuts.shared[shortcut])
        item.keyEquivalentModifierMask = Shortcuts.shared[shortcut].modifiers.appKit
    }

    /// The connected ones in the owner's order, checked the one in use; a click puts one first. Then the whole list, in Settings.
    private func microphoneMenu() -> NSMenu {
        let list = NSMenu()
        let order = MicrophoneOrder.shared
        let current = order.current()?.device.uid
        for microphone in order.priority.microphones where order.connected.contains(microphone.uid) {
            let closed = microphone.kind == .builtIn && order.lidClosed
            let title = closed ? String(localized: "\(microphone.name) (lid closed)") : microphone.name
            let row = action(title) { order.move(microphone.uid, to: 0) }
            row.state = current == microphone.uid ? .on : .off
            if closed { row.action = nil }
            list.addItem(row)
        }
        list.addItem(.separator())
        list.addItem(action(String(localized: "Microphone Priority…")) { [weak controller] in controller?.showSettings(.microphones) })
        return list
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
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
