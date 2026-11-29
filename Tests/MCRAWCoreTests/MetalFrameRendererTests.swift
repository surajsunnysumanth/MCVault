import CoreVideo
import Metal
import XCTest
@testable import MCRAWCore

/// Pins the GPU path's arithmetic and geometry on tiny synthetic frames. Colour against the real chain
/// and the approved still is `mcindex lookcheck --metal --both`; these keep the shader from drifting.
final class MetalFrameRendererTests: XCTestCase {
    private var cubeURL: URL!

    override func setUpWithError() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        // Size-2 identity cube: tetrahedral interpolation of it is exact, so the output is the YUV maths.
        var text = "LUT_3D_SIZE 2\n"
        for b in 0 ..< 2 { for g in 0 ..< 2 { for r in 0 ..< 2 { text += "\(r) \(g) \(b)\n" } } }
        cubeURL = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-identity-\(UUID()).cube")
        try text.write(to: cubeURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        if let cubeURL { try? FileManager.default.removeItem(at: cubeURL) }
    }

    /// Planes in pipe order, rendered, read back as BGRA bytes.
    private func render(w: Int, h: Int, outW: Int, outH: Int, rotation: Int,
                        y: [UInt16], cb: [UInt16], cr: [UInt16]) throws -> [UInt8] {
        let r = try MetalFrameRenderer(sourceWidth: w, sourceHeight: h, outWidth: outW, outHeight: outH,
                                       rotation: rotation, lutURL: cubeURL)
        let slot = try r.makeSlot()
        let words = slot.bytes.bindMemory(to: UInt16.self, capacity: w * h * 3)
        for (i, v) in (y + cb + cr).enumerated() { words[i] = v.littleEndian }
        return [UInt8](BGRA.read(try r.render(slot).wait()))
    }

    /// The CPU chain's numbers for one pixel through an identity cube: BT.2020 NCL video range, swscale's
    /// 255/256 rgb48 gain and clip, lut3d's 16-bit floor, ffmpeg's (v + 128) >> 8. Returns B, G, R.
    private func expectedBGR(_ y: UInt16, _ cb: UInt16, _ cr: UInt16) -> [Int] {
        let Y = (Double(y) - 256) / 3504, Cb = (Double(cb) - 2048) / 3584, Cr = (Double(cr) - 2048) / 3584
        let rgb = [Y + 1.4746 * Cr,
                   Y - (0.0593 * 1.8814 / 0.6780) * Cb - (0.2627 * 1.4746 / 0.6780) * Cr,
                   Y + 1.8814 * Cb]
        let q = rgb.map { v -> Int in
            let v16 = (min(max(v * 255 / 256, 0), 1) * 65535).rounded(.down)
            return min(255, Int(((v16 + 128) / 256).rounded(.down)))
        }
        return [q[2], q[1], q[0]]
    }

    func testYUVToRGBMatchesTheFFmpegChain() throws {
        // Black, white, mid grey, saturated primaries, out-of-range codes that must clip.
        let px: [(UInt16, UInt16, UInt16)] = [
            (256, 2048, 2048), (3760, 2048, 2048), (2008, 2048, 2048), (1200, 1500, 3300),
            (2600, 3000, 1400), (900, 2400, 1800), (0, 0, 0), (4095, 4095, 4095),
        ]
        let out = try render(w: 4, h: 2, outW: 4, outH: 2, rotation: 0,
                             y: px.map(\.0), cb: px.map(\.1), cr: px.map(\.2))
        for (i, p) in px.enumerated() {
            let want = expectedBGR(p.0, p.1, p.2)
            for c in 0 ..< 3 {
                XCTAssertEqual(Int(out[i * 4 + c]), want[c], accuracy: 1, "pixel \(i) channel \(c)")
            }
            XCTAssertEqual(out[i * 4 + 3], 255)
        }
        // Video white is 255 << 8 after swscale's gain, which ffmpeg rounds back to 255.
        XCTAssertEqual(Array(out[4 ..< 7]), [255, 255, 255])
        XCTAssertEqual(Array(out[0 ..< 3]), [0, 0, 0])
    }

    func testZeroCopyPlanesAgreeWithTheMaths() throws {
        // 64-pixel rows (128 bytes) meet the linear-texture alignment, so the planes alias the buffer
        // the pipe is read into, as at 4000x3000. The 4-wide frames above take the copy fallback.
        let w = 64, h = 4, n = w * h
        let y = (0 ..< n).map { UInt16(256 + ($0 * 37) % 3504) }
        let cb = (0 ..< n).map { UInt16(1400 + ($0 * 53) % 1300) }
        let cr = (0 ..< n).map { UInt16(1400 + ($0 * 71) % 1300) }
        let out = try render(w: w, h: h, outW: w, outH: h, rotation: 0, y: y, cb: cb, cr: cr)
        for i in 0 ..< n {
            let want = expectedBGR(y[i], cb[i], cr[i])
            for c in 0 ..< 3 { XCTAssertEqual(Int(out[i * 4 + c]), want[c], accuracy: 1, "pixel \(i)") }
        }
    }

    /// Distinct grey per source pixel; returns the source index each output pixel shows.
    private func indices(w: Int, h: Int, rotation: Int) throws -> (w: Int, h: Int, idx: [Int]) {
        let n = w * h
        let codes = (0 ..< n).map { UInt16(256 + 3504 * $0 / (n - 1)) }
        let swap = rotation == 90 || rotation == 270
        let ow = swap ? h : w, oh = swap ? w : h
        let out = try render(w: w, h: h, outW: ow, outH: oh, rotation: rotation, y: codes,
                             cb: [UInt16](repeating: 2048, count: n), cr: [UInt16](repeating: 2048, count: n))
        let greys = codes.map { expectedBGR($0, 2048, 2048)[1] }
        return (ow, oh, (0 ..< ow * oh).map { p in
            let g = Int(out[p * 4 + 1])
            return greys.enumerated().min { abs($0.element - g) < abs($1.element - g) }!.offset
        })
    }

    func testRotationMatchesFFmpegTranspose() throws {
        let w = 4, h = 3
        for rot in [0, 90, 180, 270] {
            let (ow, oh, idx) = try indices(w: w, h: h, rotation: rot)
            for y in 0 ..< oh {
                for x in 0 ..< ow {
                    // LookCheck.rotate's convention, which is ffmpeg's transpose=1 / transpose=2.
                    let (sx, sy): (Int, Int)
                    switch rot {
                    case 90: (sx, sy) = (y, h - 1 - x)
                    case 180: (sx, sy) = (w - 1 - x, h - 1 - y)
                    case 270: (sx, sy) = (w - 1 - y, x)
                    default: (sx, sy) = (x, y)
                    }
                    XCTAssertEqual(idx[y * ow + x], sy * w + sx, "rotation \(rot) at \(x),\(y)")
                }
            }
        }
    }

    func testDownscaleAveragesTheFootprintInYUV() throws {
        // 4x4 -> 2x2: each output pixel is the mean of its 2x2 block of codes, then converted.
        let y: [UInt16] = [400, 600, 1000, 1000,
                           800, 1000, 1000, 1000,
                           3000, 3000, 2000, 2200,
                           3000, 3000, 2400, 2600]
        let flat = [UInt16](repeating: 2048, count: 16)
        let out = try render(w: 4, h: 4, outW: 2, outH: 2, rotation: 0, y: y, cb: flat, cr: flat)
        for (i, mean) in [700, 1000, 3000, 2300].enumerated() {
            XCTAssertEqual(Int(out[i * 4 + 1]), expectedBGR(UInt16(mean), 2048, 2048)[1], accuracy: 1, "block \(i)")
        }
    }

    func testParsesTheShippedCube() throws {
        let t = try MetalFrameRenderer.parseCube(ColourLUT.cube())
        let n = ColourLUT.size
        XCTAssertEqual(t.size, n)
        XCTAssertEqual(t.values.count, n * n * n * 4)
        // Pure red input is entry r = N-1, g = b = 0: red varies fastest.
        let want = StandardLook.apply([1, 0, 0])
        for c in 0 ..< 3 { XCTAssertEqual(Double(t.values[(n - 1) * 4 + c]), want[c], accuracy: 1e-5) }
        XCTAssertThrowsError(try MetalFrameRenderer.parseCube("LUT_3D_SIZE 2\n0 0 0\n"))
    }
}
