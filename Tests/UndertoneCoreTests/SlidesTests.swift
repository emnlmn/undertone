import Foundation
import Testing
@testable import UndertoneCore

@Suite struct SlidesTests {
    let cells = Slides.width * Slides.height

    func picture(_ level: UInt8) -> [UInt8] { [UInt8](repeating: level, count: cells) }

    /// `picture` with `share` of its cells changed: the participants' videos moving beside a slide.
    func moved(_ base: [UInt8], _ share: Double) -> [UInt8] {
        var out = base
        for i in 0..<Int(Double(cells) * share) { out[i] = base[i] &+ 100 }
        return out
    }

    /// Which of `captures`, in order, the picker says are worth a look.
    func looked(_ captures: [[UInt8]]) -> [Bool] {
        var picker = SlidePicker()
        return captures.map { picker.push($0) }
    }

    @Test func aStillPictureIsLookedAtOnce() {
        let slide = picture(40)
        // The first capture is not yet known to be still; videos moving beside it are the same slide.
        #expect(looked([slide, slide, slide, moved(slide, 0.03)]) == [false, true, false, false])
    }

    @Test func aChangeIsLookedAtOnlyOnceItStopsChanging() {
        // The next slide, or a scroll under way, then still.
        #expect(looked([picture(40), picture(40), picture(120), picture(200), picture(200)]) == [false, true, false, false, true])
    }

    @Test func aSlideShownAgainRightAfterIsNotLookedAtAgain() {
        // A moment away and back, before it settled.
        #expect(looked([picture(40), picture(40), picture(200), picture(40), picture(40)]) == [false, true, false, false, false])
    }

    @Test func movedToTheSharedAreaThePickerDoesNotLookAtTheSamePictureAgain() {
        var picker = SlidePicker()
        #expect([picker.push(picture(40)), picker.push(picture(40))] == [false, true])
        // Kept: from now on the shared area of the same captures, which looks unlike the whole window; then the next slide.
        picker.watch(picture(120))
        let pushed = [picture(120), picture(120), picture(200), picture(200)].map { picker.push($0) }
        #expect(pushed == [false, false, false, true])
    }

    /// The thumbnail of a page of text in a 1280 × 720 capture, scrolled down by `scroll` pixels: the browser's bars and a dark
    /// side bar that stay, and in the middle a column of lines 8 pixels high every 16, ragged on the right, their letters
    /// averaged to one grey. Each cell is the mean of its pixels, as the app's thumbnail draws a capture.
    func page(scroll: Int) -> [UInt8] {
        let (width, height) = (1280, 720)
        var pixels = [UInt8](repeating: 255, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let row = y - 90 + scroll, line = row / 16
                if y < 90 { pixels[y * width + x] = 60 }
                else if x < 40 { pixels[y * width + x] = 40 }
                else if row % 16 < 8, x >= 380, x < 380 + 520 * (60 + line * 37 % 40) / 100 { pixels[y * width + x] = 165 }
            }
        }
        let (across, down) = (width / Slides.width, height / Slides.height)
        return (0..<cells).map { cell in
            let (left, top) = (cell % Slides.width * across, cell / Slides.width * down)
            var sum = 0
            for y in top..<top + down { for x in left..<left + across { sum += Int(pixels[y * width + x]) } }
            return UInt8(sum / (across * down))
        }
    }

    @Test func aPageScrolledIsANewPicture() {
        // At 64 × 36 cells, two lines of text in each: scrolled by 40 pixels, 3% of the cells changed, the same picture.
        let top = page(scroll: 0), lower = page(scroll: 40)
        #expect(looked([top, top, lower, lower]) == [false, true, false, true])
    }

    /// A page as the fast reader gave it, from a real capture of a shared tab, and the same page 20 pixels lower: read
    /// differently, two lines in one.
    let readme = [
        "Interrompi condivisione", "LU README", "MIT license",
        "Slack, because it listens to the Mac, not to the meeting. No bot joins, nobody gets an invite from a note-taker.",
        "When a call starts, the island notices and offers to take notes. When it ends, the note is a plain Markdown file you",
        "own, ready for Obsidian, Notion or your own Al.", "Local first, private by design", "Where your voice is read",
        "On your Mac's Neural Engine", "On their servers", "Works offline", "Yas", "Price", "Free, open source",
        "Undèrtone goes online for one thing.. downloading its models. once labout 470 M81. Everything it keeps is a plain",
        "file on your hAa¢ that you Can read, move or del&te.", "Your diclalions",
        "4/Llbrary/Appllcotlon Support/Vndertone/hlstory. J son",
    ]
    let readmeLower = [
        "Interrompi condivisione", "LD README", "MIT license",
        "Slack, because it listens to the Mac, not to the meeting. No joins, nobody gets an invite from a note-taker.",
        "When a call starts, the island notices and offers to take notes. When it ends, the note is a plain Markdown file you",
        "own, ready for Obsidian, Notion or your own Al.", "Local first, private by design",
        "Where your voice is read On your Mac's Neural Engine", "On their servers", "Works ottline", "Yes", "Pricg",
        "Free, open source",
        "Undèrtone goes onling for one thing= downloading its models. once laboLrt 470 M81. Everything it keeps is a plain",
        "file on your hAac that you can read, move or delète.", "Your dictations",
        "*/Llbrary/ApplAcatlon Support/Vndertone/hlstory. I son",
    ]

    @Test func aPageMovedByAFewLinesIsThePictureKeptBefore() {
        #expect(Slides.newText(readmeLower, since: readme) < Slides.newEnough)
    }

    @Test func aPageScrolledFarOrAnotherSlideIsNew() {
        let further = ["Get Undertone", "Download Undertone.dmg from the latest release, open it and drag Undertone into Applications.",
                       "It needs a Mac with Apple silicon (M1 or later) and macOS 14 or later.",
                       "Undertone is not notarized by Apple yet. The first time you open it, macOS stops it."]
        // The upper third of the page gone, as much text new below.
        #expect(Slides.newText(Array(readme.dropFirst(6)) + further, since: readme) >= Slides.newEnough)
        #expect(Slides.newText(["Q3 roadmap", "Ship the beta on Friday", "Hiring: two engineers"], since: readme) == 1)
        // The first picture, and pictures with too little text to tell, where only the pixels can: the next slide of a deck,
        // another picture under the same title.
        #expect(Slides.newText(readme, since: []) == 1)
        #expect(Slides.newText([], since: readme) == 1)
        #expect(Slides.newText(["Product demo", "Q3 2026"], since: ["Product demo", "Q3 2026"]) == 1)
    }

    @Test func theCallAppsWordsSayItIsShared() {
        #expect(Slides.looksShared(.init(faces: [0.04, 0.04], lines: ["Sara is presenting"])))
        #expect(Slides.looksShared(.init(faces: [], lines: ["You are viewing Sara’s screen"])))
        #expect(Slides.looksShared(.init(faces: [0.3], lines: ["Sara sta presentando"])))
    }

    @Test func textWithFewFacesIsShared() {
        let slide = ["Q3 roadmap", "Ship the beta on Friday", "Release notes by Thursday", "Pricing page in review",
                     "Hiring: two engineers", "Budget approved for the offsite", "Sara", "Marco"]
        #expect(Slides.looksShared(.init(faces: [0.02, 0.02], lines: slide)))
    }

    @Test func aGridOfParticipantsIsNotShared() {
        #expect(!Slides.looksShared(.init(faces: [0.12, 0.11, 0.1, 0.12], lines: ["Sara", "Marco", "Luca", "You"])))
        // Cameras off: names alone.
        let names = ["Sara Rossi", "Marco Bianchi", "Luca Verdi", "Sara Neri", "Paolo Gallo", "Anna Conti", "You"]
        #expect(!Slides.looksShared(.init(faces: [], lines: names)))
        // Alone in a Meet call just begun: its own cards are not a slide.
        let cards = ["08:36 | abc-defg-hij", "La tua riunione è pronta", "Aggiungi altri", "Oppure condividi il link della riunione con le", "persone che vuoi che partecipino",
                     "meet.google.com/abc-defg-hij", "Le persone che utilizzano questo link della riunione", "devono avere la tua autorizzazione a partecipare.",
                     "Partecipazione come sara@example.com", "Videocamera non trovata", "Assicurati che la videocamera sia collegata"]
        #expect(!Slides.looksShared(.init(faces: [], lines: cards)))
        #expect(Slides.looksShared(.init(faces: [], lines: cards + ["Marco sta presentando"])))
    }

    @Test func theSharedAreaIsTheLargestPartOfTheWindow() {
        let slide = Slides.Box(x: 0.12, y: 0.09, width: 0.77, height: 0.75)
        let tile = Slides.Box(x: 0.86, y: 0.08, width: 0.12, height: 0.12)
        let window = Slides.Box(x: 0, y: 0, width: 1, height: 0.99)
        #expect(Slides.sharedArea([tile, slide, window]) == slide)
        #expect(Slides.sharedArea([tile, window]) == nil)  // nothing that is a part of it: the whole window
    }

    @Test func aTabIsKeptOnlyWhenTheBrowserSaysItIsShared() {
        #expect(Slides.isSharedTab(.init(faces: [], lines: ["Condivisione di questa scheda con", "meet.google.com"])))
        // As the fast reader gave it, from a real capture.
        #expect(Slides.isSharedTab(.init(faces: [], lines: ["Condiwsione di que5ta scheda con ffl88Lyaoyl8.caffl", "Interrornpi condivisione"])))
        #expect(Slides.isSharedTab(.init(faces: [], lines: ["Interrornpi condivisione"])))
        #expect(Slides.isSharedTab(.init(faces: [], lines: ["Sharing this tab with meet.google.com", "Stop sharing"])))
        #expect(!Slides.isSharedTab(.init(faces: [], lines: ["github.com/0xNyk/council", "Identity", "Grounding Protocol"])))
    }

    @Test func aTileBesideIsPresentingIsNotKept() {
        // The area found was the presenter's own tile: a name and a camera warning.
        #expect(!Slides.showsContent(.init(faces: [0.01], lines: ["Videocamera non trovata", "Emanuele Menon"])))
        #expect(!Slides.showsContent(.init(faces: [0.2], lines: ["a", "b", "c"])))
        #expect(Slides.showsContent(.init(faces: [], lines: ["Q3 roadmap", "Revenue", "Hiring"])))
    }

    @Test func entriesPutEachPictureBeforeTheTurnAfterIt() {
        var transcript = MeetingTranscript()
        transcript.final(.them, segment: 0, start: 2, text: "Let me share.")
        transcript.final(.me, segment: 0, start: 20, text: "Good.")
        transcript.add(.init(start: 9, path: "a/0-09.png", text: []))
        transcript.add(.init(start: 30, path: "a/0-30.png", text: []))
        transcript.setText(["Q3 roadmap"], forShot: "a/0-09.png")
        #expect(transcript.entries.map(\.id) == ["turn-them-0", "shot-a/0-09.png", "turn-me-0", "shot-a/0-30.png"])
        #expect(transcript.entries.map(\.start) == [2, 9, 20, 30])
        #expect(transcript.shots[0].text == ["Q3 roadmap"])
    }

    @Test func aLongTurnIsCutAtEachPictureAndPicturesTogetherStayTogether() {
        var transcript = MeetingTranscript()
        transcript.final(.me, segment: 0, start: 2, text: "Hello.")
        transcript.final(.me, segment: 1, start: 10, text: "First page.")
        transcript.final(.me, segment: 2, start: 30, text: "Second page.")
        transcript.final(.them, segment: 0, start: 50, text: "Thanks.")
        transcript.add(.init(start: 1, path: "a/0-01.png", text: []))
        transcript.add(.init(start: 5, path: "a/0-05.png", text: []))
        transcript.add(.init(start: 20, path: "a/0-20.png", text: []))
        transcript.add(.init(start: 25, path: "a/0-25.png", text: []))
        transcript.add(.init(start: 60, path: "a/1-00.png", text: []))
        let beats = transcript.beats
        #expect(beats.map { $0.shots.map(\.path) } == [["a/0-01.png"], ["a/0-05.png"], ["a/0-20.png", "a/0-25.png"], [], ["a/1-00.png"]])
        #expect(beats.map { $0.lines.map(\.text) } == [["Hello."], ["First page."], ["Second page."], ["Thanks."], []])
        #expect(beats.map(\.opens) == [true, false, false, true, false])
        #expect(beats.map(\.start) == [2, 10, 30, 50, 60])
    }

    @Test func picturesSitBetweenTheTurnsByTime() {
        var transcript = MeetingTranscript()
        transcript.final(.them, segment: 0, start: 2, text: "Let me share my screen.")
        transcript.final(.me, segment: 0, start: 20, text: "Looks good.")
        transcript.add(.init(start: 9, path: "2026-12-18 09.12.03/0-09.png", text: ["Q3 roadmap", "a < b"]))
        transcript.add(.init(start: 30, path: "2026-12-18 09.12.03/0-30.png", text: []))
        let markdown = transcript.markdown(title: "Weekly sync")
        #expect(markdown == """
        # Weekly sync

        **Them** · 0:02
        Let me share my screen.

        ![Shared screen · 0:09](2026-12-18%2009.12.03/0-09.png)

        <details><summary>Text on the screen</summary>

        Q3 roadmap  
        a &lt; b

        </details>

        **You** · 0:20
        Looks good.

        ![Shared screen · 0:30](2026-12-18%2009.12.03/0-30.png)

        """)
    }
}
