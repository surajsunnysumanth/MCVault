import Metal
import XCTest
@testable import MCRAWCore

/// Recovery 0 must be the approved transform to the bit; above 0 the shoulder must keep what the CST
/// clips distinguishable, and the GPU's analytic branch must agree with the CPU definition.
final class HighlightRecoveryTests: XCTestCase {
    func testZeroIsExactlyTheApprovedTransform() {
        for x in stride(from: 0.0, through: 30, by: 0.01) {
            XCTAssertEqual(HighlightRecovery.shoulder(x, recovery: 0), x)
        }
        let n = 16.0
        for r in 0 ... 16 { for g in [0, 5, 11, 16] { for b in [0, 8, 16] {
            let v = [Double(r) / n, Double(g) / n, Double(b) / n]
            XCTAssertEqual(StandardLook.apply(v, recovery: 0), StandardLook.apply(v))
        } } }
        XCTAssertEqual(ColourLUT.cube(recovery: 0), ColourLUT.cube())
        XCTAssertEqual(ColourLUT.standardURL(recovery: 0), ColourLUT.standardURL())
        XCTAssertEqual(ColourLUT.standardURL(recovery: 0.02), ColourLUT.standardURL(), "rounds to 0: the original cube")
        XCTAssertEqual(LiveFrameSource.filterChain(rotation: 90, width: 720, height: 960, recovery: 0),
                       LiveFrameSource.filterChain(rotation: 90, width: 720, height: 960))
    }

    func testShoulderLeavesTheKneeAloneAndNeverReachesWhite() {
        XCTAssertEqual(HighlightRecovery.knee(recovery: 0), 1)
        XCTAssertEqual(HighlightRecovery.knee(recovery: 1), HighlightRecovery.fullKnee)
        XCTAssertEqual(HighlightRecovery.knee(recovery: 7), HighlightRecovery.fullKnee, "clamped to 0...1")
        for r in [0.1, 0.5, 1.0] {
            let k = HighlightRecovery.knee(recovery: r)
            for x in stride(from: 0.0, through: k, by: 0.01) { XCTAssertEqual(HighlightRecovery.shoulder(x, recovery: r), x) }
            // Same slope on both sides of the knee: no visible kink.
            let e = 1e-6
            XCTAssertEqual((HighlightRecovery.shoulder(k + e, recovery: r) - k) / e, 1, accuracy: 1e-4)
            var last = HighlightRecovery.shoulder(k, recovery: r)
            for x in stride(from: k + 0.05, through: 25, by: 0.05) {
                let y = HighlightRecovery.shoulder(x, recovery: r)
                XCTAssertGreaterThan(y, last, "strictly increasing: no two highlight levels merge")
                XCTAssertLessThan(y, 1)
                last = y
            }
        }
    }

    func testValuesTheCSTClipsStayApart() {
        // Neutral Apple Log 0.75 / 0.85 / 0.95 are linear ~1.6 / ~3.9 / ~8.9: all display white today.
        let levels = [0.75, 0.85, 0.95].map { [$0, $0, $0] }
        XCTAssertEqual(levels.map { StandardLook.apply($0)[1] }, [1, 1, 1])
        let recovered = levels.map { StandardLook.apply($0, recovery: 1)[1] }
        XCTAssertLessThan(recovered[0], recovered[1])
        XCTAssertLessThan(recovered[1], recovered[2])
        XCTAssertLessThan(recovered[2], 1)
        // Mid grey sits below the knee and is untouched.
        let grey = [0.4, 0.4, 0.4]
        XCTAssertEqual(StandardLook.apply(grey, recovery: 1), StandardLook.apply(grey))
    }

    func testCubeVariantsAreQuantisedAndLabelled() throws {
        XCTAssertEqual(HighlightRecovery.quantised(0.33), 0.35, accuracy: 1e-12)
        XCTAssertEqual(HighlightRecovery.quantised(-1), 0)
        let url = try XCTUnwrap(ColourLUT.standardURL(recovery: 0.33))
        XCTAssertEqual(url.lastPathComponent, "standard-v3-hr35.cube")
        let parsed = try MetalFrameRenderer.parseCube(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(parsed.size, ColourLUT.size)
        // The variant's top corner is below white; the original's is white.
        XCTAssertLessThan(parsed.values[parsed.values.count - 4], 1)
        XCTAssertTrue(LiveFrameSource.filterChain(rotation: 0, width: 8, height: 8, recovery: 0.33).contains("hr35"))
        XCTAssertFalse(LiveFrameSource.filterChain(rotation: 0, width: 8, height: 8, log: true, recovery: 0.33)
            .contains("hr35"), "the LOG cube has no linear stage to recover")
    }

    // MARK: GPU

    private func render(recovery: Double, standardLook: Bool = true,
                        _ px: [(UInt16, UInt16, UInt16)]) throws -> [UInt8] {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        let cube = try XCTUnwrap(ColourLUT.standardURL())
        let r = try MetalFrameRenderer(sourceWidth: px.count, sourceHeight: 1, outWidth: px.count, outHeight: 1,
                                       rotation: 0, lutURL: cube, recovery: recovery, standardLook: standardLook)
        let slot = try r.makeSlot()
        let words = slot.bytes.bindMemory(to: UInt16.self, capacity: px.count * 3)
        for (i, v) in (px.map(\.0) + px.map(\.1) + px.map(\.2)).enumerated() { words[i] = v.littleEndian }
        return [UInt8](BGRA.read(try r.render(slot).wait()))
    }

    /// The CPU definition for one pixel, quantised the way the shader writes it. Returns B, G, R.
    private func expected(_ y: UInt16, _ cb: UInt16, _ cr: UInt16, recovery: Double) -> [Int] {
        let Y = (Double(y) - 256) / 3504, Cb = (Double(cb) - 2048) / 3584, Cr = (Double(cr) - 2048) / 3584
        let rgb = [Y + 1.4746 * Cr,
                   Y - (0.0593 * 1.8814 / 0.6780) * Cb - (0.2627 * 1.4746 / 0.6780) * Cr,
                   Y + 1.8814 * Cb].map { max(0, $0 * 255 / 256) }
        let out = StandardLook.apply(rgb, recovery: recovery).map { v -> Int in
            min(255, Int(((min(max(v, 0), 1) * 65535).rounded(.down) + 128) / 256))
        }
        return [out[2], out[1], out[0]]
    }

    func testShaderShoulderMatchesTheCPUDefinition() throws {
        // Shadows, mid tones, highlights past linear 1.0, saturated colour, and Y above video white.
        let px: [(UInt16, UInt16, UInt16)] = [
            (400, 2048, 2048), (2008, 2048, 2048), (2700, 2048, 2048), (3100, 2048, 2048),
            (2900, 1700, 2600), (3500, 2300, 1900), (3760, 2048, 2048), (4095, 2048, 2048),
        ]
        let out = try render(recovery: 1, px)
        for (i, p) in px.enumerated() {
            let want = expected(p.0, p.1, p.2, recovery: 1)
            for c in 0 ..< 3 { XCTAssertEqual(Int(out[i * 4 + c]), want[c], accuracy: 1, "pixel \(i) channel \(c)") }
        }
        // Video white and the super-white above it: both flat 255 through the cube, distinct and below 255
        // with recovery.
        let clipped = try render(recovery: 0, px)
        XCTAssertEqual(Array(clipped[24 ..< 27]), [255, 255, 255])
        XCTAssertEqual(Array(clipped[28 ..< 31]), [255, 255, 255])
        XCTAssertLessThan(out[25], out[29])
        XCTAssertLessThan(out[29], 255)
    }

    func testRecoveryZeroOnTheGPUIsTheCubeAndLogIgnoresIt() throws {
        let px: [(UInt16, UInt16, UInt16)] = [(2700, 2048, 2048), (3300, 1800, 2400), (900, 2300, 1700), (3760, 2048, 2048)]
        let cube = try render(recovery: 0, px)
        XCTAssertEqual(try render(recovery: 0, standardLook: false, px), cube)
        XCTAssertEqual(try render(recovery: 1, standardLook: false, px), cube,
                       "a renderer on another cube never takes the analytic branch")
        let r = try MetalFrameRenderer(sourceWidth: 4, sourceHeight: 1, outWidth: 4, outHeight: 1, rotation: 0,
                                       lutURL: try XCTUnwrap(ColourLUT.standardURL()), recovery: 0.4)
        XCTAssertEqual(r.recovery, 0.4, accuracy: 1e-6)
        r.recovery = 3
        XCTAssertEqual(r.recovery, 1)
    }
}
