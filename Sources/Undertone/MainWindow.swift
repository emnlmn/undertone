import AppKit
import SwiftUI
import UndertoneCore

extension NSApplication {
    /// In front of the other apps, for something the owner has just asked for. `activate()` is only a request, which macOS turns down when
    /// the app in front has not given way: the window then opened behind it.
    func comeForward() { activate(ignoringOtherApps: true) }
}

/// Undertone's one window: the notes, the deleted ones and the settings, each a list with its page. It has two sizes, each remembered:
/// wide from the menu, to read; narrow when a note starts, beside the call, with the list behind a button. It shows itself without
/// taking the focus from the call; a click makes it the window in front. While it is open Undertone is an app like the others, in the
/// Dock, in ⌘⇥ and in the menu bar at the top; closed, it is only the mark among the status items.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let wide: CGFloat = 760
    private static let least = NSSize(width: 380, height: 340)

    let desk: Desk
    private unowned let controller: Controller
    private var window: NSWindow?
    private var timer: Timer?
    /// A preview's size and place are not the owner's.
    private var previewing = false

    init(controller: Controller, actions: Desk.Actions) {
        self.controller = controller
        desk = Desk(actions: actions)
        super.init()
        desk.onLook = { [weak self] in self?.dress() }
    }

    /// In the Dock too it is open.
    private var isOpen: Bool { window?.isVisible == true || window?.isMiniaturized == true }
    var isKey: Bool { window?.isKeyWindow == true }

    /// The note that has just begun: on the page, beside the call when the window was closed.
    func show(_ model: NoteModel) {
        desk.own = model
        desk.show(model)
        present(narrow: true)
        window?.orderFrontRegardless()
    }

    /// From the menu: the note being taken, or the list with nothing open.
    func browse() {
        if !isOpen { desk.show(desk.live) } else { desk.go(.notes) }
        present(narrow: false)
        front()
    }

    func settings(_ page: SettingsPage? = nil, front: Bool = true) {
        present(narrow: false)
        desk.open(settings: page)
        if CommandLine.arguments.contains("--add-voice") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [desk] in desk.settings.adding = true } }
        if front { self.front() }
    }

    /// Brings the window back to the front, focused, on the Notetaker's note when it was closed.
    func focus() {
        if !isOpen {
            // A note thrown away, or one where nothing was heard, has no file.
            if desk.note == nil, let own = desk.own, own.recording || own.file != nil, !own.removed { desk.show(own) }
            present(narrow: desk.note != nil)
        }
        front()
    }

    /// From anywhere: the window comes to the front with the search over everything.
    func seek() {
        if !isOpen { desk.show(desk.live) }
        present(narrow: false)
        desk.seek()
        front()
    }

    /// From Spotlight: the window in front on that note, or on the list when the note is not there any more.
    func open(note id: String) {
        guard let (url, date) = Notes.all(in: Notes.folder).first(where: { $0.url.deletingPathExtension().lastPathComponent == id }),
              let entry = NoteLibrary.entry(at: url, date: date) else { browse(); return }
        if !isOpen { desk.show(desk.live) }
        present(narrow: false)
        desk.arrive(at: entry)
        front()
    }

    /// Open, for what the menu bar asks of it.
    func settle() { present(narrow: false) }

    private func front() {
        NSApp.comeForward()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        ended()
    }

    /// The keyboard is in a field, where ⌘⌫ deletes words and not the note.
    var writing: Bool { ((NSApp.keyWindow ?? window)?.firstResponder as? NSTextView)?.isEditable == true }

    /// The levels of the microphone and of the Mac, for the sphere: it follows whoever is louder.
    func hear(mine: Float? = nil, theirs: Float? = nil) {
        if let mine { heard.mine = mine }
        if let theirs { heard.theirs = theirs; heard.at = Date() }
        // A Mac that plays nothing may say nothing: its last level is not to stay.
        let mine = heard.mine, theirs = Date().timeIntervalSince(heard.at) < 0.3 ? heard.theirs : 0
        desk.figure.level = Double(max(mine, theirs))
        // Whose turn it is: the louder side, once it has been for a moment, so a cough does not take the turn.
        let louder: MeetingTranscript.Channel = mine >= theirs ? .me : .them
        if max(mine, theirs) < 0.35 || louder == side { turned = nil } else if let since = turned {
            if Date().timeIntervalSince(since) > 0.25 { (side, turned) = (louder, nil); show(last[side]) }
        } else { turned = Date() }
    }

    /// The voices heard so far. The sphere takes the shape of the one that is speaking, and is the calm one for a voice not told yet.
    func voices(_ all: [HeardVoice], latest: [MeetingTranscript.Channel: HeardVoice]) {
        last = latest
        if all.isEmpty { recognised = [] }
        if desk.cast != all { desk.cast = all }
        show(last[side])
    }

    private func show(_ voice: HeardVoice?) {
        guard voice != desk.speaking else { return }
        desk.speaking = voice
        desk.figure.become(voice?.prints ?? [], part: voice?.part ?? 0)
        // Once for each person of a note: the moment a voice turns out to be somebody.
        if let voice, voice.known, let name = voice.name, recognised.insert(name).inserted { desk.figure.pluff() }
    }

    private var last: [MeetingTranscript.Channel: HeardVoice] = [:]
    private var recognised: Set<String> = []
    private var side = MeetingTranscript.Channel.me
    private var turned: Date?
    private var heard = (mine: Float(0), theirs: Float(0), at: Date.distantPast)

    // MARK: The window

    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)  // a title or a name half written is kept
        ended()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        desk.library.refresh()
        desk.deleted.refresh()
    }

    /// Another window or app has the keyboard: a new shortcut is not waited for any more.
    func windowDidResignKey(_ notification: Notification) { Shortcuts.shared.cancel() }

    /// Said here and not as the window's `minSize`, which the page's hosting view clears.
    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        NSSize(width: max(size.width, Self.least.width), height: max(size.height, Self.least.height))
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { desk.history }
    func windowDidResize(_ notification: Notification) { measure() }
    func windowDidEndLiveResize(_ notification: Notification) { remember() }
    func windowDidMove(_ notification: Notification) { remember() }

    private func ended() {
        timer?.invalidate()
        timer = nil
        desk.library.stop()
        desk.deleted.stop()
        desk.settings.adding = false
        if desk.shelf == .settings, desk.settings.page == .microphones { MicrophoneOrder.shared.seen() }
        desk.show(desk.live)
        desk.seek(false)
        desk.filter = .init()
        desk.notice = nil
        Self.inDock(false)
    }

    /// In the Dock and ⌘⇥ while the window is open, among the status items only after.
    private static func inDock(_ on: Bool) {
        let policy: NSApplication.ActivationPolicy = on ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private func measure() {
        guard let window else { return }
        if desk.room != window.frame.width { desk.room = window.frame.width }
        let narrow = window.frame.width < Self.wide
        if narrow != desk.narrow {
            desk.narrow = narrow
            desk.listing = false
        }
    }

    /// Each size has a place of its own.
    private func remember() {
        guard let window, window.isVisible, !previewing else { return }
        window.saveFrame(usingName: window.frame.width < Self.wide ? "Note" : "Notes")
    }

    private func dress() { window?.appearance = desk.look.appearance }

    private func present(narrow: Bool) {
        desk.library.refresh()
        desk.deleted.refresh()
        let window = self.window ?? make()
        self.window = window
        if window.isMiniaturized { window.deminiaturize(nil) }
        guard !window.isVisible else { return }
        place(window, narrow: narrow)
        // A place kept from before can be smaller than the page needs.
        var frame = window.frame
        let missing = max(0, Self.least.height - frame.height)
        frame.size = NSSize(width: max(frame.width, Self.least.width), height: frame.height + missing)
        frame.origin.y -= missing
        window.setFrame(frame, display: false)
        measure()
        Self.inDock(true)
        window.orderFrontRegardless()
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
        // The settings live in UserDefaults, Core Audio and macOS, which say nothing when they change; and once open, the notes deleted
        // long ago are let go.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let desk = self?.desk else { return }
                if desk.shelf == .settings { desk.settings.changes += 1 }
                let old = desk.deleted.expired()
                if !old.isEmpty, !desk.letting { desk.letting = true; desk.discard(old) }
            }
        }
    }

    private func place(_ window: NSWindow, narrow: Bool) {
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        if narrow {
            if window.setFrameUsingName("Note") { return }
            // The first time on the right of the screen, beside the call rather than over it.
            let size = NSSize(width: 460, height: min(620, screen.height - 40))
            window.setFrame(NSRect(x: screen.maxX - size.width - 20, y: screen.maxY - size.height - 20, width: size.width, height: size.height), display: false)
        } else {
            if window.setFrameUsingName("Notes") { return }
            let size = NSSize(width: min(1040, screen.width - 40), height: min(720, screen.height - 40))
            window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
    }

    private func make() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Undertone"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // Empty: it only makes the title bar as tall as the page's own row of buttons, so the window's stand level with them.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.appearance = desk.look.appearance
        window.backgroundColor = Style.ground
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.delegate = self
        let host = NSHostingView(rootView: WindowView(desk: desk, controller: controller))
        host.safeAreaRegions = []
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    // MARK: Development

    /// The window in one state, for a screenshot.
    func preview(_ words: [String]) {
        previewing = true
        desk.keeps = false
        func after(_ word: String) -> String? { words.firstIndex(of: word).flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil } }
        window?.setContentSize(words.contains("least") ? Self.least : words.contains("narrow") ? NSSize(width: 460, height: 620) : NSSize(width: 1040, height: 720))
        // `room <width>`: as on a larger screen.
        if let width = after("room").flatMap(Double.init) { window?.setContentSize(NSSize(width: width, height: 800)) }
        window?.center()
        if words.contains("light") { window?.appearance = NSAppearance(named: .aqua) }
        if words.contains("dark") { window?.appearance = NSAppearance(named: .darkAqua) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            // `front`: over the other apps' windows, without taking the keyboard from them.
            if words.contains("front") { window?.orderFrontRegardless() }
            // `focus`: as when the owner asks for it.
            if words.contains("focus") { front() }
            if words.contains("deleted") { desk.go(.deleted) }
            desk.filter = .init(kind: words.contains("conversations") ? .conversations : nil, slides: words.contains("pictures"), person: after("person"), tag: after("tag"))
            desk.details = words.contains("details")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                if let index = after("open").flatMap(Int.init), desk.listed.indices.contains(index) {
                    desk.open(desk.listed[index])
                }
                desk.sheet = words.contains("sheet")
                if words.contains("slide") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [desk] in desk.slide = desk.shown?.transcript.shots.first?.path } }
            }
            // `seek <words> <n>`: the search over everything, and its n-th result opened.
            if let words = after("seek") {
                desk.seek()
                desk.seeker.query = words == "-" ? "" : words
                if let index = after(words).flatMap(Int.init) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [desk] in
                        if desk.seeker.results.indices.contains(index) { desk.open(desk.seeker.results[index]) }
                    }
                }
            }
            // `select <word> <count>`: that many letters of the transcript selected from a word; `mark`: and marked; `copied`: and copied text printed.
            if let word = after("select"), let count = after(word).flatMap(Int.init) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [self] in
                    func find(_ view: NSView?) -> NoteTextView? { (view as? NoteTextView) ?? view?.subviews.lazy.compactMap { find($0) }.first }
                    guard let view = find(window?.contentView), let text = view.text else { return print("no text") }
                    view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: word).location, length: count))
                    if words.contains("copied") { print(text.copied); fflush(stdout) }
                    if words.contains("mark") { text.mark() } else { text.selected() }
                }
            }
            // `drop`: the first slide deleted, as after the question.
            if words.contains("drop") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [desk] in if let note = desk.note, let shot = note.transcript.shots.first { desk.delete(shot, from: note) } }
            }
            if words.contains("list") { desk.listing = true }
            // `audio`: the card that asks for a recording; `held`: with a file over it.
            if words.contains("audio") { desk.askAudio() }
            if words.contains("adding") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [desk] in desk.askAudio(into: desk.note) } }
            // `files a,b`: with these recordings in it.
            if let files = after("files") { desk.offerAudio(files.split(separator: ",").map { URL(fileURLWithPath: String($0)) }) }
            if words.contains("held") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [desk] in desk.dropping = true } }
            if let width = after("wide").flatMap(Double.init) { desk.width = width }
            if words.contains("scrolled") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [self] in window?.contentView.map(scroll) }
            }
            // `glide`: the transcript scrolled for four seconds, a step for each frame, and how long the steps took.
            if words.contains("glide") { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in glide() } }
            report()
            // `UNDERTONE_SHOT`: the window drawn into a file by itself, for when the screen is locked. Bodies, drawn in Metal, are missing.
            if let path = ProcessInfo.processInfo.environment["UNDERTONE_SHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + (ProcessInfo.processInfo.environment["UNDERTONE_SHOT_AFTER"].flatMap(Double.init) ?? 1.6)) { [self] in
                    guard let view = window?.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: image)
                    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    print("shown: \(desk.shown?.title ?? "nothing")")
                    print("drawn")
                    fflush(stdout)
                }
            }
        }
    }

    private func glide() {
        func find(_ view: NSView?) -> NoteTextView? { (view as? NoteTextView) ?? view?.subviews.lazy.compactMap { find($0) }.first }
        guard let content = window?.contentView, let list = find(content)?.enclosingScrollView else { return print("no text") }
        var took: [Double] = [], y = list.contentView.bounds.minY
        let start = ProcessInfo.processInfo.systemUptime
        func step() {
            let now = ProcessInfo.processInfo.systemUptime
            y += 24
            list.contentView.scroll(to: NSPoint(x: 0, y: y))
            list.reflectScrolledClipView(list.contentView)
            content.layoutSubtreeIfNeeded()
            content.displayIfNeeded()
            CATransaction.flush()
            took.append((ProcessInfo.processInfo.systemUptime - now) * 1000)
            if now - start < 4 { return DispatchQueue.main.asyncAfter(deadline: .now() + max(0.001, 1.0 / 60 - took.last! / 1000)) { step() } }
            let sorted = took.sorted()
            print("glide: \(took.count) steps in 4 s, \(Int(y)) points, ms: median \(String(format: "%.1f", sorted[sorted.count / 2])), 95% \(String(format: "%.1f", sorted[sorted.count * 95 / 100])), worst \(String(format: "%.1f", sorted.last ?? 0)) at step \(took.firstIndex(of: sorted.last ?? 0) ?? 0), over 17: \(took.filter { $0 > 17 }.count)")
            fflush(stdout)
        }
        step()
    }

    /// Every list and page part of the way down, with its scroller showing.
    private func scroll(_ view: NSView) {
        if let list = view as? NSScrollView {
            list.contentView.scroll(to: NSPoint(x: 0, y: 132))
            list.reflectScrolledClipView(list.contentView)
            list.flashScrollers()
            print("scroller: \(list.scrollerStyle == .overlay ? "overlay" : "legacy"), \(Int(list.contentView.bounds.width)) of \(Int(list.bounds.width))")
            fflush(stdout)
        }
        view.subviews.forEach(scroll)
    }

    /// The window's number, and whether clicks on its row of buttons reach the page under the title bar.
    func report() {
        guard let content = window?.contentView, let frame = content.superview else { return }
        let hits = [97, content.bounds.width - 30, content.bounds.width - 70].map { x in
            frame.hitTest(NSPoint(x: x, y: frame.bounds.height - 26))?.isDescendant(of: content) == true
        }
        print("notes: \(desk.library.entries.count), deleted: \(desk.deleted.entries.count), size \(Int(content.bounds.width)) × \(Int(content.bounds.height)), window \(window?.windowNumber ?? 0), buttons reached: \(hits)")
        fflush(stdout)
    }
}

// MARK: The list and the page

struct WindowView: View {
    let desk: Desk
    let controller: Controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if desk.list {
                Sidebar(desk: desk)
                    .frame(width: desk.narrow ? nil : desk.listWidth)
                    .frame(maxWidth: desk.narrow ? .infinity : nil)
                    .transition(reduceMotion || desk.narrow ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
            if !(desk.narrow && desk.listing) { page }
        }
        // From nothing: a page taller than the smallest window goes out of it below, and does not push the row at the top away.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(Style.paper)
        .foregroundStyle(Style.ink)
        .tint(Style.light)
        .background { keys }
        .overlay(alignment: .leading) {
            if !desk.narrow { ListEdge(desk: desk).offset(x: (desk.list ? desk.listWidth : 0) - ListEdge.reach / 2).padding(.top, NotePage.bar) }
        }
        .overlay(alignment: .topLeading) { toggle }
        .overlay { if desk.seeking { SeekPanel(desk: desk, seeker: desk.seeker).transition(.opacity) } }
        .overlay {
            if desk.askingAudio || desk.dropping { AudioCard(desk: desk).transition(.focus(reduceMotion)) }
        }
        .clipped()
        .dropDestination(for: URL.self) { files, _ in
            guard desk.importing == nil, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return false }
            desk.offerAudio(files)
            return true
        } isTargeted: { on in withAnimation(Style.fade) { desk.dropping = on && desk.importing == nil } }
        .onChange(of: desk.library.entries.map(\.changed)) { desk.followFiles() }
        .onChange(of: desk.deleted.entries.map(\.url)) { desk.followFiles() }
    }

    private var page: some View {
        ZStack {
            if desk.shelf == .settings {
                SettingsPages(controller: controller, state: desk.settings, desk: desk).transition(.opacity)
            } else if let note = desk.shown {
                NotePage(note: note, desk: desk).id(ObjectIdentifier(note)).transition(.opacity)
            } else if desk.shelf == .deleted {
                DeletedPage(desk: desk).transition(.opacity)
            } else {
                Beginning(figure: desk.figure, first: desk.library.ready && desk.library.entries.isEmpty, start: desk.actions.start,
                          audio: desk.importing == nil ? { desk.askAudio() } : nil).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Style.fade, value: desk.shown.map(ObjectIdentifier.init))
        .environment(\.pictures, desk.shelf == .deleted ? Notes.deleted : Notes.folder)
    }

    /// Beside the window's own buttons, over the list and over the page alike: it never moves from under the pointer.
    private var toggle: some View {
        SymbolButton(symbol: "sidebar.left", label: desk.list ? "Hide the list" : "Show the list") { desk.toggleList() }
            .padding(.leading, 82)
            .frame(height: NotePage.bar)
    }

    /// Every other key is in the menu bar.
    private var keys: some View {
        Group {
            Button("") { desk.back() }.keyboardShortcut(.cancelAction)
            // The key every app finds with leads to the same search.
            Button("") { desk.seek() }.keyboardShortcut("f", modifiers: .command)
            if desk.shelf == .settings {
                ForEach(Array(SettingsPage.allCases.enumerated()), id: \.offset) { index, page in
                    Button("") { desk.settings.page = page }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// Between the list and the page: dragged, it makes the list wider or slimmer; two clicks bring back the usual width. A thin line
/// shows it only under the pointer.
private struct ListEdge: View {
    static let reach: CGFloat = 10
    let desk: Desk
    @State private var near = false
    @State private var dragging = false

    var body: some View {
        Grip(near: $near, dragging: $dragging, drag: desk.drag) { withAnimation(Style.slide) { desk.width = Desk.usual } }
            .frame(width: Self.reach)
            .overlay { Rectangle().fill(Style.ink.opacity(desk.list && (near || dragging) ? 0.18 : 0)).frame(width: 1).allowsHitTesting(false) }
            .animation(Style.fade, value: near || dragging)
            .allowsHitTesting(desk.list || dragging)
            .accessibilityElement()
            .accessibilityHidden(!desk.list)
            .accessibilityLabel(Text("Width of the list"))
            .accessibilityValue(Text(verbatim: "\(Int(desk.listWidth))"))
            .accessibilityAdjustableAction { desk.drag(to: desk.listWidth + ($0 == .increment ? 20 : -20)) }
    }

    /// In AppKit: the pointer keeps its shape, and the drag goes on when the list has been put away under it.
    private struct Grip: NSViewRepresentable {
        @Binding var near: Bool
        @Binding var dragging: Bool
        let drag: (Double) -> Void
        let reset: () -> Void

        func makeNSView(context: Context) -> Handle { Handle() }
        func updateNSView(_ view: Handle, context: Context) {
            view.near = { near = $0 }
            view.dragging = { dragging = $0 }
            view.drag = drag
            view.reset = reset
        }
    }

    final class Handle: NSView {
        var near: (Bool) -> Void = { _ in }
        var dragging: (Bool) -> Void = { _ in }
        var drag: (Double) -> Void = { _ in }
        var reset: () -> Void = {}
        /// Where in the handle it was taken, so that the edge does not jump to the pointer.
        private var hold: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { near(true) }
        override func mouseExited(with event: NSEvent) { near(false) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { reset(); return }
            hold = convert(event.locationInWindow, from: nil).x - bounds.midX
            dragging(true)
        }

        override func mouseDragged(with event: NSEvent) { drag(event.locationInWindow.x - hold) }
        override func mouseUp(with event: NSEvent) { dragging(false) }
    }
}

/// Nothing open: the calm sphere, and the way to begin. It lights up as the pointer comes to the button, as it does in the welcome
/// when fn goes down.
private struct Beginning: View {
    let figure: Figure
    let first: Bool
    let start: () -> Void
    /// Nil while a recording is being read.
    let audio: (() -> Void)?
    @State private var near = false

    var body: some View {
        VStack(spacing: 0) {
            // Smaller in a low window, where the words come first.
            FigureView(figure: figure, paused: !near).aspectRatio(1, contentMode: .fit).frame(minHeight: 60, maxHeight: 220)
            Text(first ? "Your first note starts here" : "Take a note")
                .font(.system(size: 28, weight: .semibold)).tracking(-0.5)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .accessibilityAddTraits(.isHeader)
            Text("Undertone writes down what you say and what plays on this Mac: a call, a lesson, a thought.")
                .font(.system(size: 14)).foregroundStyle(Style.dim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
                .padding(.top, 8)
            PrimaryButton(title: "Start Note", isDefault: false, action: start)
                .onHover { near = $0; figure.held = $0 }
                .padding(.top, 24)
            Text("or **\(Shortcuts.shared.text(.note))** in any app")
                .font(.system(size: 13)).foregroundStyle(Style.dim)
                .padding(.top, 12)
            QuietButton(title: "Note from Audio") { audio?() }.disabled(audio == nil).padding(.top, 20)
        }
        .padding(.horizontal, 32)
        .padding(.top, NotePage.bar)
        .padding(.bottom, 24)
        .onAppear { figure.level = 0 }
        .onDisappear { figure.held = false }
    }
}

/// Among the deleted notes, with none open: what happens to them.
private struct DeletedPage: View {
    let desk: Desk

    var body: some View {
        let count = desk.deleted.entries.count
        VStack(spacing: 8) {
            Text(count == 0 ? "Nothing deleted" : "Deleted notes stay here for 30 days").font(.system(size: 20, weight: .semibold)).tracking(-0.3)
            Text("Then they move to the Mac’s Trash.").font(.system(size: 14)).foregroundStyle(Style.dim)
            if count > 0 {
                QuietButton(title: "Move All to the Mac’s Trash") { desk.discard(desk.deleted.entries.map(\.url)) }.padding(.top, 16)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}

/// A symbol to click, with the light under the pointer.
struct SymbolButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var small = false
    /// The keys that do the same, told with the name.
    var key: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: small ? 11 : 14, weight: small ? .bold : .medium))
                .foregroundStyle(Style.ink.opacity(!enabled ? 0.25 : hovering ? 1 : 0.7))
                .frame(width: small ? 24 : 30, height: small ? 24 : 30)
                .background(RoundedRectangle(cornerRadius: small ? 6 : 8, style: .continuous).fill(Style.ink.opacity(hovering && enabled ? 0.13 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PillPress())
        .onHover { hovering = $0 }
        .animation(Style.fade, value: hovering)
        .help(key.map { Text(label) + Text(verbatim: "  " + $0) } ?? Text(label))
        .accessibilityLabel(Text(label))
    }
}

/// The scroller over the content, thin and only while it moves, whatever mouse is connected: a column of its own would push the
/// rows out of line with what stands above them.
struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Finder: NSView {
        private var watch: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watch { NotificationCenter.default.removeObserver(watch) }
            watch = nil
            guard window != nil else { return }
            apply()
            // A mouse plugged in changes it back.
            watch = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }

        private func apply() {
            DispatchQueue.main.async { [weak self] in self?.enclosingScrollView?.scrollerStyle = .overlay }
        }
    }
}

private struct PicturesKey: EnvironmentKey { static let defaultValue = Notes.folder }

extension EnvironmentValues {
    /// The folder the pictures of the note on the page are in.
    var pictures: URL {
        get { self[PicturesKey.self] }
        set { self[PicturesKey.self] = newValue }
    }
}
