import XCTest
@testable import MCRAWCore

/// A container the engine refuses used to be silent: pressing Play did nothing and said nothing. The
/// mapping from the decoder's own stderr to a sentence is what the pane and `mcindex preview` show, so
/// it is pinned here — the strings below are the real output measured on the RawCam folder.
final class DecoderFailureTests: XCTestCase {
    /// `mcraw4vulkan pipe --gpu` on `/Volumes/ARCHIVE/Location/20251221_112741.mcraw`, verbatim.
    private let rawCam = """
    2026-11-29T05:47:34.448668Z  INFO mcraw4vulkan: starting mcraw4vulkan
    failed to open input /Volumes/ARCHIVE/Location/20251221_112741.mcraw: invalid payload span: \
    item type Some(3417341058) at offset 636055260: payload exceeds permitted region or file; \
    region 1960..636055444, file length 636056364
    """

    func testItemLayoutRejectionIsNamedAsRawCam() {
        let text = DecoderFailure.explanation(stderr: rawCam)
        XCTAssertTrue(text.contains("can't read this container"), text)
        XCTAssertTrue(text.contains("RawCam"), text)
        // The footage is intact; saying so is the difference between "bad file" and "bad reader".
        XCTAssertTrue(text.contains("intact"), text)
    }

    func testMissingFileKeepsTheEngineLine() {
        let text = DecoderFailure.explanation(
            stderr: "failed to open input /Volumes/GONE/x.mcraw: No such file or directory")
        XCTAssertTrue(text.contains("could not open"), text)
        XCTAssertTrue(text.contains("No such file or directory"), text)
    }

    func testSilentExitSaysSoRatherThanBlamingTheFile() {
        let text = DecoderFailure.explanation(stderr: "  \n ")
        XCTAssertTrue(text.contains("without delivering a single frame"), text)
        XCTAssertTrue(text.contains("truncated"), text)
    }

    func testUnknownFailureCarriesTheLastLine() {
        let text = DecoderFailure.explanation(stderr: "INFO start\nsome other complaint")
        XCTAssertTrue(text.hasSuffix("some other complaint"), text)
    }
}
