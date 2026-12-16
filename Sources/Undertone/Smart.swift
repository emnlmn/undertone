import AppKit
import Foundation
import FoundationModels
import os

/// The settings and the one shared `Polisher` (level 2 of the cleanup), behind the macOS 26 check.
@MainActor
enum Smart {
    static let dictationKey = "polishDictation"
    static let notesKey = "polishNotes"
    /// Room for the model: a menu-bar app is served after the app in front, about 2.5 s an answer. Only sentences with something
    /// to fix wait; the rest are typed at once.
    private static let timeout: Duration = .seconds(4)
    /// When the model last wrote something: after a minute idle the system lets it go cold, and the next answer takes ~2 s.
    private static var lastWarm = Date.distantPast
    private static var shared: Any?
    nonisolated private static let log = Logger(subsystem: "Undertone", category: "smart")

    static var isAvailable: Bool {
        if #available(macOS 26, *), case .available = Polisher.availability { return true }
        return false
    }

    /// Said wherever Smart Cleanup is turned on.
    static let slowerNote = String(localized: "Sentences with a correction or a list take a second or two longer to appear.")

    /// Turns a switch on or off; turning one on says, once, that it is a little slower.
    static func toggle(_ key: String) {
        let on = !UserDefaults.standard.bool(forKey: key)
        if on, !UserDefaults.standard.bool(forKey: "polishNoteShown") {
            let alert = NSAlert()
            alert.messageText = String(localized: "Smart Cleanup is a little slower")
            alert.informativeText = slowerNote + " " + String(localized: "Plain sentences are typed as fast as before.")
            alert.addButton(withTitle: String(localized: "Turn On"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(true, forKey: "polishNoteShown")
        }
        UserDefaults.standard.set(on, forKey: key)
        warmUp()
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

    /// Loads the on-device model once, at launch or when a switch is turned on, so the first dictation is not the one that pays
    /// for it (about 2 s, as long as the time limit).
    static func warmUp() {
        guard inDictation || inNotes, isAvailable, #available(macOS 26, *) else { return }
        warm()
    }

    /// A tiny answer in the background, so the model is loaded by the time the user stops speaking.
    @available(macOS 26, *)
    private static func warm() {
        guard Date().timeIntervalSince(lastWarm) > 60 else { return }
        lastWarm = Date()
        Task(priority: .high) {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Smart Cleanup")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let start = Date()
            _ = try? await Polisher.warm()
            trace("warmed in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        }
    }

    /// Gets the model ready while the user is still speaking.
    static func prepare() {
        guard inDictation, isAvailable else { return }
        if #available(macOS 26, *) {
            warm()
            polisher.prepare()
        }
    }

    /// The rules' text, polished if `enabled` and possible within 4 s; the rules' text itself otherwise.
    static func polish(_ rules: String, enabled: Bool) async -> String {
        guard enabled, isAvailable, #available(macOS 26, *) else {
            trace("skipped: enabled=\(enabled) available=\(isAvailable)")
            return rules
        }
        return await race(polisher, rules)
    }

    @available(macOS 26, *)
    private static func race(_ polisher: Polisher, _ rules: String) async -> String {
        let start = Date()
        // A menu-bar app counts as in the background: without this, App Nap and the model's scheduler give it half the speed.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Smart Cleanup")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let result = await withTaskGroup(of: String?.self) { group in
            group.addTask(priority: .high) {
                do { return try await polisher.polish(rules) } catch {
                    log.error("Smart Cleanup failed: \(String(describing: error), privacy: .public)")
                    trace("error: \(error)")
                    return nil
                }
            }
            group.addTask { try? await Task.sleep(for: timeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        lastWarm = Date()
        trace("\(result == nil ? "gave up" : result == rules ? "kept" : "changed") in \(ms) ms")
        log.notice("Smart Cleanup \(result == nil ? "gave up" : result == rules ? "kept the text" : "changed the text", privacy: .public) in \(ms) ms")
        return result ?? rules
    }

    /// One line per dictation in ~/Library/Application Support/Undertone/smart.log: what Smart Cleanup did and how long it
    /// took, never the words. The unified log does not keep the app's lines on every Mac.
    nonisolated static func trace(_ line: String) {
        let url = Paths.folder.appendingPathComponent("smart.log")
        let entry = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(entry.utf8))
            try? handle.close()
        } else {
            try? Data(entry.utf8).write(to: url)
        }
    }
}
