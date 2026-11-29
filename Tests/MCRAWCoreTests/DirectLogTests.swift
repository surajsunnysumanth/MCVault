import XCTest
@testable import MCRAWCore

/// Recognition has to be strict: the owner's drives hold hundreds of `.mov` project proxies and renders
/// beside the DirectLog recordings, and the container tags lie (an ARRI Log C3 file measures `bt709` with
/// `transfer=unknown`). These names are the real ones on `/Volumes/RAAJ`.
final class DirectLogTests: XCTestCase {
    func testArriNameFromTheBiereLibrary() {
        let r = DirectLog.recognise(filename: "20260627_201120_1x_awg3_logC3.mov")
        XCTAssertEqual(r?.colorSpace, "ARRI Wide Gamut 3")
        XCTAssertEqual(r?.transfer, "ARRI Log C3")
        XCTAssertEqual(r?.badge, "AWG3 · Log C3")
    }

    func testPanasonicNameFromTheShootFolder() {
        let r = DirectLog.recognise(filename: "260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov")
        XCTAssertEqual(r?.colorSpace, "Panasonic V-Gamut")
        XCTAssertEqual(r?.transfer, "Panasonic V-Log")
        XCTAssertEqual(r?.badge, "V-Gamut · V-Log")
    }

    /// A ready-to-share DirectLog is BT.709 in and out; the chip must not say it twice.
    func testBT709DoesNotRepeatItself() {
        let r = DirectLog.recognise(filename: "260627_045609_VIDEO_23mm_BT709_BT709.mov")
        XCTAssertEqual(r?.badge, "BT.709")
    }

    /// A MotionCam-shaped name with no colour token is not enough to prove a recording; older builds wrote
    /// them that way, but indexing those would also sweep in timestamped project exports.
    func testTimestampedMovieWithoutColourIsRejected() {
        XCTAssertNil(DirectLog.recognise(filename: "20260708_120000_render.mov"))
        XCTAssertNil(DirectLog.recognise(filename: "260627_045609_VIDEO_23mm.mov"))
    }

    /// The proxies and renders on the same drives: no MotionCam stamp, so no row.
    func testProjectMediaIsRejected() {
        XCTAssertNil(DirectLog.recognise(filename: "A001C012_260708_R1MM.mov"))
        XCTAssertNil(DirectLog.recognise(filename: "MVI_1234.MOV"))
        XCTAssertNil(DirectLog.recognise(filename: "Life At Myntra - Sakshi Brolls Proxy.mov"))
    }

    func testMcrawIsNotAMovie() {
        XCTAssertNil(DirectLog.recognise(filename: "20251221_112741.mcraw"))
    }

    /// The 8-digit stamp DirectLog uses for its date, which the MCRAW parser did not accept before.
    func testEightDigitDateParses() {
        let d = FilenameTimestamp.parse("20260627_201120_1x_awg3_logC3.mov")
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone.current, from: d ?? Date())
        XCTAssertEqual(c.year, 2026)
        XCTAssertEqual(c.month, 6)
        XCTAssertEqual(c.day, 27)
        XCTAssertEqual(c.hour, 20)
        XCTAssertEqual(c.minute, 11)
    }
}
