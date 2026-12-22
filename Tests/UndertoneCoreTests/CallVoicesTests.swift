import Testing
@testable import UndertoneCore

@Suite struct CallVoicesTests {
    private func words(_ text: String, from start: Double, each: Double = 0.4) -> [Turns.Word] {
        text.split(separator: " ").enumerated().map { .init(String($1), start: start + Double($0) * each, end: start + Double($0 + 1) * each) }
    }

    private func span(_ voice: Int, _ start: Double, _ end: Double) -> Turns.Span { .init(voice: voice, start: start, end: end) }

    @Test func aSentenceWaitsForTheVoicesToPassItsEnd() {
        var call = CallVoices()
        let r1 = call.add(1, words: words("Good morning everyone.", from: 0), end: 1.4)
        #expect(!r1)
        let r2 = call.hear([span(0, 0, 1.2)], until: 1.2)
        #expect(r2 == [])
        let r3 = call.hear([span(0, 1.2, 1.4)], until: 2.5)
        #expect(r3 == [1])
        let r4 = call.place(1)
        #expect(r4 == [.init(voice: 0, start: 0, text: "Good morning everyone.")])
        #expect(call.waiting() == [])
        // The voices are already past it.
        let r5 = call.add(2, words: words("Yes.", from: 1.5), end: 2)
        #expect(r5)
    }

    @Test func aSentenceTwoVoicesShareIsCutWhereTheyChange() {
        var call = CallVoices()
        _ = call.add(1, words: words("Shall we start? Yes, go on.", from: 0), end: 2.4)
        let r6 = call.hear([span(0, 0, 1.2), span(1, 1.2, 2.4)], until: 3)
        #expect(r6 == [1])
        let r7 = call.place(1)
        #expect(r7 == [.init(voice: 0, start: 0, text: "Shall we start?"), .init(voice: 1, start: 3 * 0.4, text: "Yes, go on.")])
    }

    @Test func aCrumbOfAnotherVoiceInsideASentenceIsNotATurn() {
        var call = CallVoices()
        _ = call.add(1, words: words("I think we can do it by Friday.", from: 0, each: 0.24), end: 2)
        _ = call.hear([span(0, 0, 0.72), span(1, 0.72, 1.2), span(0, 1.2, 2), span(1, 5, 7)], until: 8)
        let r8 = call.place(1)
        #expect(r8.map(\.voice) == [0])
    }

    @Test func aVoiceHeardTooLittleIsNobodyUntilItSpeaksMore() {
        var call = CallVoices()
        _ = call.add(1, words: words("Hello.", from: 0), end: 0.4)
        let r9 = call.hear([span(0, 0, 0.4)], until: 2)
        #expect(r9 == [1])
        let r10 = call.place(1)
        #expect(r10.isEmpty)
        // It speaks on: now it is a person, and what it said before is placed again.
        let r11 = call.hear([span(0, 2, 3)], until: 4)
        #expect(r11 == [1])
        let r12 = call.place(1)
        #expect(r12.map(\.voice) == [0])
        let r13 = call.hear([span(0, 4, 5)], until: 6)
        #expect(r13 == [])
    }

    @Test func theLinesTakeTheirVoicesAndTheVoicesTheirNames() {
        var t = MeetingTranscript()
        t.final(.them, segment: 1, start: 0, text: "Shall we start? Yes.", waits: true)
        t.final(.me, segment: 1, start: 3, text: "Go.")
        t.final(.them, segment: 2, start: 5, text: "Fine.", waits: true)
        #expect(t.turns.map(\.speaker) == [.them, .me, .them])
        // One voice is still "Them": there is nobody to tell it from.
        t.place(segment: 2, [.init(voice: 4, start: 5, text: "Fine.")])
        #expect(!t.hasVoices)
        t.place(segment: 1, [.init(voice: 0, start: 0, text: "Shall we start?"), .init(voice: 4, start: 1, text: "Yes.")])
        #expect(t.turns.map(\.speaker) == [.voice(2), .voice(1), .me, .voice(1)])
        #expect(Set(t.lines.map(\.id)).count == 4)
        t.names[4] = "Anna"
        #expect(t.hasVoices)
        #expect(t.markdown(title: "Call") == """
        # Call

        **Voice 2** · 0:00
        Shall we start?

        **Anna** · 0:01
        Yes.

        **You** · 0:03
        Go.

        **Anna** · 0:05
        Fine.

        """)
    }

    @Test func aLineWhoseVoiceIsNotKnownYetGoesOnWithTheOneSpeaking() {
        var t = MeetingTranscript()
        t.final(.them, segment: 1, start: 0, text: "One.")
        t.place(segment: 1, [.init(voice: 0, start: 0, text: "One.")])
        t.names[0] = "Anna"
        t.partial(.them, segment: 2, start: 2, text: "Two", waits: true)
        #expect(t.turns.map(\.speaker) == [.named("Anna")])
        t.final(.them, segment: 2, start: 2, text: "Two.")
        #expect(t.turns.map(\.speaker) == [.named("Anna"), .them])
    }

    @Test func theRoomIsToldApartFromItsSecondVoice() {
        var t = MeetingTranscript()
        t.final(.me, segment: 1, start: 0, text: "Shall we?", waits: true)
        t.place(.me, segment: 1, [.init(voice: 10_000, start: 0, text: "Shall we?")])
        t.names[10_000] = "Anna"
        // Alone at the microphone it is the owner, whatever the book says, and there is nothing to name.
        #expect(t.turns.map(\.speaker) == [.me])
        #expect(t.turns.map(\.voice) == [nil])
        #expect(t.voices.isEmpty && !t.hasVoices)
        t.final(.me, segment: 2, start: 2, text: "Yes. Good.", waits: true)
        t.place(.me, segment: 2, [.init(voice: 10_001, start: 2, text: "Yes."), .init(voice: 10_000, start: 3, text: "Good.")])
        #expect(t.turns.map(\.speaker) == [.named("Anna"), .voice(2), .named("Anna")])
        #expect(t.turns.map(\.voice) == [10_000, 10_001, 10_000])
        // The only one on the other side is still "Them"; with two, their numbers go on from the room's.
        t.final(.them, segment: 1, start: 5, text: "Hi.")
        t.place(segment: 1, [.init(voice: 0, start: 5, text: "Hi.")])
        #expect(t.turns.last?.speaker == .them)
        t.final(.them, segment: 2, start: 7, text: "Hello.")
        t.place(segment: 2, [.init(voice: 1, start: 7, text: "Hello.")])
        #expect(t.turns.suffix(2).map(\.speaker) == [.voice(3), .voice(4)])
    }

    @Test func theOwnerAloneTakesNoNumberFromTheOthers() {
        var t = MeetingTranscript()
        t.final(.me, segment: 1, start: 0, text: "Hi.")
        t.place(.me, segment: 1, [.init(voice: 10_000, start: 0, text: "Hi.")])
        for i in 0..<2 {
            t.final(.them, segment: i, start: Double(i) * 2 + 2, text: "Hello.")
            t.place(segment: i, [.init(voice: i, start: Double(i) * 2 + 2, text: "Hello.")])
        }
        #expect(t.turns.map(\.speaker) == [.me, .voice(1), .voice(2)])
    }

    @Test func aVoiceHeardOnlyOverTheMacsSoundIsNobodyInTheRoom() {
        var room = CallVoices()
        _ = room.add(1, words: [.init("Yes.", start: 0, end: 4)], end: 4)
        _ = room.add(2, words: [.init("No.", start: 6, end: 10)], end: 10)
        _ = room.hear([.init(voice: 0, start: 0, end: 4), .init(voice: 1, start: 6, end: 10)], until: 11) { $0.voice == 1 ? 0.9 : 0.1 }
        #expect(room.isPerson(0) && !room.isPerson(1))
        #expect(room.place(1).map(\.voice) == [0])
        #expect(room.place(2).isEmpty)
    }

    @Test func oneVoiceKeepsTheTextAsItWasPolished() {
        var t = MeetingTranscript()
        t.final(.them, segment: 1, start: 0, text: "At six.", waits: true)
        t.place(segment: 1, [.init(voice: 0, start: 0, text: "At five, sorry, at six.")])
        #expect(t.lines.map(\.text) == ["At six."])
    }
}
