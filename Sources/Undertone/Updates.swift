import AppKit
import OSLog
import UndertoneCore

/// Tells the user a newer release exists. Information only: the menu offers the download page; nothing installs itself.
@MainActor
final class Updates {
    static let shared = Updates()

    private let log = Logger(subsystem: "Undertone", category: "updates")
    private let lastCheckKey = "updates.lastCheck"
    private let interval: TimeInterval = 24 * 3600
    private var timer: Timer?

    /// The newer release, once a check found one.
    private(set) var available: (version: String, url: URL)?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// A few seconds after launch, then hourly wake-ups that check when 24 h have passed.
    func start() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
    }

    private func checkIfDue() async {
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= interval else { return }
        _ = await check()
    }

    /// Asks GitHub; true when it could tell, false on a network error or rate limit.
    @discardableResult
    func check() async -> Bool {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/emnlmn/undertone/releases/latest")!)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Undertone", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let release = ReleaseInfo.decode(data) else {
                log.info("update check: unusable answer (\((response as? HTTPURLResponse)?.statusCode ?? 0))")
                return false
            }
            UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            available = UpdateCheck.newerRelease(release, than: Self.currentVersion)
            return true
        } catch {
            log.info("update check failed: \(error.localizedDescription)")
            return false
        }
    }

    func open() {
        NSWorkspace.shared.open(available?.url ?? UpdateCheck.fallbackURL)
    }

    /// The menu's "Check for Updates…": says so either way.
    func checkNow() {
        Task {
            let ok = await check()
            let alert = NSAlert()
            if !ok {
                alert.messageText = String(localized: "Couldn't check for updates")
                alert.informativeText = String(localized: "Try again later.")
            } else if let available {
                alert.messageText = String(localized: "Update available: \(available.version)")
                alert.informativeText = String(localized: "You have \(Self.currentVersion).")
                alert.addButton(withTitle: String(localized: "Download…"))
                alert.addButton(withTitle: String(localized: "Later"))
            } else {
                alert.messageText = String(localized: "You're up to date (\(Self.currentVersion))")
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn, available != nil { open() }
        }
    }
}
