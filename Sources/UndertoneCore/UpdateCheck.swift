import Foundation

/// A semantic version: "v0.2.0", "0.2", "0.3.0-beta.1". A pre-release sorts below its release.
public struct SemanticVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let numbers: [Int]
    public let prerelease: [String]

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let plus = s.firstIndex(of: "+") { s = String(s[..<plus]) }
        var core = s
        var pre: [String] = []
        if let dash = s.firstIndex(of: "-") {
            core = String(s[..<dash])
            pre = s[s.index(after: dash)...].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4, !parts.contains(nil) else { return nil }
        numbers = parts.map { $0! }
        prerelease = pre
    }

    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    public static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        if a.prerelease.isEmpty != b.prerelease.isEmpty { return !a.prerelease.isEmpty }
        for (p, q) in zip(a.prerelease, b.prerelease) where p != q {
            switch (Int(p), Int(q)) {
            case let (i?, j?): return i < j
            case (_?, nil): return true
            case (nil, _?): return false
            default: return p < q
            }
        }
        return a.prerelease.count < b.prerelease.count
    }

    public static func == (a: SemanticVersion, b: SemanticVersion) -> Bool { !(a < b) && !(b < a) }
}

/// The part of GitHub's "latest release" JSON that matters.
public struct ReleaseInfo: Decodable, Equatable, Sendable {
    public let tagName: String
    public let htmlURL: URL?
    public let draft: Bool
    public let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", htmlURL = "html_url", draft, prerelease
    }

    public init(tagName: String, htmlURL: URL?, draft: Bool = false, prerelease: Bool = false) {
        self.tagName = tagName; self.htmlURL = htmlURL; self.draft = draft; self.prerelease = prerelease
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        htmlURL = (try? c.decodeIfPresent(String.self, forKey: .htmlURL)).flatMap { $0 }.flatMap(URL.init(string:))
        draft = (try? c.decodeIfPresent(Bool.self, forKey: .draft)) ?? false
        prerelease = (try? c.decodeIfPresent(Bool.self, forKey: .prerelease)) ?? false
    }

    public static func decode(_ data: Data) -> ReleaseInfo? {
        try? JSONDecoder().decode(ReleaseInfo.self, from: data)
    }
}

public enum UpdateCheck {
    public static let fallbackURL = URL(string: "https://github.com/emnlmn/undertone/releases/latest")!

    /// The release to offer: only a published, stable one, strictly newer than the running version.
    public static func newerRelease(_ release: ReleaseInfo, than current: String) -> (version: String, url: URL)? {
        guard !release.draft, !release.prerelease,
              let latest = SemanticVersion(release.tagName), let now = SemanticVersion(current),
              latest > now else { return nil }
        return (latest.description, release.htmlURL ?? fallbackURL)
    }
}
