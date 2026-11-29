import XCTest
@testable import MCRAWCore

/// Pins the Resolve CST the app ships. The end-to-end check against the approved still is
/// `mcindex lookcheck`; these keep the maths from drifting without anyone re-running it.
final class StandardLookTests: XCTestCase {

    func testMidGreyLandsWhereTheCSTPutsIt() {
        // 18% grey in Apple Log -> BT.709 OETF 0.409 -> ^2.4 display light 0.117 -> ^(1/1.961) = 0.335.
        let v = AppleLog.gamma * log2(0.18 + AppleLog.beta) + AppleLog.delta
        let out = StandardLook.apply([v, v, v])
        for c in out { XCTAssertEqual(c, 0.335, accuracy: 0.002) }
    }

    func testNeutralStaysNeutral() {
        // No white balance anywhere: equal Apple Log channels must come out equal.
        for v in stride(from: 0.2, through: 0.9, by: 0.1) {
            let out = StandardLook.apply([v, v, v])
            XCTAssertEqual(out[0], out[1], accuracy: 1e-5)
            XCTAssertEqual(out[1], out[2], accuracy: 1e-5)
        }
    }

    func testBlackAndClip() {
        XCTAssertEqual(StandardLook.apply([0, 0, 0]), [0, 0, 0])
        for c in StandardLook.apply([1, 1, 1]) { XCTAssertEqual(c, 1, accuracy: 1e-9) }
    }

    func testCubeIsTheTransform() {
        let lines = ColourLUT.cube().split(separator: "\n")
        XCTAssertTrue(lines.contains("LUT_3D_SIZE \(ColourLUT.size)"))
        let body = lines.filter { $0.first?.isNumber == true }
        XCTAssertEqual(body.count, ColourLUT.size * ColourLUT.size * ColourLUT.size)
        // Entry index r + g*N + b*N*N (red fastest) at r = N-1, g = 0, b = 0: pure red input.
        let n = ColourLUT.size
        let red = body[n - 1].split(separator: " ").compactMap { Double($0) }
        let want = StandardLook.apply([1, 0, 0])
        for c in 0 ..< 3 { XCTAssertEqual(red[c], want[c], accuracy: 1e-5) }
    }

    func testPlaybackChainAppliesTheStandardCube() {
        let chain = LiveFrameSource.filterChain(rotation: 90, width: 720, height: 960)
        XCTAssertTrue(chain.hasPrefix("transpose=1,scale=720:960:in_color_matrix=bt2020nc:in_range=tv:out_range=pc"))
        XCTAssertTrue(chain.contains("lut3d=\(ColourLUT.standardURL()!.path)"))
        XCTAssertTrue(chain.hasSuffix(",format=bgra"))
    }
}
