import OSLog
import AppKit
import UndertoneCore

/// The key that dictates, heard in every app: fn, or the one chosen in Settings. When it is fn, two things keep macOS from acting
/// on it:
///
/// - "Press 🌐 key to" is set to Do Nothing, the value Keyboard settings writes: no emoji picker, no input source, no Apple
///   dictation on a tap of fn. It is put back as it was when another key is chosen.
/// - fn's own events are taken before the apps see them. fn with another key (fn-arrow, fn-F1) still works: those keys carry
///   fn in their own flags. (Not at the HID level: there fn comes with events of its own that read as another key, and a
///   double tap is cancelled.)
///
/// The event tap needs Accessibility: `install` is called again once it is granted.
@MainActor
final class Hotkey {
    private static let log = Logger(subsystem: "Undertone", category: "hotkey")

    /// Where what "Press 🌐 key to" was is kept while fn is Undertone's; -1 when it had never been set.
    private static let usageBefore = "fnUsageBefore"

    /// Sets "Press 🌐 key to" to Do Nothing if it is anything else; or, with `ours` false, back to what it was.
    static func claimFnKey(_ ours: Bool) {
        let domain = "com.apple.HIToolbox" as CFString
        let key = "AppleFnUsageType" as CFString
        let usage = (CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? NSNumber)?.intValue
        let value: Int?
        if ours {
            guard usage != 0 else { return }
            UserDefaults.standard.set(usage ?? -1, forKey: usageBefore)
            value = 0
        } else {
            guard let before = UserDefaults.standard.object(forKey: usageBefore) as? Int else { return }
            UserDefaults.standard.removeObject(forKey: usageBefore)
            // Changed meanwhile in System Settings: the owner's choice stays.
            guard usage == 0 else { return }
            value = before == -1 ? nil : before
        }
        CFPreferencesSetValue(key, value.map { $0 as CFNumber }, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        log.info("“Press 🌐 key to” was \(usage.map(String.init) ?? "unset", privacy: .public): now \(value.map(String.init) ?? "unset", privacy: .public)")
    }

    private let handler: (HoldGesture.Event) -> Void
    private var tap: CFMachPort?
    private var trigger: ShortcutTrigger

    init(_ shortcut: Shortcut, handler: @escaping (HoldGesture.Event) -> Void) {
        trigger = ShortcutTrigger(shortcut)
        self.handler = handler
    }

    /// Another key from now on. One still held is let go.
    var shortcut: Shortcut {
        get { trigger.shortcut }
        set {
            if trigger.isDown { handler(.release(ProcessInfo.processInfo.systemUptime)) }
            trigger = ShortcutTrigger(newValue)
        }
    }

    var isDown: Bool { trigger.isDown }

    func install() {
        remove()
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | CGEventMask(1 << $1.rawValue) },
            callback: { _, type, event, hotkey in
                let hotkey = Unmanaged<Hotkey>.fromOpaque(hotkey!).takeUnretainedValue()
                let keep = MainActor.assumeIsolated { hotkey.receive(type, event) }
                return keep ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Self.log.error("No event tap (Accessibility not granted?)")
            return
        }
        Self.log.info("Event tap on")
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    func remove() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        self.tap = nil
    }

    /// Whether the event goes on to the app.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard let stroke = KeyStroke(type, event) else {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        // Settings is reading a new shortcut.
        if Shortcuts.shared.takes(stroke) { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let (edge, taken) = trigger.handle(stroke)
        switch edge {
        case .down:
            Shortcuts.shared.press(.dictate)
            handler(.press(now))
        case .up:
            Shortcuts.shared.release(.dictate)
            handler(.release(now))
        case nil where taken:
            break
        case nil:
            if stroke.kind == .down {
                handler(stroke.key == Shortcut.Key.escape ? .escape : .otherKey)
            } else if stroke.kind == .modifier, trigger.isDown, trigger.shortcut.isModifierAlone {
                // Another modifier with it: it is a modifier here, not a dictation.
                handler(.otherKey)
            }
        }
        return !taken
    }
}

/// The dictation key held in one of Undertone's own windows to draw a voice: not a dictation. Before Accessibility is granted it is heard only
/// here, from the window's own events; afterwards the hotkey takes it first and asks `takes`.
@MainActor
final class KeyHold {
    static let shared = KeyHold()

    private struct Listener {
        weak var owner: AnyObject?
        /// Whether a press is for it now.
        let wants: () -> Bool
        let down: () -> Void
        let up: () -> Void
    }

    /// The last to begin is asked first.
    private var listeners: [Listener] = []
    /// The one the key went down for: the release is its too, whatever is in front by then.
    private var holding: Listener?
    private var monitor: Any?
    private var trigger = ShortcutTrigger(.fn)

    func begin(_ owner: AnyObject, wants: @escaping () -> Bool, down: @escaping () -> Void, up: @escaping () -> Void) {
        end(owner)
        listeners.append(Listener(owner: owner, wants: wants, down: down, up: up))
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            guard let stroke = KeyStroke(event) else { return event }
            let at = event.timestamp
            return MainActor.assumeIsolated { self?.hears(stroke, at: at) ?? false } ? nil : event
        }
    }

    /// Whether the event was the key's, for a listener.
    private func hears(_ stroke: KeyStroke, at: TimeInterval) -> Bool {
        guard !Permissions.accessibility else { return false }
        if trigger.shortcut != Shortcuts.shared[.dictate] { trigger = ShortcutTrigger(Shortcuts.shared[.dictate]) }
        let (edge, taken) = trigger.handle(stroke)
        switch edge {
        case .down: return takes(.press(at)) && taken
        case .up: return takes(.release(at)) && taken
        case nil: return taken && holding != nil
        }
    }

    private var isPhysicallyDown: Bool {
        trigger.shortcut == .fn
            ? NSApp.isActive || NSEvent.modifierFlags.contains(.function)
            : CGEventSource.keyState(.hidSystemState, key: CGKeyCode(trigger.shortcut.key))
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
        case .press:
            guard holding == nil, NSApp.isActive, let listener = listeners.last(where: { $0.owner != nil && $0.wants() }) else { return false }
            holding = listener
            listener.down()
            // The hotkey hears the release wherever it goes. Without Accessibility there is only this app's own window: if another
            // app has come in front, the key itself is asked. Never with the hotkey on: it takes fn's events, and macOS then
            // says the key is up while it is down.
            if !Permissions.accessibility {
                Task {
                    while holding != nil, isPhysicallyDown {
                        try? await Task.sleep(for: .milliseconds(80))
                    }
                    _ = takes(.release(ProcessInfo.processInfo.systemUptime))
                }
            }
            return true
        case .release:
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

    convenience init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        self.init(keyCode: shortcut.key, modifiers: shortcut.modifiers.carbon, action: action)
    }

    /// Whether macOS would give it: asked for and given back at once.
    static func isFree(_ shortcut: Shortcut) -> Bool {
        guard let trial = GlobalShortcut(shortcut, action: {}) else { return false }
        trial.remove()
        return true
    }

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
