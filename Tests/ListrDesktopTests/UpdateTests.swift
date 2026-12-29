import Foundation
import Testing
@testable import ListrDesktop

@Suite("Updates")
struct UpdateTests {
    private func release(_ tag: String, asset: String = "Verso.zip", scheme: String = "https") -> Data {
        Data("""
        {"tag_name": "\(tag)", "body": "Notes\\n", "assets": [{"name": "\(asset)", "browser_download_url": "\(scheme)://example.com/\(asset)"}]}
        """.utf8)
    }

    @Test("versions compare by number, not by letter")
    func versions() throws {
        func version(_ text: String) throws -> AppVersion { try #require(AppVersion(text)) }
        #expect(try version("v1.10.0") > version("1.9"))
        #expect(try version("1.1") == version("v1.1.0"))
        #expect(try version("1.1.1") > version("1.1"))
        #expect(AppVersion("nightly") == nil && AppVersion("") == nil && AppVersion("1..2") == nil)
    }

    @Test("only a newer release is offered")
    func newer() throws {
        let current = try #require(AppVersion("1.1.0"))
        #expect(try AppUpdate(release: release("v1.1.0"), newerThan: current) == nil)
        #expect(try AppUpdate(release: release("v1.0.9"), newerThan: current) == nil)
        let update = try #require(try AppUpdate(release: release("v1.2.0"), newerThan: current))
        #expect(update.version.description == "1.2.0" && update.notes == "Notes")
    }

    @Test("a release without the app, or not over https, is refused")
    func refused() throws {
        let current = try #require(AppVersion("1.0"))
        #expect(throws: UpdateError.unreadable) { try AppUpdate(release: release("v2.0", asset: "Source.zip"), newerThan: current) }
        #expect(throws: UpdateError.unreadable) { try AppUpdate(release: release("v2.0", scheme: "http"), newerThan: current) }
    }
}
