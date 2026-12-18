import AppKit
import CoreAudio
import UndertoneCore

/// Notices a call: an app that calls (Zoom, Teams, FaceTime, Meet in a browser…) turning its microphone on. Core Audio lists every
/// process that uses audio and says which ones are taking input; it is read every second, which costs nothing. A browser's
/// microphone is a call once a window shows one (Meet's tab title, read through Accessibility), or after it stays on a while.
/// Once per call: the same app is not offered again until its microphone goes off. macOS 14.2 and later.
@available(macOS 14.2, *)
@MainActor
final class CallWatch {
    /// A call app's microphone has come on (a browser's, and stayed on for `CallApps.browserHold`). `sure` when it is surely a
    /// call: an app that only calls, or a browser window on one; not a browser's microphone that only stayed on.
    var onCall: ((CallApps.App, _ sure: Bool) -> Void)?
    /// That app's microphone has gone off: the call has ended.
    var onEnd: ((CallApps.App) -> Void)?

    private var timer: Timer?
    /// The apps whose microphone is on, by their bundle identifier, and since when.
    private var on: [String: Date] = [:]
    /// The ones already offered in this call.
    private var offered: Set<String> = []
    /// The call apps whose microphone is on now (a browser's even before it counts as a call).
    private(set) var current: [CallApps.App] = []

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        let own = Bundle.main.bundleIdentifier ?? "Undertone"
        var apps: [String: CallApps.App] = [:]
        for id in Self.processesTakingInput() where id != own {
            if let app = CallApps.app(for: id) { apps[app.bundleID] = app }
        }
        current = Array(apps.values)
        let now = Date()
        for (id, app) in apps {
            let since = on[id] ?? now
            on[id] = since
            let shown = app.isBrowser && Self.showsCall(app)
            let held = !app.isBrowser || now.timeIntervalSince(since) >= CallApps.browserHold || shown
            if held, !offered.contains(id) {
                offered.insert(id)
                onCall?(app, !app.isBrowser || shown)
            }
        }
        for id in on.keys where apps[id] == nil {
            on[id] = nil
            if offered.remove(id) != nil, let app = CallApps.app(for: id) { onEnd?(app) }
        }
    }

    /// Whether one of the browser's windows is on a call, by its title. Needs Accessibility, which fn already needs.
    private static func showsCall(_ app: CallApps.App) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).contains { running in
            var windows: CFTypeRef?
            let element = AXUIElementCreateApplication(running.processIdentifier)
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
                  let windows = windows as? [AXUIElement]
            else { return false }
            return windows.contains { window in
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                return (title as? String).map(CallApps.isCall(windowTitle:)) ?? false
            }
        }
    }

    /// The bundle identifiers of the processes taking input from a microphone now.
    private static func processesTakingInput() -> [String] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &processes) == noErr
        else { return [] }
        return processes.compactMap { process in
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var input = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(process, &input, 0, nil, &runningSize, &running) == noErr, running != 0 else { return nil }
            var bundle: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var id = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(process, &id, 0, nil, &bundleSize, &bundle) == noErr, let bundle else { return nil }
            return bundle.takeRetainedValue() as String
        }
    }
}
