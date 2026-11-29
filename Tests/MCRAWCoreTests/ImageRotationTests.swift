import CoreGraphics
import XCTest
@testable import MCRAWCore

/// Poster rotation is the one piece of this project that has been got wrong repeatedly, so the
/// direction is pinned by pixels rather than by eye or by argument.
final class ImageRotationTests: XCTestCase {

    /// Build a 2x2 image: red at top-left, everything else black.
    private func markerImage() throws -> CGImage {
        let w = 2, h = 2
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        // Row 0 is the TOP row. Top-left pixel = red, alpha 255.
        bytes[0] = 255; bytes[1] = 0; bytes[2] = 0; bytes[3] = 255
        for i in 0 ..< (w * h) {
            if i != 0 { bytes[i * 4 + 3] = 255 }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// Read a pixel at (x, y) with y measured from the top.
    private func pixel(_ img: CGImage, x: Int, y: Int) throws -> (Int, Int, Int) {
        var buf = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &buf, width: img.width, height: img.height, bitsPerComponent: 8,
            bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // No flip: for a bitmap context the first row in memory is the TOP row of the image.
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        let i = (y * img.width + x) * 4
        return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]))
    }

    private func isRed(_ c: (Int, Int, Int)) -> Bool { c.0 > 200 && c.1 < 60 && c.2 < 60 }

    func testQuarterTurnClockwiseMovesTopLeftToTopRight() throws {
        let src = try markerImage()
        XCTAssertTrue(isRed(try pixel(src, x: 0, y: 0)), "fixture: red should start at top-left")

        let rotated = try XCTUnwrap(ImageRotation.rotate(src, turns: 1))
        XCTAssertEqual(rotated.width, 2)
        XCTAssertEqual(rotated.height, 2)

        // 90° clockwise: the top-left corner travels to the top-right.
        XCTAssertTrue(isRed(try pixel(rotated, x: 1, y: 0)), "90° CW should put red at top-right")
        XCTAssertFalse(isRed(try pixel(rotated, x: 0, y: 0)))
        XCTAssertFalse(isRed(try pixel(rotated, x: 1, y: 1)))
    }

    func testQuarterTurnCounterClockwiseMovesTopLeftToBottomLeft() throws {
        let src = try markerImage()
        let rotated = try XCTUnwrap(ImageRotation.rotate(src, turns: -1))
        // 90° counter-clockwise: the top-left corner travels to the bottom-left.
        XCTAssertTrue(isRed(try pixel(rotated, x: 0, y: 1)), "90° CCW should put red at bottom-left")
    }

    func testFourTurnsReturnsToStart() throws {
        let src = try markerImage()
        let rotated = try XCTUnwrap(ImageRotation.rotate(src, turns: 4))
        XCTAssertTrue(isRed(try pixel(rotated, x: 0, y: 0)))
    }

    func testRotationSwapsDimensionsOnNonSquareImage() throws {
        let src = try XCTUnwrap((0 ..< 1).compactMap { _ -> CGImage? in
            let w = 6, h = 3
            let bytes = [UInt8](repeating: 128, count: w * h * 4)
            guard let p = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }.first)
        let rotated = try XCTUnwrap(ImageRotation.rotate(src, turns: 1))
        XCTAssertEqual(rotated.width, 3)
        XCTAssertEqual(rotated.height, 6)
    }

    /// The stored override is absolute, so repeated nudges stay honest and never drift.
    func testAppliedRotationIsAbsoluteAfterRepeatedNudges() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mcvault-rotate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let catalog = try Catalog(url: tmp.appendingPathComponent("t.db"))
        // A minimal clip, just so the override has a row to land on.
        let clip = Clip(id: 0, path: "/tmp/x.mcraw", volume: "test", fileSize: 1, mtime: 0,
                        shotAt: nil, containerVersion: 3, numFrames: 1, durationS: nil, fps: nil,
                        width: 2, height: 2, iso: nil, lensMM: nil, aperture: nil, exposureNs: nil,
                        focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil,
                        deviceModel: "test", cameraId: nil, appVersion: nil, captureMode: nil,
                        hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false,
                        hasAccel: false, gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil,
                        present: true, indexedAt: 0)
        let clipId = try catalog.upsert(Catalog.IndexResult(clip: clip, frames: []))
        try catalog.setRotationOverride(clipId: clipId, degrees: 90)

        XCTAssertEqual(try catalog.appliedRotation(for: clipId), 90)
        try catalog.setRotationOverride(clipId: clipId, degrees: 180)
        XCTAssertEqual(try catalog.appliedRotation(for: clipId), 180)
    }
}
