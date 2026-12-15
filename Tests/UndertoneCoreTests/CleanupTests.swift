import Testing
@testable import UndertoneCore

@Suite struct CleanupTests {
    @Test(arguments: [
        ("Ehm, vorrei un caffè.", "Vorrei un caffè."),
        ("Vorrei, ehm, un caffè.", "Vorrei un caffè."),
        ("Vorrei un caffè, ehm.", "Vorrei un caffè."),
        ("Um, I think so.", "I think so."),
        ("So uh we can meet at five.", "So we can meet at five."),
        ("Hmm. Let's go.", "Let's go."),
        ("Va bene. Uhm, ci vediamo domani.", "Va bene. Ci vediamo domani."),
    ])
    func dropsFillers(input: String, expected: String) {
        #expect(Cleanup.clean(input) == expected)
    }

    @Test(arguments: [
        ("Tell the the team.", "Tell the team."),
        ("Vado al al mare.", "Vado al mare."),
        ("by by end of day", "by end of day"),
        ("the the the launch", "the launch"),
        ("Il il lancio slitta.", "Il lancio slitta."),
        ("We need the the.", "We need the."),
    ])
    func collapsesRepeats(input: String, expected: String) {
        #expect(Cleanup.clean(input) == expected)
    }

    @Test(arguments: [
        "No, no, va bene.",
        "no no no",
        "Piano piano ci arriviamo.",
        "Il numero è 333 333 4444.",
        "Così così.",
        "Ha ha, bellissimo.",
        "Bello, eh?",
        "Cioè, tipo, non lo so.",
        "Like I said.",
        "Had had a long day.",
        "I know that that works.",
    ])
    func leavesMeaningAlone(input: String) {
        #expect(Cleanup.clean(input) == input)
    }

    @Test func unchangedTextIsReturnedAsIs() {
        let text = "Ciao  Marco,   a domani."
        #expect(Cleanup.clean(text) == text)
    }

    @Test func onlyFillersLeavesNothing() {
        #expect(Cleanup.clean("Ehm. Uhm.") == "")
        #expect(Insertion.text(from: Cleanup.clean("Ehm.")) == nil)
    }
}
