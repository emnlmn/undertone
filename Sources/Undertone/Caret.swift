import AppKit
import ApplicationServices

/// Where the text being dictated into is, through Accessibility: the caret of the field in focus, in AppKit's screen coordinates
/// (origin at the bottom left of the main screen). Nil when the app does not say (a terminal, a canvas, a game): the line at the
/// caret then does not show, and the island alone says Undertone is listening.
///
/// Asked off the main thread, with a short timeout: an app that hangs must not hang Undertone with it.
enum Caret {
    struct Spot: Equatable {
        /// The caret, or the start of the line it is on: as tall as the line, perhaps zero wide.
        var rect: CGRect
        /// The element it belongs to, by its hash: a new one is a new field, and the line waits again before it shows.
        var field: Int
    }

    /// The tallest field whose own frame stands in for a caret that cannot be found: a search box, a one-line text field. A taller one
    /// is a page or an editor, where its corner would be nowhere near the words.
    private static let fieldFallbackHeight: CGFloat = 64

    nonisolated(unsafe) private static var opened: Set<pid_t> = []

    static func locate() -> Spot? {
        wakeChromium()
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        guard let focused: AXUIElement = value(system, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, 0.08)
        let field = Int(CFHash(focused))

        if let range: CFRange = rangeValue(focused, kAXSelectedTextRangeAttribute) {
            // The caret itself first; many apps answer a zero-length range with nothing or an empty rect, so then the character
            // before it, whose right edge is the caret.
            if let rect = bounds(focused, CFRange(location: range.location, length: max(range.length, 0))), rect.height > 1 {
                return Spot(rect: rect, field: field)
            }
            if range.location > 0, let rect = bounds(focused, CFRange(location: range.location - 1, length: 1)), rect.height > 1 {
                return Spot(rect: CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height), field: field)
            }
        }
        // No caret to ask for: a small field's own frame, its start.
        if let frame = frame(focused), frame.height <= fieldFallbackHeight, frame.width > 0 {
            return Spot(rect: CGRect(x: frame.minX + 6, y: frame.minY, width: 0, height: frame.height), field: field)
        }
        return nil
    }

    /// Chrome and Electron apps build their accessibility tree only when asked to, once per app. AXManualAccessibility asks without
    /// the side effects of AXEnhancedUserInterface (which slows window animations).
    private static func wakeChromium() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        guard !opened.contains(pid) else { return }
        opened.insert(pid)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    // MARK: Accessibility, typed

    private static func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success, let raw else { return nil }
        return raw as? T
    }

    private static func rangeValue(_ element: AXUIElement, _ attribute: String) -> CFRange? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success, let raw,
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(raw as! AXValue, .cfRange, &range) ? range : nil
    }

    private static func bounds(_ element: AXUIElement, _ range: CFRange) -> CGRect? {
        var range = range
        guard let argument = AXValueCreate(.cfRange, &range) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element, kAXBoundsForRangeParameterizedAttribute as CFString, argument, &raw
        ) == .success, let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(raw as! AXValue, .cgRect, &rect) else { return nil }
        return appKit(rect)
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        var rawOrigin: CFTypeRef?, rawSize: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &rawOrigin) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &rawSize) == .success,
              let rawOrigin, let rawSize else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(rawOrigin as! AXValue, .cgPoint, &origin),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return nil }
        return appKit(CGRect(origin: origin, size: size))
    }

    /// Accessibility counts from the top left of the main screen, downwards; AppKit from its bottom left, upwards. A rect at the
    /// origin, or on no screen, is an app that answered without knowing.
    private static func appKit(_ rect: CGRect) -> CGRect? {
        guard rect.origin != .zero || rect.width > 0, let main = NSScreen.screens.first else { return nil }
        let flipped = CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        guard NSScreen.screens.contains(where: { $0.frame.intersects(flipped.insetBy(dx: -1, dy: -1)) }) else { return nil }
        return flipped
    }
}
