import Foundation

/// The apps a call is made in, by bundle identifier. A browser counts (Meet, Teams on the web, Whereby…): its microphone is taken
/// by a helper process whose identifier begins with the browser's. A browser's microphone is not always a call (a site that
/// dictates, a recorder), so a browser is told apart: it is offered only once its microphone has stayed on, and said as it is.
public enum CallApps {
    public struct App: Sendable, Equatable {
        public var name: String
        /// The app's own identifier, for its icon: the browser's for a helper, Safari's for WebKit's GPU process.
        public var bundleID: String
        public var isBrowser: Bool

        public init(name: String, bundleID: String, isBrowser: Bool) {
            self.name = name
            self.bundleID = bundleID
            self.isBrowser = isBrowser
        }
    }

    static let known: [(prefix: String, name: String, browser: Bool)] = [
        ("us.zoom.xos", "Zoom", false),
        ("com.microsoft.teams", "Teams", false),
        ("com.microsoft.teams2", "Teams", false),
        ("com.apple.FaceTime", "FaceTime", false),
        ("com.cisco.webexmeetingsapp", "Webex", false),
        ("Cisco-Systems.Spark", "Webex", false),
        ("com.tinyspeck.slackmacgap", "Slack", false),
        ("com.hnc.Discord", "Discord", false),
        ("net.whatsapp.WhatsApp", "WhatsApp", false),
        ("desktop.WhatsApp", "WhatsApp", false),
        ("com.skype.skype", "Skype", false),
        ("ru.keepcoder.Telegram", "Telegram", false),
        ("com.google.Chrome", "Chrome", true),
        ("com.apple.Safari", "Safari", true),
        ("com.apple.WebKit.GPU", "Safari", true),
        ("company.thebrowser.Browser", "Arc", true),
        ("org.mozilla.firefox", "Firefox", true),
        ("com.microsoft.edgemac", "Edge", true),
        ("com.brave.Browser", "Brave", true),
    ]

    /// The browsers a call is seen in, Meet's, by bundle identifier: notes started by themselves in Meet are so in each.
    public static var browsers: Set<String> {
        Set(known.filter { $0.browser && $0.prefix != "com.apple.WebKit.GPU" }.map(\.prefix))
    }

    /// How long a browser's microphone stays on before it is taken for a call.
    public static let browserHold: TimeInterval = 8

    /// The app's name when `bundleID` is one a call is made in.
    public static func match(_ bundleID: String) -> String? {
        app(for: bundleID)?.name
    }

    public static func app(for bundleID: String) -> App? {
        guard let entry = known.first(where: { bundleID == $0.prefix || bundleID.hasPrefix($0.prefix + ".") }) else { return nil }
        let own = entry.prefix == "com.apple.WebKit.GPU" ? "com.apple.Safari" : entry.prefix
        return App(name: entry.name, bundleID: own, isBrowser: entry.browser)
    }

    /// Whether a browser window's title is a call in progress. Google Meet names the tab of a call "Meet – abc-defg-hij" (or with
    /// the meeting's name), and its home page and the preview before joining "Google Meet": the title tells them apart at once.
    public static func isCall(windowTitle title: String) -> Bool {
        title.hasPrefix("Meet – ") || title.hasPrefix("Meet - ")
    }

    /// The call's name: the app's, or Meet for a browser seen on a Meet call (`sure`).
    public static func callName(_ app: App, sure: Bool) -> String {
        app.isBrowser && sure ? "Meet" : app.name
    }

    /// What the offer says: a call when it surely is one; for a browser's microphone alone, only what is known.
    public static func offerTitle(_ app: App, sure: Bool) -> String {
        app.isBrowser && !sure ? "Mic on in \(app.name)" : "Call on \(callName(app, sure: sure))"
    }

    /// The offer's second line: the question, and for a browser's microphone alone the doubt it cannot settle.
    public static func offerLine(_ app: App, sure: Bool) -> String {
        app.isBrowser && !sure ? "In a call? Take notes on this Mac." : "Take notes of it on this Mac?"
    }
}
