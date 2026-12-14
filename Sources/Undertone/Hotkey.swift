import AppKit
import UndertoneCore

/// The fn key, heard in every app. A global monitor of key events needs Accessibility; until it is granted it hears nothing,
/// so `install` is called again once it is.
@MainActor
final class Hotkey {
    private static let fnKey: UInt16 = 63
    private static let escapeKey: UInt16 = 53

    private let handler: (HoldGesture.Event) -> Void
    private var monitors: [Any] = []
    private var fnIsDown = false

    init(handler: @escaping (HoldGesture.Event) -> Void) {
        self.handler = handler
    }

    func install() {
        remove()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func remove() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func receive(_ event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        switch event.type {
        case .flagsChanged where event.keyCode == Self.fnKey:
            let down = event.modifierFlags.contains(.function)
            guard down != fnIsDown else { return }
            fnIsDown = down
            handler(down ? .fnDown(now) : .fnUp(now))
        case .flagsChanged:
            // Another modifier with fn held: fn is a modifier here, not a dictation.
            if fnIsDown { handler(.otherKey) }
        case .keyDown:
            handler(event.keyCode == Self.escapeKey ? .escape : .otherKey)
        default:
            break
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

    /// `keyCode` is a virtual key (kVK_ANSI_M), `modifiers` Carbon's (optionKey, cmdKey…).
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        Self.installHandler()
        let id = Self.nextID
        Self.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x556E_6474), id: id)  // 'Undt'
        guard RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr
        else { return nil }
        Self.actions[id] = action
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
