import AppKit
import OSLog
import Sparkle

/// Keeps Undertone up to date, with Sparkle: once a day it reads the feed of the latest GitHub release, downloads a newer version,
/// verifies its signature and puts it in place. The new version starts when nobody is using the Mac or this app, or when the user
/// quits, or asks for it in the menu; never over a dictation, a note or a call. Info.plist has the feed, the key and the defaults.
/// All of it is off, and nothing in the app mentions it, in a build made without `AUTO_UPDATE=true` (scripts/bundle.sh).
@MainActor
final class Updates: NSObject {
    static let shared = Updates()

    /// Whether this build updates itself.
    static let isOn = Bundle.main.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool ?? false

    /// How long the keyboard and the mouse have been still before the new version starts on its own.
    private static let stillness: TimeInterval = 5 * 60

    private let log = Logger(subsystem: "Undertone", category: "updates")
    private lazy var sparkle = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    private var timer: Timer?
    /// A dictation, a note or a call that a restart would cut.
    private var isBusy: () -> Bool = { false }
    /// What Sparkle waits for to restart, asked for while busy.
    private var postponed: (() -> Void)?
    private var restart: (() -> Void)?

    /// The version downloaded and verified, that a restart puts in place.
    private(set) var ready: String?
    /// The version found and not downloaded, when updates are not automatic.
    private(set) var found: String?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var canRestart: Bool { !isBusy() }

    /// New versions are downloaded and installed without asking. Off, the menu says there is one.
    var isAutomatic: Bool {
        get { sparkle.updater.automaticallyChecksForUpdates && sparkle.updater.automaticallyDownloadsUpdates }
        set {
            // There is nothing to download without looking for it.
            if newValue { sparkle.updater.automaticallyChecksForUpdates = true }
            sparkle.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    func start(isBusy: @escaping () -> Bool) {
        guard Self.isOn else { return }
        self.isBusy = isBusy
        sparkle.startUpdater()
    }

    /// The menu's "Check for Updates…". Sparkle says what it found; an update already downloaded only needs the restart.
    func checkNow() {
        guard let ready else { return sparkle.checkForUpdates(nil) }
        let alert = NSAlert()
        alert.messageText = String(localized: "Update available: \(ready)")
        alert.informativeText = String(localized: "You have \(Self.currentVersion).")
        if canRestart { alert.addButton(withTitle: String(localized: "Restart Now")) }
        alert.addButton(withTitle: String(localized: "Later"))
        NSApp.comeForward()
        if alert.runModal() == .alertFirstButtonReturn { restartNow() }
    }

    /// Into the new version, unless something would be cut.
    func restartNow() {
        guard canRestart else { return }
        restart?()
    }

    /// Looks every half minute for the moment to restart, once there is a reason to.
    private func waitForTheMoment() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func look() {
        guard canRestart else { return }
        if let postponed {
            self.postponed = nil
            postponed()
        } else if ready != nil, Self.isLeftAlone {
            log.info("nobody is here: restarting into the new version")
            restart?()
        }
    }

    /// No window of ours is open, and the keyboard and the mouse have been still for a while.
    private static var isLeftAlone: Bool {
        guard !NSApp.windows.contains(where: { $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }),
              let anyInput = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) >= stillness
    }
}

extension Updates: SPUUpdaterDelegate {
    /// Downloaded and verified. Sparkle installs it at the next quit; true, because the restart before then is ours to choose.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        log.info("version \(item.displayVersionString, privacy: .public) is ready")
        ready = item.displayVersionString
        restart = immediateInstallationBlock
        waitForTheMoment()
        return true
    }

    /// "Install and Relaunch" in Sparkle's window while a note is being taken: it waits for the end of the note.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard isBusy() else { return false }
        postponed = installHandler
        waitForTheMoment()
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        log.info("update: \(error.localizedDescription, privacy: .public)")
    }
}

extension Updates: @MainActor SPUStandardUserDriverDelegate {
    /// A scheduled check never opens a window over what the user is doing: the menu has the news.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        found = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() {
        found = nil
    }
}
