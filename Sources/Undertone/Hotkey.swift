import OSLog
import AppKit
import UndertoneCore

/// The fn key is Undertone's. Two things keep macOS from acting on it:
///
/// - "Press 🌐 key to" is set to Do Nothing when Undertone starts, the value Keyboard settings writes: no emoji picker, no
///   input source, no Apple dictation on a tap of fn.
/// - fn's own events are taken before the apps see them. fn with another key (fn-arrow, fn-F1) still works: those keys carry
///   fn in their own flags. (Not at the HID level: there fn comes with events of its own that read as another key, and a
///   double tap is cancelled.)
///
/// The event tap needs Accessibility: `install` is called again once it is granted.
@MainActor
final class Hotkey {
    private static let log = Logger(subsystem: "Undertone", category: "hotkey")

    /// Sets "Press 🌐 key to" to Do Nothing, once, if it is anything else.
    static func silenceFnKey() {
        let domain = "com.apple.HIToolbox" as CFString
        let key = "AppleFnUsageType" as CFString
        let usage = (CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? NSNumber)?.intValue
        guard usage != 0 else { return }
        CFPreferencesSetValue(key, 0 as CFNumber, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        log.info("“Press 🌐 key to” was \(usage.map(String.init) ?? "unset", privacy: .public): set to Do Nothing")
    }

    private static let fnKey: Int64 = 63
    private static let escapeKey: Int64 = 53
    /// The 🌐 key's own key event, on keyboards that have one: part of fn, not another key.
    private static let globeKey: Int64 = 179

    private let handler: (HoldGesture.Event) -> Void
    private var tap: CFMachPort?
    private var fnIsDown = false

    init(handler: @escaping (HoldGesture.Event) -> Void) {
        self.handler = handler
    }

    func install() {
        remove()
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, hotkey in
                let hotkey = Unmanaged<Hotkey>.fromOpaque(hotkey!).takeUnretainedValue()
                let keep = MainActor.assumeIsolated { hotkey.receive(type, event) }
                return keep ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Self.log.error("fn: no event tap (Accessibility not granted?)")
            return
        }
        Self.log.info("fn: event tap on")
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    func remove() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        self.tap = nil
    }

    /// Whether the event goes on to the app: all but fn's own.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged where key == Self.fnKey:
            let down = event.flags.contains(.maskSecondaryFn)
            if down != fnIsDown {
                fnIsDown = down
                handler(down ? .fnDown(now) : .fnUp(now))
            }
            return false
        case .flagsChanged:
            // Another modifier with fn held: fn is a modifier here, not a dictation.
            if fnIsDown { handler(.otherKey) }
        case .keyDown where key == Self.globeKey:
            return false
        case .keyDown:
            handler(key == Self.escapeKey ? .escape : .otherKey)
        default:
            break
        }
        return true
    }
}

/// fn held in one of Undertone's own windows to draw a voice: not a dictation. Before Accessibility is granted fn is heard only
/// here, from the window's own events; afterwards the hotkey takes it first and asks `takes`.
@MainActor
final class FnHold {
    static let shared = FnHold()

    private struct Listener {
        weak var owner: AnyObject?
        /// Whether a press is for it now.
        let wants: () -> Bool
        let down: () -> Void
        let up: () -> Void
    }

    /// The last to begin is asked first.
    private var listeners: [Listener] = []
    /// The one fn went down for: the release is its too, whatever is in front by then.
    private var holding: Listener?
    private var monitor: Any?

    func begin(_ owner: AnyObject, wants: @escaping () -> Bool, down: @escaping () -> Void, up: @escaping () -> Void) {
        end(owner)
        listeners.append(Listener(owner: owner, wants: wants, down: down, up: up))
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let (key, down, at) = (event.keyCode, event.modifierFlags.contains(.function), event.timestamp)
            if key == 63 { MainActor.assumeIsolated { _ = self?.takes(down ? .fnDown(at) : .fnUp(at)) } }
            return event
        }
    }

    func end(_ owner: AnyObject) {
        listeners.removeAll { $0.owner == nil || $0.owner === owner }
        if holding?.owner === owner { holding = nil }
        if listeners.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    func takes(_ event: HoldGesture.Event) -> Bool {
        switch event {
        case .fnDown:
            guard holding == nil, NSApp.isActive, let listener = listeners.last(where: { $0.owner != nil && $0.wants() }) else { return false }
            holding = listener
            listener.down()
            // The hotkey hears the release wherever it goes. Without Accessibility there is only this app's own window: if another
            // app has come in front, the key itself is asked. Never with the hotkey on: it takes fn's events, and macOS then
            // says the key is up while it is down.
            if !Permissions.accessibility {
                Task {
                    while holding != nil, NSApp.isActive || NSEvent.modifierFlags.contains(.function) {
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                    _ = takes(.fnUp(ProcessInfo.processInfo.systemUptime))
                }
            }
            return true
        case .fnUp:
            guard let listener = holding else { return false }
            holding = nil
            listener.up()
            return true
        default:
            return false
        }
    }
}

import Carbon.HIToolbox

/// A system-wide shortcut through Carbon's hot keys: the keystroke is taken, so the front app never sees it (⌥M would type "µ"),
/// and no permission is needed.
@MainActor
final class GlobalShortcut {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    private var ref: EventHotKeyRef?
    private var id: UInt32 = 0

    /// `keyCode` is a virtual key (kVK_ANSI_M), `modifiers` Carbon's (optionKey, cmdKey…).
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        Self.installHandler()
        let id = Self.nextID
        Self.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x556E_6474), id: id)  // 'Undt'
        guard RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr
        else { return nil }
        Self.actions[id] = action
        self.id = id
    }

    /// Gives the keystroke back to the front app, for a shortcut that lasts only as long as what it answers.
    func remove() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.actions[id] = nil
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
            )
            let id = hotKeyID.id
            MainActor.assumeIsolated { GlobalShortcut.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
