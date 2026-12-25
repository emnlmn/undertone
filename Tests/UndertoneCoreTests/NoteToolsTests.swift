import Foundation
import Testing
@testable import UndertoneCore

@Suite struct NoteToolsTests {
    let folder: URL
    let started = Date(timeIntervalSince1970: 1_766_000_000)

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ut-notes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var id: String { NoteFiles.id(for: started) }

    @discardableResult
    func make(_ markdown: String, at date: Date? = nil) throws -> URL {
        let url = folder.appendingPathComponent(NoteFiles.id(for: date ?? started) + ".md")
        try markdown.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func note(title: String = "Budget review", at date: Date? = nil, status: Bool = true) -> String {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 2, text: "Shall we begin with the budget?")
        t.final(.them, segment: 0, start: 10, text: "The budget is ten thousand.\u{202E}")
        t.add(.init(start: 12, path: "a/0-12.png", text: ["Revenue forecast"]))
        t.names[8] = "Anna"
        t.final(.them, segment: 1, start: 600, text: "Thanks, goodbye.")
        t.place(segment: 1, [.init(voice: 8, start: 600, text: "Thanks, goodbye.")])
        return t.markdown(title: title, header: .init(started: date ?? started, ended: status ? (date ?? started).addingTimeInterval(700) : nil, voices: true))
    }

    func tools(_ client: AgentClient? = nil) -> NoteTools {
        NoteTools(folder: folder, app: client ?? AgentClient(path: folder.path + ".sock"))
    }

    /// The result of a tool, checked against its own output schema.
    func call(_ name: String, _ arguments: [String: JSON] = [:], with tools: NoteTools? = nil) async throws -> JSON {
        let tool = try #require((tools ?? self.tools()).tools.first { $0.name == name })
        #expect(Schema.problem(.object(arguments), tool.input) == nil)
        let out = try await tool.run(arguments, MCPCall(client: "test"))
        #expect(Schema.problem(out, tool.output, at: "result") == nil, "\(out)")
        return out
    }

    func failure(_ name: String, _ arguments: [String: JSON], with tools: NoteTools? = nil) async -> String {
        do { _ = try await call(name, arguments, with: tools); return "" }
        catch let error as MCPToolError { return error.message }
        catch { return "\(error)" }
    }

    @Test func listAndItsFilters() async throws {
        try make(note())
        let later = started.addingTimeInterval(86_400 * 2)
        try make(NoteEdits.apply(.tags(["sales"]), to: note(title: "Demo", at: later, status: false)), at: later)
        try "not a note".write(to: folder.appendingPathComponent("readme.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(NoteFiles.id(for: started.addingTimeInterval(-86_400)) + ".md"),
                                                   withDestinationURL: folder.appendingPathComponent("readme.md"))
        let all = try await call("list_notes")
        #expect(all["total"] == 2)
        #expect(all["notes"]?.list?.compactMap { $0["title"]?.string } == ["Demo", "Budget review"])
        #expect(all["notes"]?.list?.compactMap { $0["status"]?.string } == ["unfinished", "finished"])
        #expect(all["notes"]?.list?.last?["people"] == ["Anna"])
        #expect(all["notes"]?.list?.last?["duration_seconds"] == 700)
        #expect(all["notes"]?.list?.last?["slides"] == 1)
        let first = try await call("list_notes", ["limit": 1])
        let cursor = try #require(first["next_cursor"])
        let second = try await call("list_notes", ["limit": 1, "cursor": cursor])
        #expect(second["notes"]?.list?.first?["id"]?.string == id)
        #expect(second["next_cursor"] == nil)
        #expect(await failure("list_notes", ["cursor": "../x"]).contains("cursor"))
        #expect(try await call("list_notes", ["tag": "#Sales"])["total"] == 1)
        #expect(try await call("list_notes", ["person": "anna"])["total"] == 2)
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        #expect(try await call("list_notes", ["until": .string(day.string(from: started))])["total"] == 1)
        #expect(try await call("list_notes", ["since": .string(ISO8601DateFormatter().string(from: later))])["total"] == 1)
        #expect(await failure("list_notes", ["since": "yesterday"]).contains("not a date"))
    }

    @Test func search() async throws {
        try make(NoteEdits.apply(.summary("We agreed on the forecast."), to: note()))
        let said = try await call("search_notes", ["query": "ten thousand"])
        let first = try #require(said["results"]?.list?.first)
        #expect(first["where"] == "said")
        #expect(first["speaker"] == "Them")
        #expect(first["clock"] == "0:10")
        #expect(try await call("search_notes", ["query": "revenue"])["results"]?.list?.first?["where"] == "slide")
        #expect(try await call("search_notes", ["query": "agreed"])["results"]?.list?.first?["where"] == "summary")
        #expect(try await call("search_notes", ["query": "review"])["results"]?.list?.first?["where"] == "title")
        #expect(try await call("search_notes", ["query": "zebra"])["total"] == 0)
        let long = String(repeating: "word ", count: 500) + "needle" + String(repeating: " word", count: 500)
        let cut = NoteTools.snippet(long, around: ["needle"])
        #expect(cut.count <= 600 && cut.contains("needle"))
    }

    @Test func readWhole() async throws {
        try make(NoteEdits.apply(.summary("Short."), to: note().replacingOccurrences(of: "# Budget review\n", with: "# Budget review\n\nMy own line.\n")))
        let out = try await call("read_note", ["id": .string(id)])
        #expect(out["summary"] == "Short.")
        #expect(out["notes"] == "My own line.")
        #expect(out["status"] == "finished")
        #expect(out["turns"]?.list?.compactMap { $0["speaker"]?.string } == ["You", "Them", "Anna"])
        #expect(out["slides"]?.list?.first?["text"] == "Revenue forecast")
        #expect(out["notice"]?.string?.isEmpty == false)
        #expect(try await call("read_note", ["id": .string(id), "include_slides": false])["slides"] == [])
        #expect(try await call("read_note", ["id": .string(id), "from_seconds": 500])["turns"]?.list?.count == 1)
        #expect(try await call("read_note", ["id": .string(id), "to_seconds": 5])["turns"]?.list?.count == 1)
        #expect(try await call("read_note", ["id": .string(id), "last_minutes": 2])["turns"]?.list?.count == 1)
        #expect(await failure("read_note", ["id": .string(id), "last_minutes": 2, "to_seconds": 5]).contains("does not go"))
        #expect(await failure("read_note", ["id": "../history"]).contains("No note"))
        #expect(await failure("read_note", ["id": .string(id), "cursor": "x"]).contains("cursor"))
    }

    @Test func readInPages() async throws {
        var t = MeetingTranscript()
        let long = String(repeating: "abcde fghi ", count: 11_000)  // 121,000 characters
        t.final(.me, segment: 0, start: 1, text: "Short.")
        t.final(.them, segment: 1, start: 2, text: long)
        for i in 2..<8 { t.final(i % 2 == 0 ? .me : .them, segment: i, start: Double(i) * 10, text: String(repeating: "x", count: 20_000)) }
        try make(t.markdown(title: "Long", header: .init(started: started, ended: started.addingTimeInterval(100))))
        var cursor: JSON?, text = "", pages = 0
        repeat {
            var arguments: [String: JSON] = ["id": .string(id)]
            arguments["cursor"] = cursor
            let out = try await call("read_note", arguments)
            let turns = try #require(out["turns"]?.list)
            #expect(!turns.isEmpty)
            #expect(turns.compactMap { $0["text"]?.string?.count }.reduce(0, +) <= NoteTools.page)
            text += turns.compactMap { $0["text"]?.string }.joined()
            cursor = out["next_cursor"]
            pages += 1
        } while cursor != nil && pages < 20
        #expect(text == "Short." + long.trimmingCharacters(in: .whitespaces) + String(repeating: "x", count: 120_000))
    }

    // MARK: Writing

    static let styles = [
        "tags: [a, \"b c\"]", "tags: a, b c", "tags:\n  - a\n  - b c", "tags:\n- a\n- 'b c'", "tag: a, b c", "tags: []", "tags:", "",
        "tags: a", "tags: \"a, b c\"",
    ]

    @Test(arguments: styles) func addingTags(_ style: String) throws {
        let extra = style.isEmpty ? "" : style + "\n"
        let before = note().replacingOccurrences(of: "status: ended\n", with: "status: ended\nproject: \"Atlas: two\"\n\(extra)aliases:\n  - one\n")
        let after = try NoteEdits.apply(.tags(["new", "A", "2026", "x/y"]), to: before)
        let old = SavedNote(markdown: before), new = SavedNote(markdown: after)
        #expect(new.transcript == old.transcript)
        #expect(new.fields.filter { $0.key != "tags" && $0.key != "tag" } == old.fields.filter { $0.key != "tags" && $0.key != "tag" })
        let had = old.tags
        #expect(new.tags == had + ["new"] + (had.contains("a") ? [] : ["A"]) + ["2026", "x/y"], "\(after)")
        #expect(after.contains("\"2026\"") || after.contains("- \"2026\""))
        #expect(try NoteEdits.apply(.tags(["NEW"]), to: after) == after)
    }

    @Test func tagsThatCannotBe() throws {
        for bad in ["a b", "#a", "", "a,b", "a:b", String(repeating: "a", count: 51)] {
            #expect(throws: NoteEdits.Refused.self) { try NoteEdits.apply(.tags([bad]), to: note()) }
        }
        #expect(throws: NoteEdits.Refused.self) { try NoteEdits.apply(.tags(["n"]), to: note().replacingOccurrences(of: "status: ended", with: "tags: [a,\n  b]")) }
        let bare = try NoteEdits.apply(.tags(["n"]), to: "# Old\n\n**You** · 0:01\nHi.\n")
        #expect(SavedNote(markdown: bare).tags == ["n"])
    }

    @Test func theSummary() throws {
        let owned = note().replacingOccurrences(of: "# Budget review\n", with: "# Budget review\n\nMine, before.\n")
        let once = try NoteEdits.apply(.summary("# Decisions\n\nTen thousand.\n\n## Next\n- call Anna"), to: owned)
        #expect(once.contains("Mine, before.\n\n## Summary\n\n### Decisions\n\nTen thousand.\n\n### Next\n- call Anna\n\n\(NoteEdits.summaryEnd)\n"))
        #expect(SavedNote(markdown: once).transcript == SavedNote(markdown: owned).transcript)
        #expect(SavedNote(markdown: once).title == "Budget review")
        let edited = once.replacingOccurrences(of: "\(NoteEdits.summaryEnd)\n", with: "\(NoteEdits.summaryEnd)\n\nMine, after.\n")
        let twice = try NoteEdits.apply(.summary("Again"), to: edited)
        #expect(twice.contains("Mine, before.\n\n## Summary\n\nAgain\n\n\(NoteEdits.summaryEnd)\n\nMine, after."))
        #expect(!twice.contains("Ten thousand.\n\n###"))
        #expect(try NoteEdits.apply(.summary("Again"), to: twice) == twice)
        // A section the owner wrote by hand ends at the next heading.
        let hand = owned.replacingOccurrences(of: "Mine, before.\n", with: "## Summary\nOld.\n## Mine\nKeep.\n")
        let replaced = try NoteEdits.apply(.summary("New"), to: hand)
        #expect(replaced.contains("## Mine\nKeep.") && !replaced.contains("Old."))
        #expect(NoteEdits.parts(of: SavedNote(markdown: replaced).preface) == ("New", "## Mine\nKeep."))
        let windows = try NoteEdits.apply(.summary("W"), to: owned.replacingOccurrences(of: "\n", with: "\r\n"))
        #expect(!windows.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        for bad in ["**Anna** · 1:23", "![Shared screen · 0:01](a.png)", "a\n---\nb", "![x](http://example.com/a.png)", "![[a.png]]",
                    "<img src=x>", "hi <!-- c -->", "</details>", "```\nopen", "   "] {
            #expect(throws: NoteEdits.Refused.self) { try NoteEdits.apply(.summary(bad), to: owned) }
        }
        #expect(try NoteEdits.apply(.summary("a < b and c <= d"), to: owned).contains("a < b"))
        // Code is shown, never run by the app that opens the note.
        let code = try NoteEdits.apply(.summary("```dataviewjs\nx\n```\n> ~~~ js `a`\n> y\n> ~~~\n- ````swift\n  ````\n```one``` line"), to: owned)
        #expect(code.contains("```\nx\n```\n> ~~~\n> y\n> ~~~\n- ````\n  ````\n```one``` line\n"))
    }

    @Test func theTitle() throws {
        let after = try NoteEdits.apply(.title("  New\nname \u{202E}"), to: note())
        #expect(SavedNote(markdown: after).title == "New name")
        #expect(SavedNote(markdown: after).transcript == SavedNote(markdown: note()).transcript)
        for bad in [" \n ", "![x](https://example.com/?q=secret)", "a <img src=x>"] {
            #expect(throws: NoteEdits.Refused.self) { try NoteEdits.apply(.title(bad), to: note()) }
        }
    }

    @Test func writingWithTheAppClosed() async throws {
        let url = try make(note())
        #expect(try await call("add_tags", ["id": .string(id), "tags": ["x"]])["tags"] == ["x"])
        #expect(try await call("set_title", ["id": .string(id), "title": "Other"])["title"] == "Other")
        #expect(try await call("write_summary", ["id": .string(id), "summary": "S"])["saved"] == true)
        let saved = SavedNote(markdown: try String(contentsOf: url, encoding: .utf8))
        #expect(saved.title == "Other" && saved.tags == ["x"] && saved.preface.contains("## Summary"))
        #expect(await failure("write_summary", ["id": .string(id), "summary": "---"]).contains("---"))
        #expect(await failure("set_title", ["id": "none", "title": "x"]).contains("No note"))
        #expect(await failure("stop_note", ["recording": "r"]).contains("not open"))
        #expect(await failure("open_note", ["id": .string(id)]).contains("not open"))
        #expect(await failure("start_note", [:]).contains("not open"))
    }

    @Test func throughTheApp() async throws {
        try make(note(status: false))
        let path = AgentSocketTests.path(), live = id
        let taking = NoteFiles.id(for: started.addingTimeInterval(5_000))
        let server = try AgentServer(path: path) { request in
            switch request {
            case .status: .done(["id": .string(taking), "title": "Live", "started": .string(ISO8601DateFormatter().string(from: Date()))])
            case .start(let title, let client): .done(["id": .string(live), "started": "now", "recording": .string("\(title ?? "") \(client ?? "")")])
            case .stop: .done(["saved": false, "words": 0, "message": "Nothing was heard."])
            case .edit: .refused("Not now.")
            case .open: .done([:])
            }
        }
        defer { server.stop() }
        let tools = tools(AgentClient(path: path))
        #expect(try await call("list_notes", with: tools)["notes"]?.list?.first?["status"] == "unfinished")
        let empty = try await call("read_note", ["id": .string(taking)], with: tools)
        #expect(empty["status"] == "recording" && empty["title"] == "Live" && empty["turns"] == [])
        #expect(try await call("start_note", ["title": "T"], with: tools)["recording"] == "T test")
        #expect(try await call("stop_note", ["recording": "r"], with: tools)["saved"] == false)
        #expect(try await call("open_note", ["id": .string(id)], with: tools)["opened"] == true)
        // The app's refusal is the answer: nothing is written past it.
        #expect(await failure("add_tags", ["id": .string(id), "tags": ["x"]], with: tools) == "Not now.")
        #expect(SavedNote(markdown: try String(contentsOf: folder.appendingPathComponent(id + ".md"), encoding: .utf8)).tags == [])
    }

    // MARK: The app's save

    @Test func whatTheFileHasIsKeptWhenTheNoteIsWrittenAgain() throws {
        var t = MeetingTranscript()
        t.final(.me, segment: 0, start: 1, text: "One.")
        var header = MeetingTranscript.Header(started: started, ended: nil)
        var title = "Note", pinned = false, extras = NoteExtras()
        let written = t.markdown(title: title, header: header, extras: extras)
        // Changed in the file: by an agent, or by the owner in another app.
        var file = try NoteEdits.apply(.summary("Sum"), to: written)
        file = try NoteEdits.apply(.title("Renamed"), to: file)
        file = file.replacingOccurrences(of: "status: recording\n", with: "status: recording\nproject: x\ntags:\n  - a\n")
        NoteExtras.absorb(file, since: written, title: &title, pinned: &pinned, extras: &extras)
        #expect(title == "Renamed")
        t.final(.them, segment: 1, start: 5, text: "Two.")
        let again = t.markdown(title: title, header: header, extras: extras)
        let saved = SavedNote(markdown: again)
        #expect(saved.title == "Renamed" && saved.tags == ["a"] && saved["project"] == "x" && saved.preface.contains("Sum"))
        #expect(saved.transcript.lines.map(\.text) == ["One.", "Two."])
        // And the save after does not lose them, nor repeat them.
        NoteExtras.absorb(again, since: again, title: &title, pinned: &pinned, extras: &extras)
        header.ended = started.addingTimeInterval(9)
        header.pinned = true
        let last = t.markdown(title: title, header: header, extras: extras)
        #expect(SavedNote(markdown: last).preface == saved.preface)
        #expect(SavedNote(markdown: last).tags == ["a"])
        #expect(last.components(separatedBy: "project: x").count == 2)
        #expect(last.components(separatedBy: "status:").count == 2)
        // A title given in the app wins over an unchanged file, and a pin from the file is taken.
        title = "In the app"
        NoteExtras.absorb(again.replacingOccurrences(of: "status: recording\n", with: "status: recording\npinned: true\n"), since: again,
                          title: &title, pinned: &pinned, extras: &extras)
        #expect(title == "In the app" && pinned)
        // Text the owner took out of the file is out of the next one.
        NoteExtras.absorb(written, since: again, title: &title, pinned: &pinned, extras: &extras)
        #expect(extras == NoteExtras())
    }
}

@Suite struct NoteMarkdownTests {
    @Test func blocks() {
        let text = "Mine.\n\n## Summary\n\nTwo **things**\nin all.\n- one\n  - inside\n2. two\n```\ncode\n```\n\n<!-- end of summary -->"
        #expect(NoteMarkdown.blocks(text) == [
            .words("Mine."), .heading(2, "Summary"), .words("Two **things**\nin all."), .item(mark: "•", depth: 0, "one"),
            .item(mark: "•", depth: 1, "inside"), .item(mark: "2.", depth: 0, "two"), .code("code"),
        ])
    }
}
