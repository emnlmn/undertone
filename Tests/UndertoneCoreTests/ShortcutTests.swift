import Foundation
import Testing
@testable import UndertoneCore

/// Flags as macOS sends them: the shared bit and the key's own.
private let leftOption: UInt64 = 1 << 19 | 0x20
private let rightOption: UInt64 = 1 << 19 | 0x40
private let leftControl: UInt64 = 1 << 18 | 0x1
private let rightCommand: UInt64 = 1 << 20 | 0x10
private let leftCommand: UInt64 = 1 << 20 | 0x8
private let shift: UInt64 = 1 << 17 | 0x2
private let fn: UInt64 = 1 << 23

@Suite struct ShortcutTriggerTests {
    @Test func fnIsFollowedAndTaken() {
        var t = ShortcutTrigger(.fn)
        var r = t.handle(.init(.modifier, key: 63, flags: fn))
        #expect(r.edge == .down && r.taken)
        // An arrow carries fn in its flags and is not fn.
        r = t.handle(.init(.down, key: 123, flags: fn))
        #expect(r.edge == nil && !r.taken)
        r = t.handle(.init(.modifier, key: 63))
        #expect(r.edge == .up && r.taken)
        #expect(t.handle(.init(.down, key: 179)).taken)
    }

    @Test func aRightModifierIsNotTheLeftOneAndIsLeftToTheApps() {
        var t = ShortcutTrigger(Shortcut(key: 54))
        #expect(t.handle(.init(.modifier, key: 55, flags: leftCommand)).edge == nil)
        #expect(t.handle(.init(.modifier, key: 55)).edge == nil)
        var r = t.handle(.init(.modifier, key: 54, flags: rightCommand))
        #expect(r.edge == .down && !r.taken)
        // Let go while the left one is held: it is still let go.
        r = t.handle(.init(.modifier, key: 54, flags: leftCommand))
        #expect(r.edge == .up)
    }

    @Test func aModifierAfterAnotherIsACombination() {
        var t = ShortcutTrigger(Shortcut(key: 54))
        #expect(t.handle(.init(.modifier, key: 54, flags: rightCommand | shift)).edge == nil)
        #expect(t.handle(.init(.modifier, key: 54, flags: shift)).edge == nil)
    }

    @Test func aCombinationIsHeldUntilItsKeyIsLetGo() {
        var t = ShortcutTrigger(Shortcut(key: 49, modifiers: .option))
        #expect(!t.handle(.init(.down, key: 49)).taken)
        #expect(!t.handle(.init(.down, key: 49, flags: leftOption | shift)).taken)
        var r = t.handle(.init(.down, key: 49, flags: leftOption))
        #expect(r.edge == .down && r.taken)
        r = t.handle(.init(.down, key: 49, flags: leftOption, repeats: true))
        #expect(r.edge == nil && r.taken)
        // ⌥ first, then the key, still sending repeats meanwhile.
        #expect(t.handle(.init(.modifier, key: 58)).edge == nil)
        #expect(t.handle(.init(.down, key: 49, repeats: true)).taken)
        r = t.handle(.init(.up, key: 49))
        #expect(r.edge == .up && r.taken)
        #expect(!t.handle(.init(.up, key: 49)).taken)
    }
}

@Suite struct ShortcutBookTests {
    @Test func refusals() {
        let book = ShortcutBook()
        #expect(book.refusal(of: .fn, for: .dictate) == nil)
        #expect(book.refusal(of: .fn, for: .note) == .needsKey)
        #expect(book.refusal(of: Shortcut(key: 61), for: .dictate) == nil)
        #expect(book.refusal(of: Shortcut(key: 58), for: .dictate) == .leftSide)
        #expect(book.refusal(of: Shortcut(key: 60), for: .dictate) == .needsModifier)
        #expect(book.refusal(of: Shortcut(key: 40), for: .note) == .needsModifier)
        #expect(book.refusal(of: Shortcut(key: 40, modifiers: .shift), for: .note) == .needsModifier)
        #expect(book.refusal(of: Shortcut(key: 8, modifiers: .command), for: .note) == .apps)
        #expect(book.refusal(of: Shortcut(key: 8, modifiers: [.command, .control]), for: .note) == nil)
        #expect(book.refusal(of: Shortcut(key: 96), for: .note) == nil)
        #expect(book.refusal(of: Shortcut(key: 9, modifiers: .option), for: .dictate) == .used(.paste))
        #expect(book.refusal(of: Shortcut(key: 9, modifiers: .option), for: .paste) == nil)
        let spotlight = Shortcut(key: 49, modifiers: .command)
        #expect(book.refusal(of: spotlight, for: .dictate, system: [spotlight]) == .system)
    }

    @Test func aShortcutLeftFreeCanBeTaken() throws {
        var book = ShortcutBook()
        book.set(Shortcut(key: 96), for: .paste)
        #expect(!book.isStandard(.paste))
        #expect(book.refusal(of: Shortcut(key: 9, modifiers: .option), for: .note) == nil)
        let again = try JSONDecoder().decode(ShortcutBook.self, from: JSONEncoder().encode(book))
        #expect(again == book)
        book.set(ShortcutBook.Action.paste.standard, for: .paste)
        #expect(book == ShortcutBook())
    }
}

@Suite struct ShortcutRecordingTests {
    @Test func aModifierAloneDecidesWhenLetGo() {
        var r = ShortcutRecording()
        #expect(r.handle(.init(.modifier, key: 63, flags: fn)) == .holding(alone: 63, []))
        #expect(r.handle(.init(.modifier, key: 63)) == .pressed(.fn))
        #expect(r.handle(.init(.modifier, key: 61, flags: rightOption)) == .holding(alone: 61, .option))
        #expect(r.handle(.init(.modifier, key: 61)) == .pressed(Shortcut(key: 61)))
    }

    @Test func aCombinationDecidesAtTheKeyAndItsReleaseSaysNothing() {
        var r = ShortcutRecording()
        _ = r.handle(.init(.modifier, key: 59, flags: leftControl))
        #expect(r.handle(.init(.modifier, key: 58, flags: leftControl | leftOption)) == .holding(alone: nil, [.control, .option]))
        #expect(r.handle(.init(.down, key: 40, flags: leftControl | leftOption)) == .pressed(Shortcut(key: 40, modifiers: [.control, .option])))
        #expect(r.handle(.init(.down, key: 40, flags: leftControl | leftOption, repeats: true)) == nil)
        #expect(r.handle(.init(.up, key: 40, flags: leftControl | leftOption)) == nil)
        #expect(r.handle(.init(.modifier, key: 59, flags: leftOption)) == nil)
        #expect(r.handle(.init(.modifier, key: 58)) == nil)
        // And it is ready for the next one.
        #expect(r.handle(.init(.modifier, key: 58, flags: leftOption)) == .holding(alone: 58, .option))
    }

    @Test func modifiersWithNoKey() {
        var r = ShortcutRecording()
        _ = r.handle(.init(.modifier, key: 59, flags: leftControl))
        _ = r.handle(.init(.modifier, key: 58, flags: leftControl | leftOption))
        #expect(r.handle(.init(.modifier, key: 59, flags: leftOption)) == nil)
        #expect(r.handle(.init(.modifier, key: 58)) == .onlyModifiers)
    }

    @Test func escapeGivesUpOnlyByItself() {
        var r = ShortcutRecording()
        #expect(r.handle(.init(.down, key: 53)) == .cancelled)
        #expect(r.handle(.init(.down, key: 53, flags: leftOption)) == .pressed(Shortcut(key: 53, modifiers: .option)))
    }
}
