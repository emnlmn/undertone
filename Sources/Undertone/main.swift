import UndertoneCore
import AppKit
import FluidAudio
import Foundation

// `Undertone --mcp`: an MCP server over stdio for the agent the owner connects (MCPProcess). First of all: nothing else is to start.
if CommandLine.arguments.contains("--mcp") { MCPProcess.run() }

// `Undertone --import <audio file>... [--join | --into <note>]`: what Import Audio does, with no window: the note is written, in the folder UNDERTONE_NOTES says when it
// is set, and its path printed. For development and checks.
if let flag = CommandLine.arguments.firstIndex(of: "--import"), CommandLine.arguments.count > flag + 1 {
    let urls = CommandLine.arguments[(flag + 1)...].prefix { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
    Task {
        do {
            let engine = Engine()
            try await engine.load(vocabulary: Paths.readVocabulary().terms) { _ in }
            let files = await AudioImport.inOrder(urls)
            let into = CommandLine.arguments.firstIndex(of: "--into").map { URL(fileURLWithPath: CommandLine.arguments[$0 + 1]) }
            for piece in into != nil || CommandLine.arguments.contains("--join") ? [files] : files.map({ [$0] }) {
                let (note, voices) = try await AudioImport.read(piece, into: into, with: Notetaker(engine: engine)) { _ in }
                print(note.file?.path ?? "nothing heard", voices ? "" : "(voices not told apart)")
            }
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    RunLoop.main.run()
}

// `Undertone --transcribe <audio file>`: loads the model (downloading it the first time), prints the text and ends.
// For development and checks; the app never takes this path.
if let flag = CommandLine.arguments.firstIndex(of: "--transcribe"), CommandLine.arguments.count > flag + 1 {
    let path = CommandLine.arguments[flag + 1]
    Task {
        do {
            let engine = Engine()
            let started = Date()
            try await engine.load(vocabulary: Paths.readVocabulary().terms) { progress in
                FileHandle.standardError.write("\r\(Int(progress.fractionCompleted * 100))% \(progress.phase)   ".data(using: .utf8)!)
            }
            FileHandle.standardError.write("\nloaded in \(String(format: "%.1f", Date().timeIntervalSince(started))) s\n".data(using: .utf8)!)
            let read = Date()
            let text = try await engine.transcribe(file: URL(fileURLWithPath: path))
            FileHandle.standardError.write("read in \(String(format: "%.2f", Date().timeIntervalSince(read))) s\n".data(using: .utf8)!)
            print(text)
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    RunLoop.main.run()
}

// `Undertone --note <audio file>`: the note of that recording, as if the others had said it in a call, with their voices told
// apart as they speak; with `--mic` after it, as if they were all in the room. Nothing is written to the Notes folder.
if let flag = CommandLine.arguments.firstIndex(of: "--note"), CommandLine.arguments.count > flag + 1 {
    let path = CommandLine.arguments[flag + 1]
    Task {
        do {
            let engine = Engine()
            try await engine.load(vocabulary: Paths.readVocabulary().terms) { _ in }
            guard await Voices.shared.load() else { throw Engine.Failure.notReady }
            let samples = try AudioConverter().resampleAudioFile(path: path)
            let start = Date()
            let note = await Notetaker(engine: engine).replay(samples, as: CommandLine.arguments.contains("--mic") ? .me : .them)
            FileHandle.standardError.write(String(format: "%.1f s of sound in %.1f s\n", Double(samples.count) / Engine.sampleRate,
                                                  Date().timeIntervalSince(start)).data(using: .utf8)!)
            print(note.markdown)
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    RunLoop.main.run()
}

// `Undertone --voices <audio file> [earlier audio file]`: what a dictation of that recording writes with Tell Voices Apart on, and
// the time it takes. The voices of the earlier file are named "Earlier 1", "Earlier 2"… for this run, to see them recognised.
if let flag = CommandLine.arguments.firstIndex(of: "--voices"), CommandLine.arguments.count > flag + 1 {
    let path = CommandLine.arguments[flag + 1]
    let earlier = CommandLine.arguments.dropFirst(flag + 2).first.flatMap { $0.hasPrefix("-") ? nil : $0 }
    Task {
        do {
            let engine = Engine()
            try await engine.load(vocabulary: Paths.readVocabulary().terms) { _ in }
            guard await Voices.shared.load() else { throw Engine.Failure.notReady }
            if let earlier, let before = await engine.voiced(try AudioConverter().resampleAudioFile(path: earlier)) {
                let spans = await Voices.shared.spans(before)
                let split = Turns.split(try await engine.transcribe(before).words, spans)
                _ = await VoiceNames.shared.recognise(split, spans: spans, samples: before)
                for heard in VoiceNames.shared.last {
                    VoiceNames.shared.teachForNow(heard.print, as: "Earlier \(heard.number)")
                    print("Earlier \(heard.number): \(VoiceNames.excerpt(heard.words, 80))")
                }
                print("")
            }
            let samples = try AudioConverter().resampleAudioFile(path: path)
            guard let voiced = await engine.voiced(samples) else { throw Engine.Failure.notReady }
            var start = Date()
            let read = try await engine.transcribe(voiced)
            let alone = Date().timeIntervalSince(start)
            start = Date()
            async let spans = Voices.shared.spans(voiced)
            _ = try await engine.transcribe(voiced)
            let voices = await spans
            let split = Turns.split(read.words, voices)
            let names = await VoiceNames.shared.recognise(split, spans: voices, samples: voiced)
            let both = Date().timeIntervalSince(start)
            FileHandle.standardError.write(String(format: "%.1f s of sound: words %.2f s, words and voices %.2f s\n",
                                                  Double(voiced.count) / Engine.sampleRate, alone, both).data(using: .utf8)!)
            print(Voices.labelled(split.turns, names: names) ?? Cleanup.clean(read.text))
            exit(0)
        } catch {
            FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
            exit(1)
        }
    }
    RunLoop.main.run()
}

// `Undertone --polish-eval`: the evaluation set of the cleanup through the on-device model; prints results and timings.
if CommandLine.arguments.contains("--polish-eval") {
    Task { exit(await PolishEvalCommand.run()) }
    RunLoop.main.run()
}

// `Undertone --polish "<text>"`: one sentence through Smart Cleanup, with the model's answer and the time.
if let flag = CommandLine.arguments.firstIndex(of: "--polish"), CommandLine.arguments.count > flag + 1 {
    let text = CommandLine.arguments[flag + 1]
    Task {
        guard #available(macOS 26, *) else { exit(1) }
        setenv("POLISH_DEBUG", "1", 1)
        let polisher = Polisher()
        for _ in 0..<3 {
            polisher.prepare()
            try? await Task.sleep(for: .milliseconds(500))
            let start = Date()
            let out = (try? await polisher.polish(UndertoneCore.Cleanup.clean(text))) ?? "error"
            print("\(Int(Date().timeIntervalSince(start) * 1000)) ms\n\(out)\n")
        }
        exit(0)
    }
    RunLoop.main.run()
}

// `Undertone --read-text <picture>`: the text of a picture, read with Vision's accurate reader, printed as a JSON list of its
// lines. The app runs it for each picture of a shared screen it keeps, in a process of its own (SharedScreen.readApart).
if let flag = CommandLine.arguments.firstIndex(of: "--read-text"), CommandLine.arguments.count > flag + 1 {
    guard let lines = SharedScreen.read(URL(fileURLWithPath: CommandLine.arguments[flag + 1])),
          let json = try? JSONEncoder().encode(lines) else { exit(1) }
    FileHandle.standardOutput.write(json)
    exit(0)
}

// `Undertone --shared-screen <bundle id> [seconds]`: captures that app's largest window as a note would, for 60 s or the given
// seconds, into ./shared-screen; prints what Vision saw in each still picture and which ones were kept. A browser counts only on
// a Meet call. Needs Screen Recording for the app that runs it (the terminal).
if let flag = CommandLine.arguments.firstIndex(of: "--shared-screen"), CommandLine.arguments.count > flag + 1 {
    let id = CommandLine.arguments[flag + 1]
    let seconds = CommandLine.arguments.count > flag + 2 ? Double(CommandLine.arguments[flag + 2]) ?? 60 : 60
    let app = CallApps.app(for: id) ?? CallApps.App(name: id, bundleID: id, isBrowser: false)
    _ = NSApplication.shared  // ScreenCaptureKit needs the window server's connection, which the app sets up
    print("Screen Recording: \(SharedScreen.permitted ? "granted" : "not granted")")
    Task { @MainActor in
        let screen = SharedScreen()
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("shared-screen")
        screen.onLook = { look, shared in
            let faces = look.faces.reduce(0, +)
            print("looked: \(shared ? "SHARED" : "not shared") · faces \(String(format: "%.2f", faces)) · \(look.lines.count) lines · \(look.lines.prefix(3).joined(separator: " | "))")
        }
        screen.onShot = { shot in print("kept \(shot.path) at \(MeetingTranscript.clock(shot.start))") }
        screen.start(app: app, started: Date(), folder: folder)
        try? await Task.sleep(for: .seconds(seconds))
        screen.stop()
        exit(0)
    }
    RunLoop.main.run()
}

// `Undertone --microphones`: the list in the owner's order, the lid, and the one a dictation would use.
if CommandLine.arguments.contains("--microphones") {
    let order = MicrophoneOrder.shared
    let current = order.current()
    for (index, microphone) in order.priority.microphones.enumerated() {
        let status = order.priority.status(of: microphone, connected: order.connected, lidClosed: order.lidClosed)
        print("\(index + 1). \(microphone.name)  [\(microphone.kind), \(status)]")
    }
    print("lid closed: \(order.lidClosed)")
    print("dictation uses: \(current?.name ?? "none")")
    exit(0)
}

// `Undertone --iconset <folder>`: writes the app's icon at every size, for scripts/bundle.sh.
if let flag = CommandLine.arguments.firstIndex(of: "--iconset"), CommandLine.arguments.count > flag + 1 {
    do {
        try Mark.writeIconset(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
        exit(0)
    } catch {
        FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
