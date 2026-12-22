import Foundation

/// The modifiers of a shortcut, whichever side of the keyboard they are on. In the order macOS writes them: ⌃⌥⇧⌘.
public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let shift = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)

    /// From an event's flags: the same bits in a CGEvent and in an NSEvent.
    public init(flags: UInt64) {
        var all: Modifiers = []
        if flags & 1 << 17 != 0 { all.insert(.shift) }
        if flags & 1 << 18 != 0 { all.insert(.control) }
        if flags & 1 << 19 != 0 { all.insert(.option) }
        if flags & 1 << 20 != 0 { all.insert(.command) }
        self = all
    }

    public var symbols: [String] {
        [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { contains($0.0) }.map(\.1)
    }
}

/// What is pressed for one of Undertone's actions: a key with its modifiers, or, to dictate, one modifier key alone. Keys are virtual
/// key codes, the place on the keyboard and not the letter.
public struct Shortcut: Codable, Hashable, Sendable {
    public var key: Int
    public var modifiers: Modifiers

    public init(key: Int, modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    public static let fn = Shortcut(key: Key.fn)

    /// One modifier key, held by itself.
    public var isModifierAlone: Bool { modifiers.isEmpty && Key.modifiers[key] != nil }

    public enum Key {
        public static let fn = 63
        public static let escape = 53
        /// The 🌐 key's own key event, on keyboards that have one: part of fn, not another key.
        public static let globe = 179
        public static let capsLock = 57
        public static let rightCommand = 54, rightOption = 61, rightControl = 62
        public static let shifts: Set<Int> = [56, 60]
        /// F1 to F20.
        public static let functions = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

        /// Each modifier key and the bit it sets in an event's flags while it is down: its own, not shared with the other side.
        static let modifiers: [Int: UInt64] = [
            fn: 1 << 23, 59: 0x1, 56: 0x2, 60: 0x4, 55: 0x8, rightCommand: 0x10, 58: 0x20, rightOption: 0x40, rightControl: 0x2000,
        ]
    }
}

/// One thing the keyboard did.
public struct KeyStroke: Equatable, Sendable {
    public enum Kind: Sendable { case down, up, modifier }
    public var kind: Kind
    public var key: Int
    public var flags: UInt64
    /// A key held down, sent again.
    public var repeats: Bool

    public init(_ kind: Kind, key: Int, flags: UInt64 = 0, repeats: Bool = false) {
        self.kind = kind
        self.key = key
        self.flags = flags
        self.repeats = repeats
    }

    public var modifiers: Modifiers { Modifiers(flags: flags) }
    /// For a modifier key's event: whether it went down.
    var modifierIsDown: Bool { Shortcut.Key.modifiers[key].map { flags & $0 != 0 } ?? false }
}

/// Follows a shortcut that is held: when it goes down, when it is let go, and which events are its own.
public struct ShortcutTrigger: Sendable {
    public enum Edge: Sendable { case down, up }

    public let shortcut: Shortcut
    public private(set) var isDown = false

    public init(_ shortcut: Shortcut) { self.shortcut = shortcut }

    /// `taken`: the apps must not see the event. fn is taken, or macOS acts on it; another modifier alone is not, so it goes on
    /// working with the other keys.
    public mutating func handle(_ stroke: KeyStroke) -> (edge: Edge?, taken: Bool) {
        if shortcut.isModifierAlone {
            let isFn = shortcut == .fn
            if isFn, stroke.key == Shortcut.Key.globe { return (nil, true) }
            guard stroke.kind == .modifier, stroke.key == shortcut.key else { return (nil, false) }
            // With another modifier already held it is the second key of a combination.
            if stroke.modifierIsDown, !isDown, isFn || stroke.modifiers.symbols.count == 1 {
                isDown = true
                return (.down, isFn)
            }
            if !stroke.modifierIsDown, isDown {
                isDown = false
                return (.up, isFn)
            }
            return (nil, isFn)
        }
        guard stroke.key == shortcut.key else { return (nil, false) }
        switch stroke.kind {
        case .down where isDown: return (nil, true)
        case .down where !stroke.repeats && stroke.modifiers == shortcut.modifiers:
            isDown = true
            return (.down, true)
        // The modifiers may have been let go first: the key is what counts.
        case .up where isDown:
            isDown = false
            return (.up, true)
        default: return (nil, false)
        }
    }
}

/// The owner's shortcuts, one for each action. Pure: what macOS keeps for itself comes in.
public struct ShortcutBook: Codable, Equatable, Sendable {
    public enum Action: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        case dictate, note, paste, name

        public var standard: Shortcut {
            switch self {
            case .dictate: .fn
            case .note: Shortcut(key: 46, modifiers: .option)  // ⌥M
            case .paste: Shortcut(key: 9, modifiers: .option)  // ⌥V
            case .name: Shortcut(key: 45, modifiers: .option)  // ⌥N
            }
        }
    }

    /// Why a shortcut cannot be used.
    public enum Refusal: Equatable, Sendable {
        /// Modifiers and nothing else, where a key is needed.
        case needsKey
        /// A key that types, or moves the cursor, by itself.
        case needsModifier
        /// The left ⌃ ⌥ ⌘, held for every other shortcut.
        case leftSide
        /// ⌘ and a key: the apps' own commands.
        case apps
        case used(Action)
        case system
        /// macOS would not give it: another app has it.
        case otherApp
    }

    /// Only what differs from the standard one.
    private var chosen: [Action: Shortcut] = [:]

    public init() {}

    public subscript(action: Action) -> Shortcut { chosen[action] ?? action.standard }

    public func isStandard(_ action: Action) -> Bool { self[action] == action.standard }

    public mutating func set(_ shortcut: Shortcut, for action: Action) {
        chosen[action] = shortcut == action.standard ? nil : shortcut
    }

    public func refusal(of shortcut: Shortcut, for action: Action, system: Set<Shortcut> = []) -> Refusal? {
        let key = shortcut.key
        if shortcut.isModifierAlone {
            guard action == .dictate else { return .needsKey }
            if Shortcut.Key.shifts.contains(key) { return .needsModifier }
            guard [Shortcut.Key.fn, Shortcut.Key.rightCommand, Shortcut.Key.rightOption, Shortcut.Key.rightControl].contains(key)
            else { return .leftSide }
        } else if !Shortcut.Key.functions.contains(key) {
            if shortcut.modifiers.subtracting(.shift).isEmpty { return .needsModifier }
            if system.contains(shortcut) { return .system }
            if shortcut.modifiers == .command { return .apps }
        }
        if system.contains(shortcut) { return .system }
        if let other = Action.allCases.first(where: { $0 != action && self[$0] == shortcut }) { return .used(other) }
        return nil
    }
}

/// Reads a new shortcut off the keyboard. A key decides at once, with the modifiers held; a modifier alone decides when it is let
/// go, since until then it may be the start of a combination. Esc gives up.
public struct ShortcutRecording: Sendable {
    public enum Step: Equatable, Sendable {
        /// Modifiers are held: the only one so far, or several.
        case holding(alone: Int?, Modifiers)
        case pressed(Shortcut)
        /// Several modifiers were let go with no key.
        case onlyModifiers
        case cancelled
    }

    /// The one modifier key down, while nothing else has been pressed with it.
    private var alone: Int?
    /// Modifiers are down and a key has already answered for them.
    private var spent = false

    public init() {}

    public mutating func handle(_ stroke: KeyStroke) -> Step? {
        switch stroke.kind {
        case .up:
            return nil
        case .down:
            guard !stroke.repeats, stroke.key != Shortcut.Key.globe else { return nil }
            if stroke.key == Shortcut.Key.escape, stroke.modifiers.subtracting(.shift).isEmpty { return .cancelled }
            alone = nil
            spent = !stroke.modifiers.isEmpty || stroke.flags & 1 << 23 != 0
            return .pressed(Shortcut(key: stroke.key, modifiers: stroke.modifiers))
        case .modifier:
            guard Shortcut.Key.modifiers[stroke.key] != nil else { return nil }
            let held = stroke.modifiers
            let none = held.isEmpty && stroke.flags & 1 << 23 == 0
            if stroke.modifierIsDown {
                if spent, held.symbols.count + (stroke.key == Shortcut.Key.fn ? 1 : 0) > 1 { return nil }
                spent = false
                let first = held.symbols.count == (stroke.key == Shortcut.Key.fn ? 0 : 1)
                alone = first ? stroke.key : nil
                return .holding(alone: alone, held)
            }
            defer { if none { alone = nil; spent = false } }
            if spent { return nil }
            if alone == stroke.key { return .pressed(Shortcut(key: stroke.key)) }
            return none ? .onlyModifiers : nil
        }
    }
}
