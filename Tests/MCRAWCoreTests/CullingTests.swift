import XCTest
@testable import MCRAWCore

/// The arithmetic behind a culling pass: act on the clip under the cursor, then land on the next one.
final class CullingTests: XCTestCase {

    func testAdvanceGoesToTheNextRow() {
        XCTAssertEqual(Culling.nextIndex(after: 0, count: 4), 1)
        XCTAssertEqual(Culling.nextIndex(after: 2, count: 4), 3)
        XCTAssertEqual(Culling.nextIndex(after: 1, count: 4, stayed: false), 1, "the next clip moved up into its place")
        XCTAssertEqual(Culling.nextIndex(after: 4, count: 4, stayed: false), 3)
    }

    func testAdvanceStopsAtTheLastRowInsteadOfWrapping() {
        // Wrapping would send a fast cull back to the top of a shoot without the user noticing.
        XCTAssertEqual(Culling.nextIndex(after: 3, count: 4), 3)
        XCTAssertEqual(Culling.nextIndex(after: 99, count: 4), 3)
    }

    func testAdvanceAfterAFilterEmptiedTheViewHasNowhereToGo() {
        XCTAssertNil(Culling.nextIndex(after: 0, count: 0))
    }

    func testAdvanceFromTheLastRemainingRowLandsOnIt() {
        XCTAssertEqual(Culling.nextIndex(after: 0, count: 1), 0)
    }

    func testTheKeyTableIsTheOneCullingAppsUse() {
        XCTAssertEqual(Culling.action(for: "x"), .reject)
        XCTAssertEqual(Culling.action(for: "p"), .pick)
        XCTAssertEqual(Culling.action(for: "u"), .clear)
        XCTAssertNil(Culling.action(for: "q"))
        XCTAssertNil(Culling.action(for: "X"), "shift is resolved by the caller, not a second entry")
    }
}
