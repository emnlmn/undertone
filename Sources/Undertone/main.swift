import UndertoneCore
import AppKit
import Foundation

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

// `Undertone --microphones`: the inputs Core Audio lists, the default, the lid, and the one a dictation would use.
if CommandLine.arguments.contains("--microphones") {
    let defaultID = Microphones.defaultInput()
    for input in Microphones.inputs() {
        let marks = [input.id == defaultID ? "default" : nil, input.device.builtIn ? "built-in" : nil, input.device.virtual ? "virtual" : nil]
        print("\(input.name)  [\(marks.compactMap { $0 }.joined(separator: ", "))]")
    }
    print("lid closed: \(Microphones.lidClosed())")
    print("dictation uses: \(Microphones.current()?.name ?? "none")")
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
