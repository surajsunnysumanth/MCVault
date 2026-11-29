import XCTest
@testable import MCRAWCore

final class CurationTests: XCTestCase {
    // MARK: TagList

    func testMembershipIsWholeTokenNotSubstring() {
        // The bug this guards: a naive substring test makes the tag "ab" match a clip tagged "a,b".
        XCTAssertTrue(TagList.contains("a,b", tag: "a"))
        XCTAssertTrue(TagList.contains("a,b", tag: "b"))
        XCTAssertFalse(TagList.contains("a,b", tag: "ab"))
        XCTAssertFalse(TagList.contains("alpha", tag: "alp"))
    }

    func testMembershipIgnoresCaseAndSpacing() {
        XCTAssertTrue(TagList.contains("Interview, B-roll", tag: " interview "))
        XCTAssertTrue(TagList.contains("Interview,B-roll", tag: "b-ROLL"))
    }

    func testAddingIsIdempotentAndNormalises() {
        let once = TagList.adding("  Interview ", to: nil)
        XCTAssertEqual(once, "interview")
        XCTAssertEqual(TagList.adding("INTERVIEW", to: once), "interview")
        XCTAssertEqual(TagList.adding("b-roll", to: "interview"), "interview,b-roll")
    }

    func testAddingRejectsCommas() {
        // A comma would silently split one tag into two on the next read.
        XCTAssertNil(TagList.adding("a,b", to: nil))
        XCTAssertEqual(TagList.adding("   ", to: "x"), "x")
    }

    func testRemovingEmptiesToNil() {
        XCTAssertNil(TagList.removing("only", from: "only"))
        XCTAssertEqual(TagList.removing("a", from: "a,b"), "b")
        XCTAssertEqual(TagList.removing("missing", from: "a,b"), "a,b")
    }

    // MARK: Saved views

    private func makeCatalog() throws -> (Catalog, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-curation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (try Catalog(url: dir.appendingPathComponent("t.db")), dir)
    }

    func testSavedViewRoundTripAndUpsert() throws {
        let (catalog, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = try catalog.saveView(name: "Picks", payload: #"{"minRating":5}"#)
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(try catalog.savedViews().map(\.name), ["Picks"])

        // Saving the same name replaces the payload rather than adding a second row.
        let second = try catalog.saveView(name: "Picks", payload: #"{"minRating":3}"#)
        let views = try catalog.savedViews()
        XCTAssertEqual(views.count, 1)
        XCTAssertEqual(views[0].payload, #"{"minRating":3}"#)
        XCTAssertEqual(second, first)
    }

    func testDeleteView() throws {
        let (catalog, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = try catalog.saveView(name: "Temp", payload: "{}")
        try catalog.deleteView(id: id)
        XCTAssertTrue(try catalog.savedViews().isEmpty)
    }

    func testViewsAreOrderedByName() throws {
        let (catalog, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        try catalog.saveView(name: "zebra", payload: "{}")
        try catalog.saveView(name: "apple", payload: "{}")
        XCTAssertEqual(try catalog.savedViews().map(\.name), ["apple", "zebra"])
    }
}
