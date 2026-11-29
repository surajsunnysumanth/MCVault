import XCTest
@testable import MCRAWCore

/// A phone-held-portrait movie is stored landscape with a Display Matrix saying how to turn it. Getting the
/// sign wrong shows every poster and every player sideways, so the reading is pinned.
final class DirectLogRotationTests: XCTestCase {
    private func video(rotation: Int) -> [String: Any] {
        ["codec_type": "video",
         "side_data_list": [["side_data_type": "Display Matrix",
                             "displaymatrix": "…",
                             "rotation": rotation]]]
    }

    func testCounterClockwiseNinetyBecomesClockwiseTwoSeventy() {
        // ffprobe reports -90 for a phone held on its right side; the display rotation is 90° clockwise.
        XCTAssertEqual(DirectLog.displayRotation(video(rotation: -90)), 90)
    }

    func testTheOtherHandIsTheOtherWayRound() {
        XCTAssertEqual(DirectLog.displayRotation(video(rotation: 90)), 270)
        XCTAssertEqual(DirectLog.displayRotation(video(rotation: 180)), 180)
    }

    func testNoMatrixMeansNoRotation() {
        XCTAssertEqual(DirectLog.displayRotation(["codec_type": "video"]), 0)
        XCTAssertEqual(DirectLog.displayRotation(["side_data_list": [["side_data_type": "Ambient Viewing Environment"]]]), 0)
    }
}
