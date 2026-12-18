import Foundation
import Testing
@testable import UndertoneCore

@Suite struct EarTests {
    let window = 4096

    func tone(_ n: Int, amplitude: Float = 0.1) -> [Float] {
        (0..<n).map { amplitude * sin(Float($0) * 0.3) }
    }

    func finals(_ outputs: [Ear.Output]) -> [(Int, Int, Int)] {
        outputs.compactMap {
            if case .final(let segment, let start, let audio) = $0 { (segment, start, audio.count) } else { nil }
        }
    }

    @Test func silenceNeverOpens() {
        var ear = Ear()
        for _ in 0..<20 { #expect(ear.push(tone(window, amplitude: 0.001), probability: 0.1).isEmpty) }
        #expect(!ear.isOpen)
    }

    @Test func digitalSilenceNeverOpensEvenIfTheVadSaysSpeech() {
        var ear = Ear()
        #expect(ear.push([Float](repeating: 0, count: window), probability: 0.99).isEmpty)
        #expect(!ear.isOpen)
    }

    @Test func speechOpensWithPreRollAndClosesAfterSilenceKeepingTheTail() {
        var ear = Ear()
        var out: [Ear.Output] = []
        for _ in 0..<4 { out += ear.push(tone(window), probability: 0.1) }  // 1 s of noise before
        let first = ear.push(tone(window), probability: 0.9)
        guard case .partial(0, let start, let audio) = first.first else { Issue.record("no partial"); return }
        // The pre-roll: 0.45 s before the window that opened it.
        #expect(audio.count == 7200 + window)
        #expect(start == 4 * window - 7200)
        for _ in 0..<7 { out += ear.push(tone(window), probability: 0.9) }  // 2 s of speech in all
        for _ in 0..<3 { out += ear.push(tone(window), probability: 0.05) }  // silence: 12288 samples ≥ 0.6 s
        let f = finals(out)
        #expect(f.count == 1)
        // Speech, pre-roll, and 0.3 s of the silence.
        #expect(f.first?.2 == 7200 + 8 * window + 4800)
        #expect(!ear.isOpen)
    }

    @Test func partialsEveryWindowForASecondThenEverySecond() {
        var ear = Ear()
        var partials = 0
        for _ in 0..<12 {  // about 3 s of speech
            partials += ear.push(tone(window), probability: 0.9).filter { if case .partial = $0 { true } else { false } }.count
        }
        #expect(partials == 5)  // windows 0, 1 and 2 (under a second), then two a second apart
    }

    @Test func aLongSentenceIsCutAtItsQuietestPoint() {
        var ear = Ear()
        var out: [Ear.Output] = []
        for i in 0..<70 {  // ~18 s; one quiet window near 13 s
            let quiet = i == 52
            out += ear.push(tone(window, amplitude: quiet ? 0.002 : 0.1), probability: quiet ? 0.4 : 0.9)
        }
        let f = finals(out)
        #expect(f.count == 1)
        guard let cut = f.first else { return }
        // The cut falls inside the quiet window.
        let quietStart = 52 * window - out.compactMap { if case .partial(0, let s, _) = $0 { s } else { nil } }.first!
        #expect(cut.2 > quietStart - 1600 && cut.2 < quietStart + window + 1600)
        #expect(ear.isOpen)
    }

    @Test func flushFinishesTheOpenSentence() {
        var ear = Ear()
        _ = ear.push(tone(window), probability: 0.9)
        #expect(finals(ear.flush()).count == 1)
        #expect(ear.flush().isEmpty)
    }
}

@Suite struct EchoTests {
    func speech(_ n: Int, seed: Int) -> [Float] {
        // Syllables: a tone whose loudness rises and falls every few hundred ms, different for each seed.
        (0..<n).map { i in
            let envelope = 0.5 + 0.5 * sin(Float(i) / Float(1100 + seed * 370))
            return envelope * envelope * 0.2 * sin(Float(i) * 0.25)
        }
    }

    @Test func theSpeakersComingBackLaterAreAnEcho() {
        let theirs = speech(16_000 * 3 + 6400, seed: 1)
        let delay = 2400  // 150 ms
        let mine = Array(theirs[(6400 - delay)..<(6400 - delay + 16_000 * 3)]).map { $0 * 0.3 }
        #expect(Echo.isEcho(mine: mine, theirs: theirs))
    }

    @Test func myOwnVoiceIsNotAnEcho() {
        let theirs = speech(16_000 * 3 + 6400, seed: 1)
        let mine = speech(16_000 * 3, seed: 5)
        #expect(!Echo.isEcho(mine: mine, theirs: theirs))
    }

    @Test func nothingFromTheMacIsNeverAnEcho() {
        let mine = speech(16_000 * 3, seed: 2)
        #expect(!Echo.isEcho(mine: mine, theirs: [Float](repeating: 0, count: 16_000 * 3 + 6400)))
    }

    @Test func repeatedWordsAreCaught() {
        #expect(Echo.repeats("the Figma integration is live", theirs: ["The Figma integration is live, right?"]))
        #expect(!Echo.repeats("I think so too", theirs: ["The Figma integration is live, right?"]))
        #expect(!Echo.repeats("live right", theirs: ["live right"]))
    }
}

@Suite struct MeetingTranscriptTests {
    @Test func partialsAreReplacedAndTheFinalFixesTheLine() {
        var t = MeetingTranscript()
        t.partial(.me, segment: 0, start: 1, text: "Hello")
        t.partial(.me, segment: 0, start: 1, text: "Hello every")
        #expect(t.lines.map(\.text) == ["Hello every"])
        t.final(.me, segment: 0, start: 1, text: "Hello everyone.")
        t.partial(.me, segment: 0, start: 1, text: "late partial")
        #expect(t.lines.map(\.text) == ["Hello everyone."])
        #expect(t.lines[0].final)
    }

    @Test func linesAreInTimeOrderAndTurnsGroupASpeaker() {
        var t = MeetingTranscript()
        t.final(.them, segment: 0, start: 4, text: "Right, it shipped.")
        t.final(.me, segment: 0, start: 1, text: "Is it live?")
        t.final(.me, segment: 1, start: 2, text: "The Figma one.")
        #expect(t.turns.map(\.channel) == [.me, .them])
        #expect(t.turns[0].lines.count == 2)
    }

    @Test func anEmptyFinalOrAnEchoTakesTheLineOut() {
        var t = MeetingTranscript()
        t.partial(.me, segment: 0, start: 1, text: "uh")
        t.final(.me, segment: 0, start: 1, text: " ")
        #expect(t.lines.isEmpty)
        t.final(.me, segment: 1, start: 2, text: "echo")
        t.remove(.me, segment: 1)
        #expect(t.lines.isEmpty)
    }

    @Test func markdownHasOnlyFinalLines() {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 5, text: "Is it live?")
        t.final(.them, segment: 0, start: 65, text: "Yes.")
        t.partial(.me, segment: 1, start: 70, text: "Gre")
        #expect(t.markdown(title: "Standup") == "# Standup\n\n**You** · 0:05\nIs it live?\n\n**Them** · 1:05\nYes.\n")
    }

    @Test func headerWhileRecording() {
        let rome = TimeZone(identifier: "Europe/Rome")!
        let header = MeetingTranscript.Header(started: Date(timeIntervalSince1970: 1_766_046_424), ended: nil, timeZone: rome)
        #expect(header.yaml == "---\nformat: 1\nstatus: recording\nstarted: 2025-12-18T09:27:04+01:00\n---\n")
    }

    @Test func headerOnceEnded() {
        let started = Date(timeIntervalSince1970: 1_766_046_424)
        let header = MeetingTranscript.Header(
            started: started, ended: started.addingTimeInterval(2847.4), timeZone: TimeZone(identifier: "America/New_York")!
        )
        #expect(header.yaml == """
        ---
        format: 1
        status: ended
        started: 2025-12-18T03:27:04-05:00
        ended: 2025-12-18T04:14:31-05:00
        duration: 2847
        ---

        """)
    }

    @Test func markdownStartsWithHeader() {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 5, text: "Hi.")
        let header = MeetingTranscript.Header(
            started: Date(timeIntervalSince1970: 0), ended: nil, timeZone: TimeZone(identifier: "UTC")!
        )
        #expect(t.markdown(title: "Standup", header: header)
            == "---\nformat: 1\nstatus: recording\nstarted: 1970-01-01T00:00:00Z\n---\n\n# Standup\n\n**You** · 0:05\nHi.\n")
    }

    @Test func clock() {
        #expect(MeetingTranscript.clock(5) == "0:05")
        #expect(MeetingTranscript.clock(3725) == "1:02:05")
    }
}

@Suite struct CallAppsTests {
    @Test func appsAndTheirHelpersAreKnown() {
        #expect(CallApps.match("us.zoom.xos") == "Zoom")
        #expect(CallApps.match("com.google.Chrome.helper") == "Chrome")
        #expect(CallApps.match("com.microsoft.teams2") == "Teams")
        #expect(CallApps.match("com.google.Chromebook") == nil)  // a prefix only counts up to a dot
        #expect(CallApps.match("com.apple.dt.Xcode") == nil)
    }

    @Test func aMeetCallIsToldFromItsPreview() {
        #expect(CallApps.isCall(windowTitle: "Meet – abc-defg-hij"))
        #expect(CallApps.isCall(windowTitle: "Meet - Weekly sync"))
        #expect(!CallApps.isCall(windowTitle: "Google Meet"))
        #expect(!CallApps.isCall(windowTitle: "Meeting notes - Google Docs"))
    }

    @Test func aBrowserIsNotCalledACall() {
        #expect(CallApps.offerTitle(CallApps.app(for: "us.zoom.xos")!, sure: true) == "Call on Zoom")
        #expect(CallApps.offerTitle(CallApps.app(for: "com.google.Chrome.helper")!, sure: false) == "Mic on in Chrome")
        // A browser seen on a Meet call is the call: Meet.
        #expect(CallApps.offerTitle(CallApps.app(for: "com.google.Chrome.helper")!, sure: true) == "Call on Meet")
        #expect(CallApps.offerLine(CallApps.app(for: "com.google.Chrome.helper")!, sure: true) == "Take notes of it on this Mac?")
        #expect(CallApps.app(for: "com.apple.WebKit.GPU")?.bundleID == "com.apple.Safari")
    }
}
