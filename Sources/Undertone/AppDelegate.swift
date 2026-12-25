import AppKit
import CoreSpotlight
import FluidAudio

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: Controller?
    private var mainMenu: MainMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = Controller()
        mainMenu = MainMenu(controller: controller)
        mainMenu?.install()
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
            // `--again`: closed and opened once more before the voice, as from Settings.
            if CommandLine.arguments.contains("--again") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }?.close() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { controller.showWelcome(at: step) }
            }
            if CommandLine.arguments[flag + 1] == "tour" { controller.tourWelcome() } else { controller.showWelcome(at: step) }
        }
        self.controller = controller
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.quit() }

    /// A note chosen in Spotlight on macOS 14; later ones ask `OpenNote`.
    func application(_ application: NSApplication, continue activity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard activity.activityType == CSSearchableItemActionType, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        NoteDoor.enter(id)
        return true
    }

    /// A click on the Dock icon, there while a note is open: the note comes back in front.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showNote()
        return false
    }
}
