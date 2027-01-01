import XCTest
@testable import MCRAWCore

final class PosterRefreshTests: XCTestCase {
    func testOnlyClipsThatHadAPosterAreMadeAgainAndOnlyOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("posters-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for id in [1, 2] { try Data([1]).write(to: dir.appendingPathComponent("\(id).jpg")) }

        var first = PosterRefresh(posters: dir, candidates: [1, 2, 3])
        XCTAssertEqual(first.pending, [1, 2])
        first.done(1)

        // A poster made since then is already right.
        try Data([1]).write(to: dir.appendingPathComponent("3.jpg"))
        var later = PosterRefresh(posters: dir, candidates: [1, 2, 3])
        XCTAssertEqual(later.pending, [2])
        later.done(2)
        XCTAssertTrue(PosterRefresh(posters: dir, candidates: [1, 2, 3]).pending.isEmpty)
    }
}
