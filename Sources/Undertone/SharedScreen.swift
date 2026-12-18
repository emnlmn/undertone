import AppKit
import OSLog
import ScreenCaptureKit
import UndertoneCore
import Vision

/// Pictures of what is shared in a call, for the note: the call app's window is captured every 2 seconds; a picture that
/// changed and then stayed still is looked at by Vision, on this Mac, and kept only when it shows a shared screen (a slide, a
/// document, code), not the participants, and not the picture kept before moved by a few lines. Its text is read again, well,
/// in a process of its own. Off by default: it needs Screen Recording, which the rest of Undertone does not.
/// Needs nothing else: ScreenCaptureKit and Vision ship with macOS 14, the oldest Undertone runs on, and Vision's fast reader is
/// ready in a fraction of a second, about 40 MB while it reads, so nothing is loaded ahead.
@MainActor
final class SharedScreen {
    static let key = "capturesSharedScreens"
    static let interval: Duration = .seconds(2)
    /// The widest a kept picture is, in pixels.
    static let widest: CGFloat = 1920

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static var permitted: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS once; after that macOS only lists Undertone in System Settings, so the pane is opened too.
    static func requestPermission() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// A picture kept: where it is in the note and what it says.
    var onShot: ((MeetingTranscript.Shot) -> Void)?
    /// The text of a kept picture, read well a little after it was kept: its path in the note, and its lines.
    var onText: ((String, [String]) -> Void)?
    /// Each still picture Vision looked at, and whether it was taken for a shared screen: for `--shared-screen`.
    var onLook: ((Slides.Look, Bool) -> Void)?

    private let log = Logger(subsystem: "Undertone", category: "shared-screen")
    private var task: Task<Void, Never>?

    /// Captures `app`'s call window until `stop`. The pictures go in `folder`, a folder named like the note beside it.
    func start(app: CallApps.App, started: Date, folder: URL) {
        stop()
        log.info("Watching \(app.name, privacy: .public) for a shared screen")
        task = Task { [weak self] in
            var picker = SlidePicker()
            var missing = false
            // The text of the picture kept last: the next one is kept once a good part of its text is new.
            var shown: [String] = []
            // The part of the window the picker compares: the shared area of the picture kept last, where the videos of the
            // participants beside it neither hide a new slide nor make the same one new again; the whole window until then.
            var watched: Slides.Box?
            while !Task.isCancelled {
                guard let self else { return }
                if let (image, sharedTab) = await self.capture(app) {
                    missing = false
                    let at = Date().timeIntervalSince(started)
                    let part = watched
                    if picker.push(await Task.detached(priority: .utility) { Self.thumbnail(Self.crop(image, to: part)) }.value) {
                        let (look, area, kept) = await Task.detached(priority: .utility) { () -> (Slides.Look, Slides.Box?, CGImage) in
                            let (look, area) = Self.look(image)
                            return (look, area, Self.crop(image, to: area))
                        }.value
                        // The tab you share from the browser: kept only with the browser's own words on it that it is shared.
                        var shared = sharedTab ? Slides.isSharedTab(look) : Slides.looksShared(look)
                        // The text of the picture it would keep: the area cut out, or the whole window.
                        var content = look.lines
                        // The area cut out must show the content itself, not a participant's tile beside "is presenting".
                        if shared, area != nil {
                            let inside = await Task.detached(priority: .utility) { Self.look(kept).0 }.value
                            shared = Slides.showsContent(inside)
                            content = inside.lines
                        }
                        self.onLook?(look, shared)
                        // A page scrolled by a few lines is the picture kept before, kept again once a quarter of its text is new.
                        let new = await Task.detached(priority: .utility) { [shown, content] in Slides.newText(content, since: shown) }.value
                        self.log.info("Looked at a still picture: \(shared ? "shared" : "not shared", privacy: .public), \(Int(new * 100))% new text, \(look.lines.count) lines, \(look.faces.count) faces, \(area == nil ? "whole window" : "cropped", privacy: .public)")
                        if shared, new >= Slides.newEnough {
                            shown = content
                            await self.keep(kept, at: at, folder: folder)
                        }
                        // The area it showed, shared, is watched from now on; the whole window again when nothing is shared.
                        let next = shared ? area : nil
                        if next != watched {
                            watched = next
                            picker.watch(await Task.detached(priority: .utility) { Self.thumbnail(Self.crop(image, to: next)) }.value)
                        }
                    }
                } else if !missing {
                    missing = true
                    self.log.info("No call window of \(app.name, privacy: .public) to capture")
                }
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    // MARK: Capturing

    /// The call's window, captured: the app's largest window on screen, and in a browser a window on a call (Meet's title).
    /// When the call's tab is behind another, the browser's largest window, as the tab being presented: `sharedTab`, kept only
    /// if the browser says on it that it is shared. Nil when there is none, or without the permission.
    private func capture(_ app: CallApps.App) async -> (CGImage, sharedTab: Bool)? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        let windows = content.windows.filter { window in
            window.owningApplication?.bundleIdentifier == app.bundleID && window.windowLayer == 0
                && window.frame.width >= 480 && window.frame.height >= 320
        }
        let largest: ([SCWindow]) -> SCWindow? = { $0.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } }
        let call = app.isBrowser ? largest(windows.filter { $0.title.map(CallApps.isCall(windowTitle:)) ?? false }) : largest(windows)
        guard let window = call ?? (app.isBrowser ? largest(windows) : nil) else { return nil }
        guard let image = await capture(window) else { return nil }
        return (image, call == nil)
    }

    private func capture(_ window: SCWindow) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = min(CGFloat(filter.pointPixelScale), Self.widest / window.frame.width)
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            log.error("Capture failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The grey thumbnail the picker compares.
    private nonisolated static func thumbnail(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: Slides.width * Slides.height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: Slides.width, height: Slides.height, bitsPerComponent: 8,
                bytesPerRow: Slides.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: Slides.width, height: Slides.height))
        }
        return pixels
    }

    /// The faces and the text Vision finds in a picture, to decide, and the shared screen inside the window: the largest
    /// rectangle in it, without the browser, the call's controls and the tiles of the participants.
    private nonisolated static func look(_ image: CGImage) -> (Slides.Look, Slides.Box?) {
        let faces = VNDetectFaceRectanglesRequest()
        let rectangles = VNDetectRectanglesRequest()
        // Loose on purpose: stricter, Vision misses the shared screen in some captures of the same call. The area is chosen
        // among what it finds by its size (Slides.sharedArea), and must then show text (Slides.showsContent).
        rectangles.minimumSize = 0.1
        rectangles.maximumObservations = 8
        rectangles.minimumAspectRatio = 0.1
        rectangles.quadratureTolerance = 20
        rectangles.minimumConfidence = 0
        // Fast, not accurate: the accurate reader prepares its model for minutes the first time after each install, on the CPU
        // while the Neural Engine reads the call, and nothing is kept meanwhile. The fast one is ready in a quarter of a second
        // and reads a slide well enough to tell it from faces and to search it.
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        try? VNImageRequestHandler(cgImage: image).perform([faces, text, rectangles])
        let look = Slides.Look(
            faces: (faces.results ?? []).map { Double($0.boundingBox.width * $0.boundingBox.height) },
            lines: (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        )
        let boxes = (rectangles.results ?? []).map {
            Slides.Box(x: $0.boundingBox.minX, y: $0.boundingBox.minY, width: $0.boundingBox.width, height: $0.boundingBox.height)
        }
        return (look, Slides.sharedArea(boxes))
    }

    /// The part of the picture in `area`, from Vision's bottom left to the image's top left; the whole picture without one.
    private nonisolated static func crop(_ image: CGImage, to area: Slides.Box?) -> CGImage {
        guard let area else { return image }
        let width = Double(image.width), height = Double(image.height)
        let rect = CGRect(x: area.x * width, y: (1 - area.y - area.height) * height, width: area.width * width, height: area.height * height)
        return image.cropping(to: rect.integral) ?? image
    }

    /// The text of the picture at `url`, read with Vision's accurate reader: `Undertone --read-text`, which the app runs for
    /// each picture it keeps (`readApart`). The first read after an install waits for the reader's model, one to three
    /// minutes; until then the picture has no text, rather than the fast reader's guesses. Nil when the picture does not open.
    nonisolated static func read(_ url: URL) -> [String]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.automaticallyDetectsLanguage = true
        text.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([text])
        return (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    /// The text of a kept picture, read by `Undertone --read-text` in a process of its own, one picture at a time, behind the
    /// capture. Vision reads one text at a time in a process: while the accurate reader prepared its model, the fast reader of
    /// each capture waited behind it, and nothing was kept for minutes. Empty when the read fails.
    private nonisolated static func readApart(_ url: URL) async -> [String] {
        guard let executable = Bundle.main.executableURL else { return [] }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = ["--read-text", url.path]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: []) }
                // Read while it writes, to the end: a long text never waits on a full pipe.
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let lines = process.terminationStatus == 0 ? try? JSONDecoder().decode([String].self, from: data) : nil
                done.resume(returning: lines ?? [])
            }
        }
    }

    /// The reads waiting, in order: each starts when the one before is done, and goes on after the note ends.
    private var reading: Task<Void, Never>?

    /// Writes the picture, named by its time in the note ("12-04.avif"), and hands it to the note. AVIF, an open format every
    /// browser and Markdown app shows, a sixth of a PNG for a slide (82 KB for 525) with its text as sharp; JPEG where macOS
    /// cannot write AVIF.
    private func keep(_ image: CGImage, at time: Double, folder: URL) async {
        let stem = MeetingTranscript.clock(time).replacingOccurrences(of: ":", with: "-")
        let written = await Task.detached { () -> String? in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (type, ext, quality) in [("public.avif", "avif", 0.65), ("public.jpeg", "jpg", 0.8)] {
                let url = folder.appendingPathComponent(stem + "." + ext)
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination) { return stem + "." + ext }
                try? FileManager.default.removeItem(at: url)
            }
            return nil
        }.value
        guard let name = written else {
            log.error("Picture not written")
            return
        }
        let url = folder.appendingPathComponent(name)
        log.info("Shared screen kept at \(name, privacy: .public)")
        let path = folder.lastPathComponent + "/" + name
        onShot?(MeetingTranscript.Shot(start: time, path: path, text: []))
        let before = reading
        let onText = onText
        reading = Task { [log] in
            await before?.value
            let lines = await Self.readApart(url)
            log.info("Read \(lines.count) lines in \(name, privacy: .public)")
            onText?(path, lines)
        }
    }
}
