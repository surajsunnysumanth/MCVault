import XCTest
@testable import MCRAWCore

/// The Log decode is the whole reason live preview works without a transcode, so pin its anchors.
final class AppleLogTests: XCTestCase {

    func testHundredPercentReflectance() {
        // Apple's published curve puts 100% reflectance at code 0.6946.
        XCTAssertEqual(AppleLog.toLinear(0.6946), 1.0, accuracy: 0.02)
    }

    func testIsMonotonic() {
        var previous = -Double.infinity
        for i in 0 ... 1000 {
            let v = Double(i) / 1000.0
            let linear = AppleLog.toLinear(v)
            XCTAssertGreaterThanOrEqual(linear, previous, "curve must not go backwards at \(v)")
            previous = linear
        }
    }

    func testBlackIsNotLiftedToGrey() {
        // The linear segment bottoms out at r0; the display curve must still map that to black.
        XCTAssertLessThan(AppleLog.toLinear(0.0), 0.001)
        let curve = AppleLog.displayCurve(points: 8)
        XCTAssertTrue(curve.hasPrefix("0.0000/0.0000"))
    }

    func testDisplayCurveCoversTheWholeRange() {
        let points = AppleLog.displayCurve(points: 32).split(separator: " ")
        XCTAssertEqual(points.count, 33)
        XCTAssertEqual(points.first, "0.0000/0.0000")
        XCTAssertEqual(points.last, "1.0000/1.0000")
        for point in points {
            let parts = point.split(separator: "/")
            XCTAssertEqual(parts.count, 2)
            guard let y = Double(parts[1]) else { return XCTFail("bad point \(point)") }
            XCTAssertGreaterThanOrEqual(y, 0)
            XCTAssertLessThanOrEqual(y, 1)
        }
    }
}
