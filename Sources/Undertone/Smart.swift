import Foundation
import FoundationModels

/// The settings and the one shared `Polisher` (level 2 of the cleanup), behind the macOS 26 check.
@MainActor
enum Smart {
    static let dictationKey = "polishDictation"
    static let notesKey = "polishNotes"
    private static let timeout: Duration = .seconds(2)
    private static var shared: Any?

    static var isAvailable: Bool {
        if #available(macOS 26, *), case .available = Polisher.availability { return true }
        return false
    }

    static var inDictation: Bool {
        get { UserDefaults.standard.bool(forKey: dictationKey) }
        set { UserDefaults.standard.set(newValue, forKey: dictationKey) }
    }

    static var inNotes: Bool {
        get { UserDefaults.standard.bool(forKey: notesKey) }
        set { UserDefaults.standard.set(newValue, forKey: notesKey) }
    }

    @available(macOS 26, *)
    private static var polisher: Polisher {
        if let p = shared as? Polisher { return p }
        let p = Polisher()
        shared = p
        return p
    }

    /// Gets the model ready while the user is still speaking.
    static func prepare() {
        guard inDictation, isAvailable else { return }
        if #available(macOS 26, *) { polisher.prepare() }
    }

    /// The rules' text, polished if `enabled` and possible within 2 s; the rules' text itself otherwise.
    static func polish(_ rules: String, enabled: Bool) async -> String {
        guard enabled, isAvailable, #available(macOS 26, *) else { return rules }
        return await race(polisher, rules)
    }

    @available(macOS 26, *)
    private static func race(_ polisher: Polisher, _ rules: String) async -> String {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await polisher.polish(rules) }
            group.addTask { try? await Task.sleep(for: timeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? rules
        }
    }
}
