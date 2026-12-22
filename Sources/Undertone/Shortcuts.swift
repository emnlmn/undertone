import AppKit
import Carbon.HIToolbox
import OSLog
import UndertoneCore

/// The owner's shortcuts: kept, named in the interface's words, and read off the keyboard when Settings asks for a new one.
@Observable @MainActor
final class Shortcuts {
    typealias Action = ShortcutBook.Action
    static let shared = Shortcuts()

    private(set) var book = ShortcutBook()
    /// The ones macOS would not give when Undertone asked for them.
    var blocked: Set<Action> = []
    /// The one being pressed now, for its keys on the page.
    private(set) var pressed: Action?

    /// The action whose new shortcut is waited for.
    private(set) var listening: Action?
    /// The keys shown for it: the ones held, or the ones just refused.
    private(set) var held: [String] = []
    private(set) var refusal: String?
    /// Go up at each refusal and at each new shortcut, for the movement that says so.
    private(set) var refusals = 0
    private(set) var landings: [Action: Int] = [:]

    /// The shortcuts must be let go (true) while the keyboard is being read, and taken again, as they are now, after it (false).
    @ObservationIgnored var onRelease: (Bool) -> Void = { _ in }

    @ObservationIgnored private var recording = ShortcutRecording()
    /// Just chosen and still held down: its repeats and its release go nowhere.
    @ObservationIgnored private var letting: Shortcut?
    @ObservationIgnored private var system: Set<Shortcut> = []
    @ObservationIgnored private var monitor: Any?
    /// Which reading this is, so that a click can tell whether it began another.
    @ObservationIgnored private var turn = 0
    private static let key = "shortcuts"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let kept = try? JSONDecoder().decode(ShortcutBook.self, from: data) {
            book = kept
        }
    }

    subscript(action: Action) -> Shortcut { book[action] }

    /// "fn", "⌥M", "right ⌘": in a sentence, or in bold beside what it does.
    func text(_ action: Action) -> String { KeyName.caps(book[action]).joined() }

    /// The dictation key pressed twice, as keys; one of several keys is shown once.
    static var doubled: [String] {
        let caps = KeyName.caps(shared[.dictate])
        return caps.count == 1 && caps[0].count <= 3 ? caps + caps : caps
    }

    // MARK: Pressed

    func press(_ action: Action) { if pressed != action { pressed = action } }
    func release(_ action: Action) { if pressed == action { pressed = nil } }
    /// For a shortcut that only says it was pressed.
    func flash(_ action: Action) {
        press(action)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in self?.release(action) }
    }

    // MARK: A new one

    func listen(for action: Action) {
        if listening == nil, letting == nil { onRelease(true) }
        letting = nil
        turn += 1
        listening = action
        held = []
        refusal = nil
        pressed = nil
        recording = ShortcutRecording()
        system = SystemShortcuts.enabled()
        // Without Accessibility there is no event tap: the window's own events are read. And a click elsewhere gives up.
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp, .leftMouseUp]) { [weak self] event in
                let stroke = KeyStroke(event)
                let taken = MainActor.assumeIsolated {
                    guard let self else { return false }
                    if let stroke { return self.takes(stroke) }
                    self.clicked()
                    return false
                }
                return taken ? nil : event
            }
        }
        announce(String(localized: "Press the new keys"))
    }

    /// Nothing changes. Also when the window goes: the keyboard is never kept from the other apps.
    func cancel() {
        guard listening != nil || letting != nil else { return }
        listening = nil
        done()
    }

    func reset(_ action: Action) {
        cancel()
        if let why = book.refusal(of: action.standard, for: action) {
            listen(for: action)
            refuse(action.standard, why)
        } else {
            onRelease(true)
            keep(action.standard, for: action)
            done()
        }
    }

    /// Whether the event is for the reading, and must go no further.
    func takes(_ stroke: KeyStroke) -> Bool {
        if let letting {
            if stroke.kind == .down, !stroke.repeats {
                done()
                return false
            }
            if stroke.kind == .up && stroke.key == letting.key || stroke.kind == .modifier && stroke.modifiers.isEmpty { done() }
            return true
        }
        guard let action = listening else { return false }
        guard NSApp.isActive else {
            cancel()
            return false
        }
        switch recording.handle(stroke) {
        case .holding(let alone, let modifiers):
            refusal = nil
            // To dictate the side matters, so it is said from the start.
            held = alone.map { action == .dictate || $0 == Shortcut.Key.fn ? KeyName.caps(Shortcut(key: $0)) : modifiers.symbols } ?? modifiers.symbols
        case .pressed(let shortcut):
            let free = shortcut.isModifierAlone || action == .dictate || GlobalShortcut.isFree(shortcut)
            if let why = book.refusal(of: shortcut, for: action, system: system) ?? (free ? nil : .otherApp) {
                refuse(shortcut, why)
            } else {
                listening = nil
                keep(shortcut, for: action)
                // A modifier alone was chosen by letting it go: nothing is held any more.
                if shortcut.isModifierAlone { done() } else { letting = shortcut }
            }
        case .onlyModifiers:
            refusal = Self.words(.needsKey)
            refusals += 1
        case .cancelled:
            cancel()
        case nil:
            break
        }
        return true
    }

    private func keep(_ shortcut: Shortcut, for action: Action) {
        book.set(shortcut, for: action)
        UserDefaults.standard.set(try? JSONEncoder().encode(book), forKey: Self.key)
        blocked.remove(action)
        landings[action, default: 0] += 1
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        announce(text(action))
    }

    private func refuse(_ shortcut: Shortcut, _ why: ShortcutBook.Refusal) {
        held = KeyName.caps(shortcut)
        let words = Self.words(why)
        refusal = words
        refusals += 1
        announce(words)
    }

    /// The end of a reading, whichever way: the shortcuts work again.
    private func done() {
        letting = nil
        held = []
        refusal = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        onRelease(false)
    }

    /// A click that did not begin a reading ends the one going on.
    private func clicked() {
        let now = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.turn == now, self.listening != nil else { return }
            self.cancel()
        }
    }

    private func announce(_ words: String) {
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    private static func words(_ why: ShortcutBook.Refusal) -> String {
        switch why {
        case .needsKey: String(localized: "Add a letter or another key.")
        case .needsModifier: String(localized: "You type with this one. Add ⌃, ⌥ or ⌘.")
        case .leftSide: String(localized: "Every other shortcut uses this one. Try it on the right side.")
        case .apps: String(localized: "Apps use ⌘ with a key. Add ⌃ or ⌥.")
        case .used(let action): String(localized: "Already in use here: \(name(action)).")
        case .system: String(localized: "macOS uses this one. Try another.")
        case .otherApp: String(localized: "Another app uses this one. Try another.")
        }
    }

    static func name(_ action: Action) -> String {
        switch action {
        case .dictate: String(localized: "Dictate")
        case .note: String(localized: "Notes")
        case .paste: String(localized: "Paste Last Dictation")
        case .name: String(localized: "Name a Voice")
        }
    }

    /// Development: a reading held at one moment, for a screenshot.
    func pretend(_ action: Action?, held: [String] = [], refusal: ShortcutBook.Refusal? = nil, pressed: Action? = nil) {
        listening = action
        self.held = held
        self.refusal = refusal.map(Self.words)
        self.pressed = pressed
    }
}

extension KeyStroke {
    init?(_ event: NSEvent) {
        let kind: Kind
        switch event.type {
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        case .flagsChanged: kind = .modifier
        default: return nil
        }
        self.init(kind, key: Int(event.keyCode), flags: UInt64(event.modifierFlags.rawValue), repeats: kind == .down && event.isARepeat)
    }

    init?(_ type: CGEventType, _ event: CGEvent) {
        let kind: Kind
        switch type {
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        case .flagsChanged: kind = .modifier
        default: return nil
        }
        self.init(kind, key: Int(event.getIntegerValueField(.keyboardEventKeycode)), flags: event.flags.rawValue,
                  repeats: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    }
}

/// The shortcuts macOS has on now (Spotlight, screenshots, Mission Control): pressed, they never reach an app.
@MainActor
enum SystemShortcuts {
    static func enabled() -> Set<Shortcut> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(all.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let key = entry[kHISymbolicHotKeyCode as String] as? Int, key != 0xFFFF,
                  let flags = entry[kHISymbolicHotKeyModifiers as String] as? Int
            else { return nil }
            return Shortcut(key: key, modifiers: Modifiers(carbon: flags))
        })
    }
}

extension Modifiers {
    private static let carbonKeys: [(Modifiers, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]

    init(carbon flags: Int) {
        self = Self.carbonKeys.reduce(into: []) { if flags & $1.1 != 0 { $0.insert($1.0) } }
    }

    var carbon: Int { Self.carbonKeys.reduce(0) { contains($1.0) ? $0 | $1.1 : $0 } }

    var appKit: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}

/// What is printed on the keys, on the keyboard the owner has.
@MainActor
enum KeyName {
    /// One name for each key of the shortcut.
    static func caps(_ shortcut: Shortcut) -> [String] { shortcut.modifiers.symbols + [name(shortcut.key)] }

    private static let named: [Int: String] = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "esc",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        Shortcut.Key.fn: "fn", 55: "⌘", 58: "⌥", 59: "⌃", 56: "⇧", 60: "⇧",
    ]

    private static func name(_ key: Int) -> String {
        switch key {
        case Shortcut.Key.rightCommand: return String(localized: "right \("⌘")")
        case Shortcut.Key.rightOption: return String(localized: "right \("⌥")")
        case Shortcut.Key.rightControl: return String(localized: "right \("⌃")")
        case kVK_Space: return String(localized: "Space")
        default: break
        }
        if let name = named[key] { return name }
        if let number = Shortcut.Key.functions.firstIndex(of: key) { return "F\(number + 1)" }
        return character(key)?.uppercased() ?? "#\(key)"
    }

    /// The character a key types, by itself, on the layout in use.
    private static func character(_ key: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(key), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters
            )
        }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return status == noErr && !text.isEmpty ? text : nil
    }

    /// The same shortcut beside a menu item.
    static func equivalent(_ shortcut: Shortcut) -> String {
        let special: [Int: Int] = [
            kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey, kVK_UpArrow: NSUpArrowFunctionKey,
            kVK_DownArrow: NSDownArrowFunctionKey, kVK_Home: NSHomeFunctionKey, kVK_End: NSEndFunctionKey,
            kVK_PageUp: NSPageUpFunctionKey, kVK_PageDown: NSPageDownFunctionKey, kVK_ForwardDelete: NSDeleteFunctionKey,
            kVK_Space: 0x20, kVK_Return: 0x0D, kVK_ANSI_KeypadEnter: 0x03, kVK_Tab: 0x09, kVK_Delete: 0x08, kVK_Escape: 0x1B,
        ]
        let code = special[shortcut.key] ?? Shortcut.Key.functions.firstIndex(of: shortcut.key).map { NSF1FunctionKey + $0 }
        if let code, let scalar = UnicodeScalar(code) { return String(Character(scalar)) }
        return character(shortcut.key)?.lowercased() ?? ""
    }
}
