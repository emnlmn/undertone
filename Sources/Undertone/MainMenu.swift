import AppKit
import SwiftUI
import UndertoneCore

/// The menu bar, there while the window is open: everything the window does, in the place where every Mac app keeps it, in the words
/// macOS itself uses. Each item asks the desk what it can do at the moment it is looked at.
@MainActor
final class MainMenu: NSObject, NSMenuDelegate {
    private unowned let controller: Controller
    private var desk: Desk { controller.window.desk }
    private let share = NSMenu()

    init(controller: Controller) {
        self.controller = controller
        super.init()
    }

    func install() {
        let main = NSMenu()
        for menu in [app(), file(), edit(), view(), note(), window(), help()] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    // MARK: The menus

    private func app() -> NSMenu {
        let menu = NSMenu(title: "Undertone")
        menu.addItem(item(String(localized: "About Undertone")) { Self.about() })
        if Updates.isOn { menu.addItem(item(String(localized: "Check for Updates…")) { Updates.shared.checkNow() }) }
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Settings…"), ",") { [controller] in controller.showSettings() })
        menu.addItem(.separator())
        let services = NSMenuItem(title: String(localized: "Services"), action: nil, keyEquivalent: "")
        services.submenu = NSMenu()
        NSApp.servicesMenu = services.submenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(system(String(localized: "Hide Undertone"), #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(system(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(system(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(system(String(localized: "Quit Undertone"), #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private func file() -> NSMenu {
        let menu = NSMenu(title: String(localized: "menu.file"))
        menu.addItem(item(String(localized: "New Note"), "n", when: { [desk] in desk.live == nil }) { [controller] in controller.toggleNote(from: "the menu bar") })
        menu.addItem(item(String(localized: "Import Audio…"), when: { [desk] in desk.importing == nil }) { [desk] in desk.chooseAudio() })
        menu.addItem(.separator())
        menu.addItem(system(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"))
        menu.addItem(.separator())
        let sharing = NSMenuItem(title: String(localized: "Share"), action: nil, keyEquivalent: "")
        share.delegate = self
        sharing.submenu = share
        menu.addItem(sharing)
        menu.addItem(item(String(localized: "Copy as Markdown"), "c", [.command, .shift], when: { [desk] in desk.shown != nil }) { [desk] in
            if let note = desk.shown { desk.copy(note) }
        })
        menu.addItem(item(String(localized: "Show in Finder"), "r", [.command, .shift], when: { [desk] in desk.shown?.file != nil }) { [desk] in
            if let file = desk.shown?.file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        })
        menu.addItem(item(String(localized: "Open Notes Folder")) {
            try? FileManager.default.createDirectory(at: Notes.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Notes.folder)
        })
        menu.addItem(.separator())
        // Among the deleted it goes back; ⌘⌫ in a field is the field's.
        menu.addItem(item(String(localized: "Delete Note"), "\u{8}", when: { [desk, controller] in
            desk.shelf == .notes && (desk.slide != nil || desk.canDelete(desk.note)) && !controller.window.writing
        }, title: { [desk] in
            desk.slide != nil ? String(localized: "Delete Slide…") : String(localized: "Delete Note")
        }) { [desk] in
            if desk.slide != nil { desk.doubtSlide() } else if let file = desk.note?.file { desk.delete(file) }
        })
        menu.addItem(item(String(localized: "Put Back"), when: { [desk] in desk.shelf == .deleted && desk.gone != nil }) { [desk] in
            if let file = desk.gone?.file { desk.putBack(file) }
        })
        return menu
    }

    /// Its key equivalents serve every window: without them ⌘V, the way a dictation is typed, does nothing in Undertone's own fields.
    private func edit() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.addItem(system(String(localized: "Undo"), Selector(("undo:")), "z"))
        menu.addItem(system(String(localized: "Redo"), Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(system(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"))
        menu.addItem(system(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"))
        menu.addItem(system(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"))
        menu.addItem(system(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())
        func text() -> NoteText? { (NSApp.keyWindow?.firstResponder as? NoteTextView)?.text }
        menu.addItem(item(String(localized: "Highlight"), "h", [.command, .shift], when: { text()?.canMark == true }, title: {
            text()?.isMarked == true ? String(localized: "Remove Highlight") : String(localized: "Highlight")
        }) { text()?.mark() })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Search Everywhere"), "k") { [controller] in controller.window.seek() })
        return menu
    }

    private func view() -> NSMenu {
        let menu = NSMenu(title: String(localized: "View"))
        menu.addItem(item(String(localized: "Show the list"), "s", [.command, .control], title: { [desk] in
            desk.list ? String(localized: "Hide the list") : String(localized: "Show the list")
        }) { [desk] in desk.toggleList() })
        menu.addItem(item(String(localized: "Show the details"), "i", when: { [desk] in desk.shown?.recording == false }, title: { [desk] in
            desk.details ? String(localized: "Hide the details") : String(localized: "Show the details")
        }) { [desk] in desk.toggleDetails() })
        menu.addItem(item(String(localized: "Show the slides"), "s", [.command, .option], when: { [desk] in
            desk.shown.map { !$0.transcript.shots.isEmpty && !$0.transcript.lines.isEmpty } ?? false
        }, title: { [desk] in
            desk.sheet ? String(localized: "Show the text") : String(localized: "Show the slides")
        }) { [desk] in desk.toggleSheet() })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "All Notes"), on: { [desk] in desk.shelf == .notes && desk.filter.isEmpty }) { [desk] in desk.go(.notes); desk.filter = .init() })
        for kind in NoteLibrary.Filter.Kind.allCases {
            menu.addItem(item(kind.name, on: { [desk] in desk.shelf == .notes && desk.filter.kind == kind }) { [desk] in
                desk.go(.notes)
                desk.filter.kind = desk.filter.kind == kind ? nil : kind
            })
        }
        menu.addItem(item(String(localized: "With Slides"), on: { [desk] in desk.shelf == .notes && desk.filter.slides }) { [desk] in desk.go(.notes); desk.filter.slides.toggle() })
        menu.addItem(item(String(localized: "Recently Deleted"), on: { [desk] in desk.shelf == .deleted }) { [desk] in desk.go(.deleted) })
        menu.addItem(.separator())
        let looks = NSMenu()
        for look in Look.allCases { looks.addItem(item(look.name, on: { [desk] in desk.look == look }) { [desk] in desk.look = look }) }
        let appearance = NSMenuItem(title: String(localized: "Appearance"), action: nil, keyEquivalent: "")
        appearance.submenu = looks
        menu.addItem(appearance)
        return menu
    }

    private func note() -> NSMenu {
        let menu = NSMenu(title: String(localized: "menu.note"))
        menu.addItem(item(String(localized: "Start Note"), title: { [desk] in
            desk.live == nil ? String(localized: "Start Note") : String(localized: "Stop Note")
        }) { [controller] in controller.toggleNote(from: "the menu bar") })
        menu.addItem(item(String(localized: "Resume"), when: { [desk] in desk.canGoOn(desk.note) }) { [desk] in
            if let note = desk.note { desk.resume(note) }
        })
        menu.addItem(item(String(localized: "Add Audio to the Note…"), when: { [desk] in desk.canGoOn(desk.note) && desk.importing == nil }) { [desk] in
            desk.askAudio(into: desk.note)
        })
        menu.addItem(item(String(localized: "Capture Shared Screens"), when: { [desk] in desk.live?.slides != nil }, on: { [desk] in desk.live?.slides == true }) { [desk] in
            if let slides = desk.live?.slides { desk.actions.slides(!slides) }
        })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Pin"), "p", [.command, .shift], when: { [desk] in desk.shelf == .notes && desk.note?.file != nil }, title: { [desk] in
            desk.note?.pinned == true ? String(localized: "Unpin") : String(localized: "Pin")
        }) { [desk] in if let note = desk.note { desk.pin(note) } })
        menu.addItem(item(String(localized: "Rename"), when: { [desk] in desk.shelf == .notes && desk.note != nil && desk.slide == nil }) { [desk] in desk.beginRename() })
        menu.addItem(.separator())
        let (up, down) = (String(UnicodeScalar(NSUpArrowFunctionKey)!), String(UnicodeScalar(NSDownArrowFunctionKey)!))
        menu.addItem(item(String(localized: "Previous Note"), up, [.command, .option], when: { [desk] in !desk.listed.isEmpty }) { [desk] in desk.step(-1) })
        menu.addItem(item(String(localized: "Next Note"), down, [.command, .option], when: { [desk] in !desk.listed.isEmpty }) { [desk] in desk.step(1) })
        return menu
    }

    private func window() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window"))
        menu.addItem(system(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(system(String(localized: "Zoom"), #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(system(String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:))))
        NSApp.windowsMenu = menu
        return menu
    }

    private func help() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Help"))
        func page(_ title: String, _ address: String, _ key: String = "") -> NSMenuItem { item(title, key) { NSWorkspace.shared.open(URL(string: address)!) } }
        menu.addItem(page(String(localized: "Undertone Help"), "https://github.com/emnlmn/undertone#readme", "?"))
        menu.addItem(item(String(localized: "Keyboard Shortcuts")) { [controller] in controller.showSettings(.shortcuts) })
        menu.addItem(item(String(localized: "Welcome")) { [controller] in controller.showWelcome() })
        menu.addItem(.separator())
        menu.addItem(page(String(localized: "What’s New"), "https://github.com/emnlmn/undertone/releases"))
        menu.addItem(page(String(localized: "Report a Problem…"), "https://github.com/emnlmn/undertone/issues/new"))
        menu.addItem(page(String(localized: "Undertone Website"), "https://emnlmn.github.io/undertone/"))
        NSApp.helpMenu = menu
        return menu
    }

    /// The Mac's own list of where a file can go, for the note open now.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === share else { return }
        menu.removeAllItems()
        guard let file = desk.shown?.file, let services = NSSharingServicePicker(items: [file]).standardShareMenuItem.submenu else { return }
        for item in services.items {
            services.removeItem(item)
            menu.addItem(item)
        }
    }

    static func about() {
        NSApp.comeForward()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(
            string: String(localized: "Speak instead of typing. Keep every meeting in writing. All of it on your Mac."),
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        )])
    }

    // MARK: The items

    private func system(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private func item(
        _ name: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, when: @escaping @MainActor () -> Bool = { true },
        on: (@MainActor () -> Bool)? = nil, title: (@MainActor () -> String)? = nil, _ run: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let item = system(name, #selector(Act.fire), key, modifiers)
        let act = Act(when: when, on: on, says: title, run: run)
        item.target = act
        item.representedObject = act  // a menu item does not keep its target
        return item
    }

    /// What an item does, and what it says of itself when its menu opens or its keys are pressed.
    @MainActor
    private final class Act: NSObject, NSMenuItemValidation {
        private let when: @MainActor () -> Bool
        private let on: (@MainActor () -> Bool)?
        private let says: (@MainActor () -> String)?
        private let run: @MainActor () -> Void

        init(when: @escaping @MainActor () -> Bool, on: (@MainActor () -> Bool)?, says: (@MainActor () -> String)?, run: @escaping @MainActor () -> Void) {
            (self.when, self.on, self.says, self.run) = (when, on, says, run)
        }

        @objc func fire() { run() }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            if let on { item.state = on() ? .on : .off }
            if let says { item.title = says() }
            return when()
        }
    }
}
