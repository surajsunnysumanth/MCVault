import XCTest
@testable import MCRAWCore

/// A phone folder holds both shapes MotionCam writes — `.mcraw` containers and DirectLog movies — and also
/// whatever else lands there (DNG stills, a screen recording). Offload and the phone browser must agree on
/// which is which, or clips silently never appear.
final class PhoneRecordingRuleTests: XCTestCase {
    func testBothMotionCamShapesCount() {
        XCTAssertTrue(AndroidOffload.isRecording(named: "261121_134019_VIDEO_117mm_hevc.mcraw"))
        XCTAssertTrue(AndroidOffload.isRecording(named: "261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov"))
    }

    func testStillAndForeignFilesDoNot() {
        XCTAssertFalse(AndroidOffload.isRecording(named: "IMG_261121_134005_967_001.dng"))
        XCTAssertFalse(AndroidOffload.isRecording(named: "Screenrecord.mp4"))
        XCTAssertFalse(AndroidOffload.isRecording(named: "261129_holiday.mov"),
                       "a movie whose name is not a MotionCam recording is not footage")
    }

    func testListingOutputKeepsMoviesAndDropsStills() {
        let stat = """
        93562331 1764422369 /sdcard/DCIM/MotionCam/261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov
        25682308 1763722800 /sdcard/DCIM/MotionCam/IMG_261121_134005_967_001.dng
        """
        let files = AndroidOffload.parseStat(stat)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.path.hasSuffix("_ARRI-WG3.mov"), true)

        let find = "93562331 /sdcard/DCIM/MotionCam/261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov"
        XCTAssertEqual(AndroidOffload.parseFind(find).count, 1)
    }
}
