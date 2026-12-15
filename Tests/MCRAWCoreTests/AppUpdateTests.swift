import XCTest
@testable import MCRAWCore

/// The app update check reads the repository's own releases. It must prefer a disk image, ignore drafts, and
/// never claim an update for the version already running.
final class AppUpdateTests: XCTestCase {
    private let apiJSON = """
    [
      {"tag_name":"v0.2.0","name":"MCVault 0.2.0","draft":true,"html_url":"https://example.invalid/draft",
       "assets":[{"name":"MCVault-0.2.0.dmg","browser_download_url":"https://example.invalid/draft.dmg"}]},
      {"tag_name":"v0.1.1","name":"MCVault 0.1.1","draft":false,"html_url":"https://example.invalid/011",
       "assets":[{"name":"MCVault-0.1.1.dmg","browser_download_url":"https://example.invalid/011.dmg"}]}
    ]
    """

    func testTheNewestPublishedReleaseWithADiskImageIsChosen() throws {
        let release = try XCTUnwrap(AppUpdate.pickRelease(fromAPIJSON: apiJSON))
        XCTAssertEqual(release.version, "0.1.1", "a draft must not be offered")
        XCTAssertEqual(release.download?.absoluteString, "https://example.invalid/011.dmg")
        XCTAssertEqual(release.page.absoluteString, "https://example.invalid/011")
    }

    func testNoReleasesMeansNoUpdate() {
        XCTAssertNil(AppUpdate.pickRelease(fromAPIJSON: "[]"))
        XCTAssertNil(AppUpdate.pickRelease(fromAPIJSON: "not json at all"))
    }

    func testAnUpdateIsOnlyOfferedWhenItIsNewer() throws {
        let release = try XCTUnwrap(AppUpdate.pickRelease(fromAPIJSON: apiJSON))
        XCTAssertTrue(AppUpdate.isNewerAvailable(release, than: "0.1.0"))
        XCTAssertFalse(AppUpdate.isNewerAvailable(release, than: "0.1.1"))
        XCTAssertFalse(AppUpdate.isNewerAvailable(release, than: "0.2"), "a newer build must not be nagged")
        XCTAssertFalse(AppUpdate.isNewerAvailable(release, than: nil), "no version to compare means no claim")
    }

    /// The app is left open for days: an answer goes stale, and a failed check is retried sooner.
    func testChecksAgainWhileTheAppStaysOpen() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        func due(_ after: TimeInterval, ok: Bool) -> Bool {
            AppUpdate.isCheckDue(lastAttempt: t, succeeded: ok, now: t.addingTimeInterval(after))
        }
        XCTAssertTrue(AppUpdate.isCheckDue(lastAttempt: nil, succeeded: false, now: t), "never asked")
        XCTAssertFalse(due(3600, ok: true))
        XCTAssertTrue(due(AppUpdate.checkInterval, ok: true))
        XCTAssertFalse(due(60, ok: false))
        XCTAssertTrue(due(AppUpdate.retryInterval, ok: false))
        XCTAssertTrue(due(-3600, ok: true), "the clock was set back")
    }
}
