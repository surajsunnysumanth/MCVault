import XCTest
@testable import MCRAWCore

/// The Aperture contact sheet's layout maths: rows fill the width at true aspect, the arrow keys follow the
/// rows the grid draws, and the trailing row does not balloon.
final class JustifiedRowsTests: XCTestCase {
    /// The nine-clip culling set from `design/overhaul/aperture`: two desqueezed MLVs, an MLV, three
    /// portrait DirectLogs, three 4:3 MCRAWs.
    private let set: [Double] = [1.687, 1.687, 1.687, 0.5627, 0.5627, 0.5627, 4 / 3, 4 / 3, 4 / 3]

    func testEveryJustifiedRowFillsTheWidthExactly() {
        let rows = JustifiedRows.layout(aspects: set, width: 984, target: 270, gap: 3)
        XCTAssertFalse(rows.isEmpty)
        for row in rows where row.justified {
            let n = Double(row.items.count)
            let width = row.items.map { set[$0] * row.height }.reduce(0, +) + 3 * (n - 1)
            XCTAssertEqual(width, 984, accuracy: 0.001)
        }
        // Every clip is placed once, in order.
        XCTAssertEqual(rows.flatMap { Array($0.items) }, Array(0 ..< set.count))
    }

    func testRowsStackWithTheGapBetweenThem() {
        let rows = JustifiedRows.layout(aspects: set, width: 984, target: 270, gap: 3)
        for (a, b) in zip(rows, rows.dropFirst()) {
            XCTAssertEqual(b.y, a.y + a.height + 3, accuracy: 0.001)
        }
        XCTAssertEqual(rows[0].y, 0)
        XCTAssertEqual(JustifiedRows.height(of: rows), rows.last!.y + rows.last!.height, accuracy: 0.001)
    }

    func testAShortTrailingRowSitsAtTheTargetHeight() {
        // Five squares in a row 1000 wide at 200 fill it; a sixth alone is far from full.
        let rows = JustifiedRows.layout(aspects: Array(repeating: 1, count: 6), width: 1003, target: 200, gap: 0.75)
        let last = rows.last!
        XCTAssertFalse(last.justified)
        XCTAssertEqual(last.height, 200)
    }

    func testRowHeightsStayNearTheTarget() {
        let palette: [Double] = [0.5627, 1.687, 4.0 / 3.0, 0.75, 1.0]
        let aspects = (0 ..< 400).map { palette[$0 % palette.count] }
        let rows = JustifiedRows.layout(aspects: aspects, width: 1000, target: 270, gap: 3)
        for row in rows.dropLast() {
            XCTAssertLessThan(row.height, 270 * 2)
            XCTAssertGreaterThan(row.height, 270 / 2)
        }
    }

    func testUpAndDownLandOnTheNearestCentre() {
        // Row 0: one wide frame (0) centred at 500. Row 1: three frames; the middle one is nearest.
        let aspects: [Double] = [5, 1, 1, 1]
        let rows = [
            JustifiedRows.Row(items: 0 ..< 1, height: 200, y: 0, justified: true),
            JustifiedRows.Row(items: 1 ..< 4, height: 333, y: 203, justified: true),
        ]
        XCTAssertEqual(JustifiedRows.step(from: 0, .down, rows: rows, aspects: aspects, gap: 0), 2)
        XCTAssertEqual(JustifiedRows.step(from: 3, .up, rows: rows, aspects: aspects, gap: 0), 0)
        XCTAssertEqual(JustifiedRows.step(from: 0, .up, rows: rows, aspects: aspects, gap: 0), 0,
                       "the top row has nowhere to go up")
        XCTAssertEqual(JustifiedRows.step(from: 2, .down, rows: rows, aspects: aspects, gap: 0), 2)
    }

    func testLeftAndRightWalkTheReadingOrderAndStopAtTheEnds() {
        let rows = JustifiedRows.layout(aspects: set, width: 984, target: 270, gap: 3)
        XCTAssertEqual(JustifiedRows.step(from: 0, .left, rows: rows, aspects: set, gap: 3), 0)
        XCTAssertEqual(JustifiedRows.step(from: 2, .right, rows: rows, aspects: set, gap: 3), 3)
        XCTAssertEqual(JustifiedRows.step(from: 8, .right, rows: rows, aspects: set, gap: 3), 8)
    }

    func testRowLookup() {
        let rows = JustifiedRows.layout(aspects: set, width: 984, target: 270, gap: 3)
        for (r, row) in rows.enumerated() {
            for i in row.items { XCTAssertEqual(JustifiedRows.row(of: i, in: rows), r) }
        }
        XCTAssertNil(JustifiedRows.row(of: 99, in: rows))
    }

    func testDisplayAspectUnsqueezesAnamorphicReadout() {
        // MLV 3×1: a 968×1720 buffer is a 2904×1720 picture.
        XCTAssertEqual(JustifiedRows.displayAspect(width: 968, height: 1720, orientation: nil, sampleX: 3, sampleY: 1)!,
                       2904.0 / 1720.0, accuracy: 0.0001)
        XCTAssertEqual(JustifiedRows.displayAspect(width: 4000, height: 3000, orientation: 90, sampleX: nil, sampleY: nil)!,
                       0.75, accuracy: 0.0001)
        XCTAssertNil(JustifiedRows.displayAspect(width: 0, height: 10, orientation: nil, sampleX: nil, sampleY: nil))
    }
}
