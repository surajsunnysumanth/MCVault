import XCTest
@testable import MCRAWCore

final class SelectionStateTests: XCTestCase {
    private let order: [Int64] = [10, 11, 12, 13, 14, 15]

    func testPlainClickReplaces() {
        var s = SelectionState()
        s.click(11, order: order)
        XCTAssertEqual(s.ids, [11])
        s.click(13, order: order)
        XCTAssertEqual(s.ids, [13], "a plain click must not accumulate")
        XCTAssertEqual(s.primary, 13)
    }

    func testCommandClickTogglesWithoutLosingTheRest() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(12, order: order, command: true)
        s.click(14, order: order, command: true)
        XCTAssertEqual(s.ids, [10, 12, 14])

        s.click(12, order: order, command: true)
        XCTAssertEqual(s.ids, [10, 14], "⌘-click on a selected item removes it")
        XCTAssertEqual(s.primary, 14)
    }

    func testShiftClickSelectsTheRangeInEitherDirection() {
        var s = SelectionState()
        s.click(11, order: order)
        s.click(14, order: order, shift: true)
        XCTAssertEqual(s.ids, [11, 12, 13, 14])

        // Backwards from the same anchor.
        var t = SelectionState()
        t.click(14, order: order)
        t.click(11, order: order, shift: true)
        XCTAssertEqual(t.ids, [11, 12, 13, 14])
    }

    func testShiftKeepsTheAnchorSoRepeatedShiftClicksReselect() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(12, order: order, shift: true)
        XCTAssertEqual(s.ids, [10, 11, 12])
        s.click(15, order: order, shift: true)
        XCTAssertEqual(s.ids, [10, 11, 12, 13, 14, 15],
                       "⇧ must re-range from the anchor, not from the previous shift target")
    }

    func testCommandShiftAddsARatherThanReplacing() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(11, order: order, command: true)      // anchor 11, ids {10, 11}
        s.click(13, order: order, command: true, shift: true)
        XCTAssertEqual(s.ids, [10, 11, 12, 13])
    }

    func testShiftWithNoAnchorFallsBackToPlainClick() {
        var s = SelectionState()
        s.click(12, order: order, shift: true)
        XCTAssertEqual(s.ids, [12])
    }

    func testDeselectingThePrimaryMovesItToASurvivor() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(11, order: order, command: true)
        s.click(11, order: order, command: true)
        XCTAssertEqual(s.ids, [10])
        XCTAssertEqual(s.primary, 10, "primary must never point at something unselected")
    }

    func testSelectAllAndClear() {
        var s = SelectionState()
        s.selectAll(order)
        XCTAssertEqual(s.count, order.count)
        s.clear()
        XCTAssertTrue(s.isEmpty)
        XCTAssertNil(s.primary)
    }

    /// A filter change must not leave selected-but-invisible ids, or a bulk action touches clips
    /// the user cannot see.
    func testReconcileDropsHiddenIdsAndKeepsOneSelection() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(13, order: order, command: true)
        s.reconcile(with: [13, 14])
        XCTAssertEqual(s.ids, [13])
        XCTAssertEqual(s.primary, 13)

        s.reconcile(with: [])
        XCTAssertTrue(s.isEmpty, "an empty view should not auto-select anything")

        s.reconcile(with: [99])
        XCTAssertEqual(s.ids, [99], "a new list auto-selects its first item")
    }

    func testClicksOnIdsOutsideTheListAreIgnored() {
        var s = SelectionState()
        s.click(10, order: order)
        s.click(777, order: order, command: true)
        XCTAssertEqual(s.ids, [10])
    }
}
