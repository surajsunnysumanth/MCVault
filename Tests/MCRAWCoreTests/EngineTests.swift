import XCTest
@testable import MCRAWCore

/// The engine installer decides what a newcomer will actually run, so its parsing is pinned against the
/// shapes upstream really publishes: a `*-beta-macos-universal.pkg` asset and a GNU-style `SHA256SUMS`.
final class EngineTests: XCTestCase {
    /// Trimmed from `api.github.com/repos/nate808-gh/mcraw4vulkan/releases?per_page=10`.
    private let apiJSON = """
    [
      {"tag_name":"v0.9.7","name":"mcraw4vulkan v0.9.7 Beta","draft":false,"prerelease":false,
       "html_url":"https://github.com/nate808-gh/mcraw4vulkan/releases/tag/v0.9.7",
       "assets":[
         {"name":"mcraw4vulkan-0.9.7-1-x86_64.pkg.tar.zst","browser_download_url":"https://example.invalid/a.zst"},
         {"name":"mcraw4vulkan-0.9.7-beta-macos-universal.pkg","browser_download_url":"https://example.invalid/m.pkg"},
         {"name":"mcraw4vulkan_0.9.7-1_amd64.deb","browser_download_url":"https://example.invalid/a.deb"},
         {"name":"SHA256SUMS","browser_download_url":"https://example.invalid/SHA256SUMS"}
       ]},
      {"tag_name":"v0.9.6","name":"mcraw4vulkan v0.9.6 Beta","draft":false,"prerelease":false,
       "html_url":"https://github.com/nate808-gh/mcraw4vulkan/releases/tag/v0.9.6",
       "assets":[{"name":"mcraw4vulkan-0.9.6-beta-macos-universal.pkg","browser_download_url":"https://example.invalid/old.pkg"}]}
    ]
    """

    func testTheNewestReleaseWithAMacOSPackageIsChosen() throws {
        let release = try XCTUnwrap(Engine.pickRelease(fromAPIJSON: apiJSON))
        XCTAssertEqual(release.version, "0.9.7")
        XCTAssertEqual(release.pkg.absoluteString, "https://example.invalid/m.pkg")
        XCTAssertEqual(release.checksums?.absoluteString, "https://example.invalid/SHA256SUMS")
        XCTAssertEqual(release.title, "mcraw4vulkan v0.9.7 Beta")
    }

    func testAReleaseWithoutAMacOSBuildIsSkipped() throws {
        let json = """
        [{"tag_name":"v9.9.9","draft":false,"assets":[{"name":"thing-win64.msi","browser_download_url":"https://example.invalid/w.msi"}]}]
        """
        XCTAssertNil(Engine.pickRelease(fromAPIJSON: json), "a Windows-only release must not stop the search")
    }

    func testDraftsAreIgnored() throws {
        let json = """
        [{"tag_name":"v9.9.9","draft":true,"assets":[{"name":"x-beta-macos-universal.pkg","browser_download_url":"https://example.invalid/x.pkg"}]}]
        """
        XCTAssertNil(Engine.pickRelease(fromAPIJSON: json))
    }

    /// The real file is `<hash>  <name>`; some tools write `*<name>` for binary mode.
    func testChecksumsAreReadFromTheGnuFormat() {
        let sums = """
        d3b0d0b0  mcraw4vulkan-0.9.7-beta-macos-universal.pkg
        ABCDEF12 *mcraw4vulkan-0.9.7-win64.msi
        """
        XCTAssertEqual(Engine.checksum(for: "mcraw4vulkan-0.9.7-beta-macos-universal.pkg", in: sums),
                       "d3b0d0b0")
        XCTAssertEqual(Engine.checksum(for: "mcraw4vulkan-0.9.7-win64.msi", in: sums), "abcdef12")
        XCTAssertNil(Engine.checksum(for: "something-else.pkg", in: sums))
    }

    func testVersionOrderingTreatsMissingComponentsAsZero() {
        XCTAssertTrue(Engine.isNewer("0.9.7", than: "0.9.6"))
        XCTAssertFalse(Engine.isNewer("0.9.6", than: "0.9.7"))
        XCTAssertFalse(Engine.isNewer("0.9.6", than: "0.9.6"))
        XCTAssertFalse(Engine.isNewer("0.9", than: "0.9.0"))
        XCTAssertTrue(Engine.isNewer("0.10", than: "0.9.9"), "10 is after 9, not before it as strings would sort")
        XCTAssertEqual(Engine.compare("1.0", "1.0.0"), 0)
    }

    func testOurDecoderSortsBetweenTheOfficialVersions() {
        XCTAssertTrue(Engine.isNewer("0.9.8-mcvault.1", than: "0.9.8"))
        XCTAssertTrue(Engine.isNewer("0.9.9", than: "0.9.8-mcvault.1"))
    }

    func testAnUpdateIsNeverOfferedOverTheDecoderInsideTheApp() {
        XCTAssertFalse(Engine.offersUpdate(to: "0.9.9", over: "0.9.8-mcvault.1", from: .bundled))
        XCTAssertTrue(Engine.offersUpdate(to: "0.9.9", over: "0.9.8", from: .managed))
        XCTAssertFalse(Engine.offersUpdate(to: "0.9.8", over: "0.9.8", from: .managed))
        XCTAssertTrue(Engine.offersUpdate(to: "0.9.8", over: nil, from: nil))
        XCTAssertFalse(Engine.offersUpdate(to: nil, over: nil, from: nil))
    }
}
