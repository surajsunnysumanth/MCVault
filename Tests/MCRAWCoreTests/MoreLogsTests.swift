import simd
import XCTest
@testable import MCRAWCore

/// Sony S-Log3 and ARRI Log C4, against their makers' published numbers.
final class MoreLogsTests: XCTestCase {
    typealias Profile = DirectLogCST.Profile
    private let added: [Profile] = [.sonySLog3, .sonySLog3Cine, .arriLogC4]

    func testPublishedCodeValues() {
        let s = DirectLogCST.LogCurve.sLog3
        XCTAssertEqual(s.fromLinear(0) * 1023, 95, accuracy: 0.01)
        XCTAssertEqual(s.fromLinear(0.18) * 1023, 420, accuracy: 0.01)
        XCTAssertEqual(s.fromLinear(0.9) * 1023, 598, accuracy: 0.5)
        let c = DirectLogCST.LogCurve.logC4
        XCTAssertEqual(c.fromLinear(0), 0.0928641, accuracy: 1e-6)
        XCTAssertEqual(c.fromLinear(0.18), 0.2783958, accuracy: 1e-6)
        XCTAssertEqual(c.toLinear(1), 469.8, accuracy: 0.1)
    }

    func testCurvesInvertAndJoin() {
        for curve in [DirectLogCST.LogCurve.sLog3, .logC4] {
            for i in 0 ... 1000 {
                let v = Double(i) / 1000
                XCTAssertEqual(curve.fromLinear(curve.toLinear(v)), v, accuracy: 1e-9)
            }
            let cut = curve.shaderConstants!.cut
            XCTAssertEqual(curve.fromLinear(cut - 1e-9), curve.fromLinear(cut + 1e-9), accuracy: 1e-6)
        }
    }

    /// The first row of each gamut's ACES input transform (to AP0, CAT02 from D65 to the ACES white), as Sony and ARRI
    /// publish them in the ACES system. Any wrong primary shows here.
    func testGamutsMatchThePublishedACESMatrices() {
        let white = { (x: Double, y: Double) in SIMD3(x / y, 1, (1 - x - y) / y) }
        let cat = simd_double3x3(rows: [SIMD3(0.7328, 0.4296, -0.1624), SIMD3(-0.7036, 1.6975, 0.0061), SIMD3(0.0030, 0.0136, 0.9834)])
        let aces = (x: 0.32168, y: 0.33767)
        let adapt = cat.inverse * simd_double3x3(diagonal: (cat * white(aces.x, aces.y)) / (cat * white(0.3127, 0.3290))) * cat
        let m = { (p: DirectLogCST.Primaries) -> simd_double3x3 in
            simd_double3x3(rows: DirectLogCST.xyz(p).map { SIMD3($0[0], $0[1], $0[2]) })
        }
        let ap0 = m(.init(red: (0.7347, 0.2653), green: (0, 1), blue: (0.0001, -0.0770), white: aces)).inverse
        for (p, row) in [(DirectLogCST.Primaries.sGamut3, SIMD3(0.7529825954, 0.1433702162, 0.1036471884)),
                         (.sGamut3Cine, SIMD3(0.6387886672, 0.2723514337, 0.0888598992)),
                         (.arriWideGamut4, SIMD3(0.7509573628, 0.1444227867, 0.1046198505))] {
            let got = (ap0 * adapt * m(p)).transpose.columns.0
            for i in 0 ..< 3 { XCTAssertEqual(got[i], row[i], accuracy: 2e-4) }
        }
    }

    func testWhichFilesGetThem() {
        func p(_ name: String) -> Profile? { DirectLogCST.profile(filename: name, colorSpace: nil, transfer: nil) }
        XCTAssertEqual(p("261129_172401_VIDEO_23mm_SLog3_SGamut3.mov"), .sonySLog3)
        XCTAssertEqual(p("261129_172401_VIDEO_23mm_SLog3_SGamut3.Cine.mov"), .sonySLog3Cine)
        XCTAssertEqual(p("261129_172401_VIDEO_23mm_LogC4_ARRI-WG4.mov"), .arriLogC4)
        XCTAssertNil(p("261129_172401_VIDEO_23mm_SLog3.mov"), "two gamuts, and the name does not say which")
        XCTAssertNil(p("261129_172401_VIDEO_23mm_SLog3_BT2020.mov"))
    }

    func testEncodingASceneAndReadingItBackLosesNothing() {
        for lin in [SIMD3(0.18, 0.18, 0.18), SIMD3(0.4, 0.22, 0.1), SIMD3(0.02, 0.05, 0.09), SIMD3(3, 2.6, 2)] {
            for p in added {
                let back = p.sceneLinear(p.encoded(lin))
                for i in 0 ..< 3 { XCTAssertEqual(back[i], lin[i], accuracy: 1e-9) }
            }
        }
    }
}
