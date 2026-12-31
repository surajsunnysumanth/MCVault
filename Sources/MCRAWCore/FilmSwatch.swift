import CoreGraphics
import Foundation

/// A small picture of a frame on a film stock, for choosing between them. Made from the player's own sample of the frame,
/// so it needs no decoder; Highlights and Shadows are the simple kind here, and Clarity is left out.
public enum FilmSwatch {
    public static let width = 132, height = 88

    /// The middle of `frame`, graded, as the film gets it: float RGBA, bottom row first.
    public static func light(of frame: FrameSample, grade: Grade, colour: CameraColour?, input: DirectLogCST.Profile?) -> [SIMD4<Float>] {
        let pipeline = GradePipeline(grade: grade, colour: colour, input: input, forFilm: true)
        let scale = min(Double(frame.width) / Double(width), Double(frame.height) / Double(height))
        let left = (Double(frame.width) - scale * Double(width)) / 2, top = (Double(frame.height) - scale * Double(height)) / 2
        var out = [SIMD4<Float>](repeating: SIMD4(0, 0, 0, 1), count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let x0 = Int(left + Double(x) * scale), x1 = max(x0 + 1, Int(left + Double(x + 1) * scale))
                let y0 = Int(top + Double(y) * scale), y1 = max(y0 + 1, Int(top + Double(y + 1) * scale))
                var sum = SIMD3<Double>.zero, n = 0.0
                for j in y0 ..< min(y1, frame.height) { for i in x0 ..< min(x1, frame.width) { sum += frame.pixels[j * frame.width + i]; n += 1 } }
                let v = pipeline.evaluate(linear: sum / max(1, n))
                out[(height - 1 - y) * width + x] = SIMD4(Float(AppleLog.fromLinear(v.x)), Float(AppleLog.fromLinear(v.y)), Float(AppleLog.fromLinear(v.z)), 1)
            }
        }
        return out
    }

    public static func draw(_ light: [SIMD4<Float>], film: Film) throws -> CGImage? {
        let bytes: Data = try FilmEngine.swatches.frame(width: width, height: height, time: 0, film: film, fill: { shared in
            light.withUnsafeBytes { shared.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }, take: { shared in
            let p = shared.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            var out = Data(count: width * height * 4)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let v = p[(height - 1 - y) * width + x], o = (y * width + x) * 4
                    for c in 0 ..< 3 { out[o + c] = UInt8((DisplayEncoding.rec709Gamma24.reencode(min(1, max(0, v[c]))) * 255).rounded()) }
                    out[o + 3] = 255
                }
            }
            return out
        })
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
