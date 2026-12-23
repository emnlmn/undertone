import SwiftUI
import UndertoneCore

/// The shortcuts, each with its keys drawn as keys. They are the real ones: pressed on the keyboard, they go down here too. A click
/// on a row lights it and the next keys pressed become its own, shown while they are still held; one that cannot be used shakes
/// its head and says why, and the row goes on listening.
struct ShortcutList: View {
    let shortcuts: Shortcuts

    private static let height: CGFloat = 64
    private static let pitch: CGFloat = 68
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let actions = Shortcuts.Action.allCases
        let motion = reduceMotion ? Style.fade : Style.slide
        ZStack(alignment: .top) {
            // The light on the one that listens slides from row to row.
            if let slot = shortcuts.listening.flatMap({ actions.firstIndex(of: $0) }) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Style.chosen)
                    .frame(height: Self.height)
                    .offset(y: CGFloat(slot) * Self.pitch)
                    .animation(motion, value: slot)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Self.pitch - Self.height) {
                ForEach(actions, id: \.self) { action in
                    ShortcutRow(action: action, shortcuts: shortcuts).frame(height: Self.height)
                }
            }
        }
        .animation(Style.fade, value: shortcuts.listening)
    }
}

private struct ShortcutRow: View {
    let action: Shortcuts.Action
    let shortcuts: Shortcuts

    @State private var hovering = false
    @FocusState private var focused: Bool
    /// The keyboard's place is shown only to who came with the keyboard.
    @State private var ringed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var listening: Bool { shortcuts.listening == action }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: Shortcuts.name(action)).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(verbatim: words)
                    .font(.system(size: 13))
                    .foregroundStyle(listening ? Style.light : Style.dim)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            Menu { actions } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Style.light)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(Steady())
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity((hovering || ringed) && !listening ? 1 : 0)
            .allowsHitTesting(!listening)
            keys
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Style.ink.opacity(hovering && !listening ? 0.06 : 0))
        }
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Style.light, lineWidth: ringed && !listening ? 2 : 0) }
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .onHover { hovering = $0 }
        .animation(Style.fade, value: hovering)
        .animation(Style.fade, value: words)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return], phases: .down) { _ in toggle(); return .handled }
        .onChange(of: focused) { _, now in ringed = now && NSApp.currentEvent?.type == .keyDown }
        .contextMenu { actions }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: "\(Shortcuts.name(action)), \(shortcuts.text(action))"))
        .accessibilityValue(Text(verbatim: words))
        .accessibilityAction { toggle() }
        .accessibilityActions { actions }
    }

    private func toggle() {
        if listening { shortcuts.cancel() } else { shortcuts.listen(for: action) }
    }

    @ViewBuilder private var actions: some View {
        Button("Change Shortcut") { shortcuts.listen(for: action) }
        Button("Back to \(KeyName.caps(action.standard).joined())") { shortcuts.reset(action) }
            .disabled(shortcuts.book.isStandard(action))
    }

    /// The keys it has; while it listens, the ones held, or the place where they will be.
    private var keys: some View {
        let waiting = listening && shortcuts.held.isEmpty
        let caps = listening && !waiting ? shortcuts.held : KeyName.caps(shortcuts[action])
        let (still, shakes) = (reduceMotion, !reduceMotion && listening)
        let down = listening ? !waiting && shortcuts.refusal == nil : shortcuts.pressed == action
        return HStack(spacing: 5) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                KeyCap(text: cap, down: down, empty: waiting, onLight: listening)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .fixedSize()
        .animation(reduceMotion ? Style.fade : Style.slide, value: caps)
        .animation(Style.fade, value: waiting)
        // No: a shake of the head.
        .keyframeAnimator(initialValue: CGFloat(0), trigger: shortcuts.refusals) { view, x in
            view.offset(x: shakes ? x : 0)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-6, duration: 0.06)
                CubicKeyframe(5, duration: 0.08)
                CubicKeyframe(-3, duration: 0.08)
                CubicKeyframe(0, duration: 0.1)
            }
        }
        // Taken: the keys land.
        .keyframeAnimator(initialValue: CGFloat(1), trigger: shortcuts.landings[action, default: 0]) { view, scale in
            view.scaleEffect(still ? 1 : scale)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(0.9, duration: 0.08)
                SpringKeyframe(1, duration: 0.4, spring: Spring(response: 0.26, dampingRatio: 0.5))
            }
        }
    }

    private var symbol: String {
        switch action {
        case .dictate: "mic.fill"
        case .note: "record.circle"
        case .paste: "doc.on.clipboard"
        case .name: "person.wave.2.fill"
        }
    }

    private var words: String {
        if listening {
            if let refusal = shortcuts.refusal { return refusal }
            return action == .dictate
                ? String(localized: "Press fn, a right ⌘ ⌥ ⌃, an F key or a combination. Esc to cancel.")
                : String(localized: "Press a combination or an F key. Esc to cancel.")
        }
        if shortcuts.blocked.contains(action) { return String(localized: "Not working: another app uses it. Choose another.") }
        return switch action {
        case .dictate: String(localized: "Hold to speak, or press twice to go hands-free.")
        case .note: String(localized: "Starts and ends the notes of a call.")
        case .paste: String(localized: "Pastes the text of your last dictation again.")
        case .name: String(localized: "Moves to the name field when Undertone asks who spoke.")
        }
    }
}

/// A key, flat: a face on its own thickness. Pressed, the face goes down onto it and lights up. Empty, it waits for one.
private struct KeyCap: View {
    let text: String
    let down: Bool
    let empty: Bool
    /// On the row that is lit: a step lighter, to stand out from it.
    let onLight: Bool
    @State private var breath = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let travel: CGFloat = 3
    private static let face = Style.tone(NSColor(white: 0.2, alpha: 1), .white)
    private static let side = Style.tone(NSColor(white: 0.12, alpha: 1), NSColor(srgbRed: 0.8, green: 0.785, blue: 0.75, alpha: 1))
    private static let lit = Style.tone(NSColor(white: 0.32, alpha: 1), .white)
    private static let litSide = Style.tone(NSColor(white: 0.24, alpha: 1), NSColor(srgbRed: 0.7, green: 0.68, blue: 0.63, alpha: 1))

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Text(verbatim: text)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(down ? Style.inverse : Style.ink)
            .opacity(empty ? 0 : 1)
            .padding(.horizontal, 10)
            .frame(minWidth: 34, minHeight: 32)
            .background { shape.fill(down ? Style.light : onLight ? Self.lit : Self.face).opacity(empty ? 0 : 1) }
            .offset(y: down ? Self.travel : 0)
            .padding(.bottom, Self.travel)
            .background(alignment: .bottom) {
                shape.fill(down ? Style.light.opacity(0.5) : onLight ? Self.litSide : Self.side).frame(height: 32).opacity(empty ? 0 : 1)
            }
            .overlay {
                if empty {
                    shape.strokeBorder(Style.light, lineWidth: 1.5)
                        .opacity(breath ? 0.25 : 0.8)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { breath = true }
                        }
                        .onDisappear { breath = false }
                }
            }
            .animation(reduceMotion ? Style.fade : .spring(response: 0.16, dampingFraction: 0.7), value: down)
    }
}
