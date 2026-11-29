import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Poster rotation shared by the app and the CLI.
///
/// Orientation is a per-clip property decided at capture time, so no rule is ever fully right:
/// about half a phone's clips are shot with the device held the other way round. Rather than
/// trying to detect it, a default is applied per (device, frame_orientation) and one click moves
/// a wrong clip a quarter turn. The stored override is absolute, so repeated clicks stay honest
/// and never drift.
public enum PosterStore {
    public static func posterURL(clipId: Int64, thumbsDir: URL) -> URL {
        thumbsDir.appendingPathComponent("\(clipId).jpg")
    }

    /// Rotate one clip's poster by `turns` quarter-turns clockwise and record the result as the
    /// clip's rotation override. Returns the new absolute rotation in degrees.
    @discardableResult
    public static func rotate(catalog: Catalog, clipId: Int64, thumbsDir: URL,
                              turns: Int) throws -> Int {
        let url = posterURL(clipId: clipId, thumbsDir: thumbsDir)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Err.noPoster(url.path) }
        guard ImageRotation.rotate(fileAt: url, byTurns: turns, quality: 0.92) else {
            throw Err.noPoster(url.path)
        }

        let applied = try catalog.appliedRotation(for: clipId)
        let next = ((applied + turns * 90) % 360 + 360) % 360
        try catalog.setRotationOverride(clipId: clipId, degrees: next)
        return next
    }

    public enum Err: Error, CustomStringConvertible {
        case noPoster(String)

        public var description: String {
            switch self {
            case .noPoster(let p): return "no poster at \(p)"
            }
        }
    }
}

/// Quarter-turn rotation of a JPEG on disk, without AppKit and without a window.
public enum ImageRotation {
    /// - Parameter turns: quarter-turns clockwise (1 = 90° CW, -1 = 90° CCW).
    @discardableResult
    public static func rotate(fileAt url: URL, byTurns turns: Int, quality: Double = 0.92) -> Bool {
        let t = ((turns % 4) + 4) % 4
        guard t != 0 else { return true }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let rotated = rotate(image, turns: t) else { return false }

        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, rotated, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    public static func rotate(_ src: CGImage, turns: Int) -> CGImage? {
        let t = ((turns % 4) + 4) % 4
        if t == 0 { return src }
        let w = src.width
        let h = src.height
        let swap = (t % 2 == 1)
        let nw = swap ? h : w
        let nh = swap ? w : h

        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(nw) / 2.0, y: CGFloat(nh) / 2.0)
        // CG's positive angle is counter-clockwise, so clockwise is negative.
        ctx.rotate(by: -CGFloat(t) * .pi / 2.0)
        ctx.translateBy(x: -CGFloat(w) / 2.0, y: -CGFloat(h) / 2.0)
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
