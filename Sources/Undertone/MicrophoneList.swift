import AppKit
import SwiftUI
import UndertoneCore

/// The microphones in the owner's order, best first. A row is dragged to its place, and while it is still in the hand the light
/// that marks the one in use goes to whoever would win: what a drop does is seen before it is done. The trackpad ticks at each
/// place passed, and a microphone plugged in sends one ring out of its symbol.
struct MicrophoneList: View {
    let order: MicrophoneOrder

    private static let height: CGFloat = 56
    private static let pitch: CGFloat = 60
    private static let space = "microphones"

    /// The row in the hand: where it was and where it would drop.
    private struct Drag: Equatable {
        var uid: String
        var from: Int
        var to: Int
    }

    @State private var drag: Drag?
    /// How far the pointer has taken it: apart from `drag`, so that following the pointer is never animated.
    @State private var offset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { reduceMotion ? Style.fade : Style.slide }

    /// The list as a drop would leave it now.
    private var preview: MicrophonePriority {
        var list = order.priority
        if let drag { list.move(drag.uid, to: drag.to) }
        return list
    }

    var body: some View {
        let list = preview
        let slots = Dictionary(uniqueKeysWithValues: list.microphones.enumerated().map { ($1.uid, $0) })
        let winner = list.pick(connected: order.connected, lidClosed: order.lidClosed)?.uid
        let count = list.microphones.count

        ZStack(alignment: .top) {
            // The light on the one in use slides from row to row. The row in the hand carries its own.
            if let winner, winner != drag?.uid, let slot = slots[winner] {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Style.chosen)
                    .frame(height: Self.height)
                    .offset(y: CGFloat(slot) * Self.pitch)
                    .animation(motion, value: slot)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            ForEach(order.priority.microphones) { microphone in
                let slot = slots[microphone.uid] ?? 0
                let held = drag?.uid == microphone.uid
                MicrophoneRow(
                    microphone: microphone,
                    rank: slot + 1,
                    count: count,
                    status: list.status(of: microphone, connected: order.connected, lidClosed: order.lidClosed),
                    isNew: order.priority.new.contains(microphone.uid),
                    held: held,
                    place: { order.move(microphone.uid, to: $0) },
                    forget: { order.forget(microphone.uid) }
                )
                .frame(height: Self.height)
                .gesture(dragging(microphone.uid, count: count))
                .scaleEffect(held && !reduceMotion ? 1.02 : 1)
                .animation(motion, value: held)
                .offset(y: held ? CGFloat(drag?.from ?? 0) * Self.pitch + offset : CGFloat(slot) * Self.pitch)
                .animation(held ? nil : motion, value: slot)
                .zIndex(held ? 1 : 0)
                .transition(.opacity)
            }
        }
        .frame(height: max(0, CGFloat(count) * Self.pitch - (Self.pitch - Self.height)), alignment: .top)
        .coordinateSpace(name: Self.space)
        // One comes, one goes, one is put elsewhere.
        .animation(motion, value: order.priority.microphones.map(\.uid))
        .animation(Style.fade, value: winner)
    }

    private func dragging(_ uid: String, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard let from = drag?.from ?? order.priority.microphones.firstIndex(where: { $0.uid == uid }) else { return }
                // Past either end it gives a little, and no more.
                let start = CGFloat(from) * Self.pitch
                let y = min(max(start + value.translation.height, -12), CGFloat(count - 1) * Self.pitch + 12)
                offset = y - start
                let to = min(max(Int((y / Self.pitch).rounded()), 0), count - 1)
                if drag?.to != to {
                    if drag != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                    drag = Drag(uid: uid, from: from, to: to)
                }
                NSCursor.closedHand.set()
            }
            .onEnded { _ in
                guard let dropped = drag else { return }
                withAnimation(motion) {
                    order.move(dropped.uid, to: dropped.to)
                    drag = nil
                    offset = 0
                }
                NSCursor.openHand.set()
            }
    }
}

/// One microphone: its place, what it is, whether it can hear. The whole row is dragged; its menu and ⌥↑ ⌥↓ move it too.
private struct MicrophoneRow: View {
    let microphone: MicrophonePriority.Microphone
    let rank: Int
    let count: Int
    let status: MicrophonePriority.Status
    let isNew: Bool
    let held: Bool
    /// Puts it at an index of the list.
    let place: (Int) -> Void
    let forget: () -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool
    /// The keyboard's place is shown only to who came with the keyboard.
    @State private var ringed = false
    /// Goes up when it is connected: one ring out of its symbol.
    @State private var arrivals = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canHear: Bool { status == .inUse || status == .connected }
    private var inUse: Bool { status == .inUse }

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(rank)")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(inUse ? Style.light : Style.dim)
                .contentTransition(.numericText(value: Double(rank)))
                .animation(reduceMotion ? Style.fade : Style.slide, value: rank)
                .frame(width: 18)
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(Style.ink.opacity(canHear ? 1 : 0.38))
                .frame(width: 28, height: 28)
                .background { if !reduceMotion { ring } }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(verbatim: microphone.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(canHear ? Style.ink : Style.dim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isNew {
                        Text("New")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Style.light)
                            .padding(.horizontal, 7)
                            .frame(height: 17)
                            .background(Capsule().fill(Style.chosen))
                            .fixedSize()
                    }
                }
                Text(verbatim: words)
                    .font(.system(size: 13))
                    .foregroundStyle(inUse ? Style.light : Style.dim)
                    .lineLimit(1)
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
            .arrow()
            .opacity(hovering || ringed ? 1 : 0)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Style.ink.opacity(hovering || held ? 0.8 : 0.38))
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .frame(maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            if held {
                // In the hand it floats over the others, so it is solid and casts the one soft shadow.
                shape.fill(Style.raised)
                    .overlay { shape.fill(Style.light.opacity(inUse ? 0.17 : 0)) }
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            } else {
                shape.fill(Style.ink.opacity(hovering && !inUse ? 0.06 : 0))
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Style.light, lineWidth: ringed ? 2 : 0) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .hand(closed: held)
        .animation(Style.fade, value: hovering)
        .animation(Style.fade, value: status)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard press.modifiers.contains(.option) else { return .ignored }
            place(rank - 1 + (press.key == .upArrow ? -1 : 1))
            return .handled
        }
        .onChange(of: focused) { _, now in ringed = now && NSApp.currentEvent?.type == .keyDown }
        .onChange(of: status == .notConnected) { _, gone in if !gone { arrivals += 1 } }
        .onAppear { if isNew { arrivals += 1 } }
        .contextMenu { actions }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(rank). \(microphone.name)"))
        .accessibilityValue(Text(verbatim: words))
        .accessibilityActions { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Move to Top") { place(0) }.disabled(rank == 1)
        Button("Move Up") { place(rank - 2) }.disabled(rank == 1)
        Button("Move Down") { place(rank) }.disabled(rank == count)
        if status == .notConnected {
            Divider()
            Button("Forget This Microphone", role: .destructive, action: forget)
        }
    }

    /// A sound going out, once.
    private var ring: some View {
        Circle()
            .strokeBorder(Style.light, lineWidth: 1.5)
            .keyframeAnimator(initialValue: Ring(), trigger: arrivals) { circle, ring in
                circle.scaleEffect(ring.scale).opacity(ring.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.7)
                    CubicKeyframe(1.9, duration: 0.8)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0.9)
                    CubicKeyframe(0, duration: 0.8)
                }
            }
    }

    private struct Ring {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }

    private var symbol: String {
        switch microphone.kind {
        case .builtIn: "laptopcomputer"
        case .iPhone: "iphone"
        case .bluetooth: microphone.name.contains("AirPods") ? "airpods" : "headphones"
        case .virtual: "app.dashed"
        case .usb, .other: "mic.fill"
        }
    }

    private var words: String {
        switch status {
        case .inUse: String(localized: "In use")
        case .connected: String(localized: "Connected")
        case .notConnected: String(localized: "Not connected")
        case .lidClosed: String(localized: "Hears nothing with the lid closed")
        case .virtual: String(localized: "Virtual, skipped until you move it")
        }
    }
}

private extension View {
    /// The hand that says this can be dragged, from the moment the pointer is over it. Set by hand, SwiftUI puts the arrow back before
    /// the click: from macOS 15 it is told which one to show.
    @ViewBuilder func hand(closed: Bool) -> some View {
        if #available(macOS 15, *) {
            pointerStyle(closed ? .grabActive : .grabIdle)
        } else {
            onContinuousHover { phase in
                switch phase {
                case .active: (closed ? NSCursor.closedHand : NSCursor.openHand).set()
                case .ended: NSCursor.arrow.set()
                }
            }
        }
    }

    /// Over a button in a row that is dragged.
    @ViewBuilder func arrow() -> some View {
        if #available(macOS 15, *) { pointerStyle(.default) } else { self }
    }
}
