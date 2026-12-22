import Foundation

/// What the dictation key means (fn, or the one chosen in Settings), from its presses and releases. Pure: time comes in with each event.
///
/// - Hold it: dictation runs while it is held and is finished on release.
/// - Double-tap it: hands-free; dictation runs until it is pressed again.
/// - A click on the pill: hands-free, finished by another click or by the key.
/// - A single short tap, another key while it is held (used as a modifier), or Escape: the dictation is dropped.
///
/// Recording starts on the first press, so the first word is never lost while the gesture is still being read.
public struct HoldGesture: Sendable {
    public enum Event: Sendable, Equatable {
        case press(TimeInterval)
        case release(TimeInterval)
        /// Any other key or modifier while the gesture is open.
        case otherKey
        case escape
        /// A click on the pill's microphone or stop button.
        case click
        /// The clock, so that a lone tap expires.
        case tick(TimeInterval)
    }

    public enum Action: Sendable, Equatable {
        case start
        case finish
        case cancel
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case holding(since: TimeInterval)
        /// A press shorter than `minHold`: recording goes on while a second tap may still come.
        case tapped(at: TimeInterval)
        case handsFree
        /// The key was pressed to end hands-free; its release does nothing.
        case releasing
    }

    public var minHold: TimeInterval
    public var doubleTapWindow: TimeInterval
    public private(set) var phase: Phase = .idle

    public init(minHold: TimeInterval = 0.3, doubleTapWindow: TimeInterval = 0.4) {
        self.minHold = minHold
        self.doubleTapWindow = doubleTapWindow
    }

    /// Whether a dictation is open (recording).
    public var isOpen: Bool {
        switch phase {
        case .idle, .releasing: false
        case .holding, .tapped, .handsFree: true
        }
    }

    /// Back to idle with no action: the dictation could not start.
    public mutating func reset() {
        phase = .idle
    }

    public mutating func handle(_ event: Event) -> [Action] {
        switch (phase, event) {
        case (.idle, .click):
            phase = .handsFree
            return [.start]
        case (.handsFree, .click):
            phase = .idle
            return [.finish]

        case (.idle, .press(let t)):
            phase = .holding(since: t)
            return [.start]

        case (.holding(let since), .release(let t)):
            if t - since >= minHold {
                phase = .idle
                return [.finish]
            }
            phase = .tapped(at: t)
            return []
        case (.holding, .otherKey), (.holding, .escape):
            phase = .idle
            return [.cancel]

        case (.tapped(let at), .press(let t)):
            if t - at <= doubleTapWindow {
                phase = .handsFree
                return []
            }
            // The tap had expired without a tick: drop it and begin again.
            phase = .holding(since: t)
            return [.cancel, .start]
        case (.tapped(let at), .tick(let t)) where t - at > doubleTapWindow:
            phase = .idle
            return [.cancel]
        case (.tapped, .otherKey), (.tapped, .escape):
            phase = .idle
            return [.cancel]

        case (.handsFree, .press):
            phase = .releasing
            return [.finish]
        case (.handsFree, .escape):
            phase = .idle
            return [.cancel]

        case (.releasing, .release):
            phase = .idle
            return []

        default:
            return []
        }
    }
}
