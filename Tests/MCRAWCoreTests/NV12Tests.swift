import CoreVideo
import XCTest
@testable import MCRAWCore

/// The buffer copy is where a live preview silently corrupts: CoreVideo pads each plane's row stride,
/// so a flat memcpy shears the image into scanline stripes instead of failing loudly.
final class NV12Tests: XCTestCase {

    func testRoundTripKeepsEveryPixelInPlace() throws {
        let w = 720          // the real preview width, and CoreVideo pads it
        let h = 64
        var src = [UInt8](repeating: 0, count: w * h * 3 / 2)
        // A ramp that shifts per row, so any stride error shows up as a mismatch, not a coincidence.
        for y in 0 ..< h {
            for x in 0 ..< w { src[y * w + x] = UInt8((x + y * 3) & 0xFF) }
        }
        for i in (w * h) ..< (w * h * 3 / 2) { src[i] = UInt8((i * 7) & 0xFF) }

        let buffer = try XCTUnwrap(NV12.makeBuffer(width: w, height: h))
        let base = try XCTUnwrap(src.withUnsafeBytes { $0.baseAddress })
        NV12.write(base, width: w, height: h, into: buffer)

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
            .assumingMemoryBound(to: UInt8.self)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in [0, 1, h / 2, h - 1] {
            for x in [0, 1, w / 2, w - 1] {
                XCTAssertEqual(luma[y * lumaStride + x], src[y * w + x],
                               "luma sheared at (\(x),\(y)) — stride is \(lumaStride) for width \(w)")
            }
        }

        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
            .assumingMemoryBound(to: UInt8.self)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for y in [0, h / 4, h / 2 - 1] {
            for x in [0, 1, w - 1] {
                XCTAssertEqual(chroma[y * chromaStride + x], src[w * h + y * w + x],
                               "chroma sheared at (\(x),\(y))")
            }
        }
    }

    /// Documents why the row loop exists rather than assuming it is unnecessary.
    func testStrideIsNotAlwaysWidth() throws {
        let w = 720
        let buffer = try XCTUnwrap(NV12.makeBuffer(width: w, height: 16))
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        XCTAssertGreaterThanOrEqual(stride, w)
        if stride == w {
            // Still correct — the row loop is simply a no-op in that case.
            print("note: stride equals width on this machine (\(stride)); row loop still required on others")
        }
    }
}
