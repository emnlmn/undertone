import AppKit
import FluidAudio

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenu()
        let controller = Controller()
        controller.start()
        if let flag = CommandLine.arguments.firstIndex(of: "--preview"), CommandLine.arguments.count > flag + 1 {
            let state = CommandLine.arguments[flag + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { controller.preview(state) }
        }
        // `--onboarding <step> [finding|downloading|preparing|ready|failed]`: the welcome at one step, for a screenshot;
        // `--onboarding tour` plays the whole of it, for a recording.
        if let flag = CommandLine.arguments.firstIndex(of: "--onboarding"), CommandLine.arguments.count > flag + 1 {
            let step = Onboarding.Step(rawValue: CommandLine.arguments[flag + 1]) ?? .voice
            let state = CommandLine.arguments.count > flag + 2 ? CommandLine.arguments[flag + 2] : ""
            switch state {
            case "finding": controller.setup.freeze(.finding)
            case "downloading": controller.setup.freeze(.downloading(0.46))
            case "preparing": controller.setup.freeze(.preparing)
            case "ready": controller.setup.freeze(.ready)
            case "failed": controller.setup.freeze(.failed(String(localized: "The connection was lost.")))
            default: break
            }
            // `--voice <audio file>`: a recording as if it were being said, on the first step.
            let said = CommandLine.arguments.firstIndex(of: "--voice").map { CommandLine.arguments[$0 + 1] }
            // `--fresh`: as on a new Mac, before the two permissions; `--locked`: only Accessibility is missing.
            if CommandLine.arguments.contains("--fresh") { controller.setup.pretend(microphone: .notDetermined, accessibility: false) }
            if CommandLine.arguments.contains("--locked") { controller.setup.pretend(microphone: .authorized, accessibility: false) }
            if step != .voice {
                controller.setup.voice.pretend(part: 1, saying: String(localized: "Let’s move the review to Thursday afternoon and send the notes to the team."))
            }
            if let said, let samples = try? AudioConverter().resampleAudioFile(path: said) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { controller.setup.voice.play(samples) }
            }
            if CommandLine.arguments.contains("--written") { controller.setup.written = .init(words: 9, seconds: 0.18) }
            if CommandLine.arguments[flag + 1] == "tour" { controller.tourWelcome() } else { controller.showWelcome(at: step) }
        }
        self.controller = controller
    }

    /// A click on the Dock icon, there while a note is open: the note comes back in front.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showNote()
        return false
    }

    @objc private func openSettings() { controller?.showSettings() }

    /// A menu-bar app shows no menu, but its windows still need the Edit menu's key equivalents: without them ⌘V, the way a
    /// dictation is typed, does nothing in Undertone's own fields (the welcome's try-out, the note window).
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        app.submenu?.addItem(settings)
        app.submenu?.addItem(withTitle: String(localized: "Quit Undertone"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(app)
        let edit = NSMenuItem()
        let menu = NSMenu(title: String(localized: "Edit"))
        menu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = menu
        main.addItem(edit)
        return main
    }
}
