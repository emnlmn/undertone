import Foundation
import Testing
@testable import UndertoneCore

@Suite struct UpdateCheckTests {
    private func v(_ s: String) -> SemanticVersion { SemanticVersion(s)! }

    @Test func parsesForms() {
        #expect(v("v0.2.0") == v("0.2.0"))
        #expect(v("0.2") == v("0.2.0"))
        #expect(SemanticVersion("banana") == nil)
        #expect(SemanticVersion("") == nil)
        #expect(v("v0.3.0").description == "0.3.0")
    }

    @Test func compares() {
        #expect(v("0.10.0") > v("0.9.1"))
        #expect(v("0.3.0-beta.1") < v("0.3.0"))
        #expect(v("0.3.0-beta.2") > v("0.3.0-beta.1"))
        #expect(v("0.3.0-beta.10") > v("0.3.0-beta.2"))
        #expect(v("0.3.0") > v("0.2.9"))
    }

    @Test func decodes() throws {
        let json = #"{"tag_name":"v0.3.0","html_url":"https://github.com/emnlmn/undertone/releases/tag/v0.3.0","draft":false,"prerelease":false,"id":1}"#
        let r = try #require(ReleaseInfo.decode(Data(json.utf8)))
        #expect(r.tagName == "v0.3.0")
        #expect(r.htmlURL?.lastPathComponent == "v0.3.0")
        #expect(ReleaseInfo.decode(Data("{}".utf8)) == nil)
    }

    @Test func decidesNewer() {
        let url = URL(string: "https://example.com/r")!
        #expect(UpdateCheck.newerRelease(.init(tagName: "v0.3.0", htmlURL: url), than: "0.2.0")?.version == "0.3.0")
        #expect(UpdateCheck.newerRelease(.init(tagName: "v0.2.0", htmlURL: url), than: "0.2.0") == nil)
        #expect(UpdateCheck.newerRelease(.init(tagName: "v0.3.0", htmlURL: url, prerelease: true), than: "0.2.0") == nil)
        #expect(UpdateCheck.newerRelease(.init(tagName: "v0.3.0", htmlURL: url, draft: true), than: "0.2.0") == nil)
        #expect(UpdateCheck.newerRelease(.init(tagName: "v0.3.0", htmlURL: nil), than: "0.2.0")?.url == UpdateCheck.fallbackURL)
        #expect(UpdateCheck.newerRelease(.init(tagName: "junk", htmlURL: nil), than: "0.2.0") == nil)
    }
}
