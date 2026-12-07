import CoreGraphics
import Foundation
import ImageIO
import MCRAWCore

/// Headless colour check: one frame through the real playback chain (`LiveFrameSource`, the same object,
/// filter chain, cube and preview width the app uses) against a reference still.
///
/// Raw bytes end to end. The live side is the BGRA the display layer would be handed; the still is read
/// from its decoded samples with no colour management (drawing a CGImage into a context would convert
/// it). No intermediate PNG anywhere: earlier "matches" measured off saved PNGs disagreed with the live
/// path, and that disagreement is what this exists to rule out.
enum LookCheck {
    /// Interleaved RGB, 0...1.
    struct Image {
        let width: Int
        let height: Int
        var px: [Double]

        func mean() -> [Double] {
            var m = [0.0, 0.0, 0.0]
            for i in 0 ..< width * height { for c in 0 ..< 3 { m[c] += px[i * 3 + c] } }
            return m.map { $0 / Double(width * height) }
        }
    }

    struct Comparison {
        let live: [Double]
        let still: [Double]
        let rmse: Double
        let correlation: Double
    }

    enum Failure: Error, CustomStringConvertible {
        case still(String), live(String)
        var description: String {
            switch self {
            case .still(let m): return "still: \(m)"
            case .live(let m): return "live: \(m)"
            }
        }
    }

    // MARK: live side

    /// Decodes through `LiveFrameSource` and keeps the frames whose 0-based index is in `wanted`.
    /// `renderer` picks the ffmpeg chain or the Metal path; the source reports which one actually ran.
    static func liveFrames(path: String, width: Int, height: Int, fps: Double, rotation: Int,
                           frameCount: Int, wanted: ClosedRange<Int>, log: Bool = false,
                           look: ResolvedLook? = nil,
                           renderer: LiveFrameSource.Renderer = .ffmpeg,
                           maxWidth: Int = LiveFrameSource.previewMaxWidth, recovery: Double = 0)
        throws -> (frames: [Int: Image], geometry: LiveFrameSource.Geometry, ran: LiveFrameSource.Renderer) {
        let src = LiveFrameSource()
        src.renderer = renderer
        src.highlightRecovery = recovery
        let lock = NSLock()
        var raw: [Int: Data] = [:]
        var index = 0
        var done = false
        let keep = { (bytes: () -> Data) in
            lock.lock(); defer { lock.unlock() }
            if wanted.contains(index) { raw[index] = bytes() }
            index += 1
            if index > wanted.upperBound { done = true }
        }
        src.onFrame = { ptr, bytes in keep { Data(bytes: ptr, count: bytes) } }
        src.onPixelBuffer = { pb in keep { BGRA.read(pb) } }
        src.onEnd = { lock.lock(); done = true; lock.unlock() }
        src.onError = { m in lock.lock(); done = true; lock.unlock(); FileHandle.standardError.write(Data("live: \(m)\n".utf8)) }
        try src.start(path: path, width: width, height: height, fps: fps, rotationDegrees: rotation,
                      maxWidth: maxWidth, frameCount: frameCount, log: log, look: look)
        guard let geo = src.geometry else { throw Failure.live("no geometry") }
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            lock.lock(); let finished = done; lock.unlock()
            if finished { break }
            usleep(20_000)
        }
        src.stop()
        lock.lock(); defer { lock.unlock() }
        if raw.isEmpty { throw Failure.live("no frames in \(wanted) (decoded \(index)); \(src.lastLog)") }
        var frames: [Int: Image] = [:]
        for (i, data) in raw { frames[i] = image(bgra: data, width: geo.width, height: geo.height) }
        return (frames, geo, src.activeRenderer)
    }

    /// A user look from a `.cube` file, imported into a scratch library in the temporary directory — never
    /// `~/.mcvault/looks` — so a licensed LUT can be checked locally without a lasting copy. Call `cleanup`
    /// when done; it removes the scratch copy and its derived cube.
    static func scratchLook(_ path: String, output: DisplayEncoding?) throws
        -> (resolved: ResolvedLook, look: UserLook, library: LookLibrary, cleanup: () -> Void) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-lookcheck-\(UUID().uuidString)")
        let library = LookLibrary(root: base.appendingPathComponent("looks"))
        let cleanup = { try? FileManager.default.removeItem(at: base); LookTableCache.evict() }
        let outcomes = library.importFiles([URL(fileURLWithPath: path)])
        var entry: UserLook?
        switch outcomes.first?.kind {
        case .added(let l), .notAppleLog(let l): entry = l
        case .rejected(let why): cleanup(); throw Failure.live("\(path): \(why)")
        default: break
        }
        guard var look = entry else { cleanup(); throw Failure.live("\(path): not imported") }
        // A check of the cube itself: play it whatever its name says it was built for.
        if look.inputSpace != .appleLog { try library.setInputSpace(id: look.id, .appleLog) }
        if let output { try library.setOutput(id: look.id, output) }
        look = library.look(id: look.id) ?? look
        let resolved = ResolvedLook.resolve(.user(look.id), library: library)
        if let why = resolved.notice { cleanup(); throw Failure.live(why) }
        return (resolved, look, library, cleanup)
    }

    /// An RGB image as an 8-bit PNG (sRGB-tagged, which is how the app's untagged BGRA reaches a viewer).
    static func writePNG(_ img: Image, to url: URL) throws {
        var bytes = [UInt8](repeating: 255, count: img.width * img.height * 4)
        for p in 0 ..< img.width * img.height {
            for c in 0 ..< 3 { bytes[p * 4 + c] = UInt8(min(255, max(0, (img.px[p * 3 + c] * 255).rounded()))) }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: img.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw Failure.still("cannot encode \(url.path)") }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure.still("cannot write \(url.path)") }
    }

    /// Tightly packed ffmpeg-style `bgra` bytes as an RGB image.
    static func image(bgra data: Data, width: Int, height: Int) -> Image {
        var px = [Double](repeating: 0, count: width * height * 3)
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            for p in 0 ..< width * height {     // ffmpeg bgra: B, G, R, A
                px[p * 3] = Double(b[p * 4 + 2]) / 255
                px[p * 3 + 1] = Double(b[p * 4 + 1]) / 255
                px[p * 3 + 2] = Double(b[p * 4]) / 255
            }
        }
        return Image(width: width, height: height, px: px)
    }

    /// Highlight statistics of a rendered frame, on its 8-bit samples: the share of pixels with any channel
    /// at 255 and with all three at 255 (flat display white), and Rec.709 luma's peak and 99.9th percentile.
    static func whites(_ img: Image) -> (anyChannel: Double, allChannels: Double, peakLuma: Double, p999Luma: Double) {
        let n = img.width * img.height
        var any = 0, all = 0
        var luma = [Double](repeating: 0, count: n)
        for p in 0 ..< n {
            let r = img.px[p * 3], g = img.px[p * 3 + 1], b = img.px[p * 3 + 2]
            let at = [r, g, b].filter { $0 >= 1 }.count
            if at > 0 { any += 1 }
            if at == 3 { all += 1 }
            luma[p] = (0.2126 * r + 0.7152 * g + 0.0722 * b) * 255
        }
        luma.sort()
        return (Double(any) / Double(n), Double(all) / Double(n), luma.last ?? 0, luma[min(n - 1, n * 999 / 1000)])
    }

    // MARK: still side

    /// The still's samples as stored: 8 or 16 bits, RGB or RGBA, no colour conversion.
    static func readStill(_ path: String) throws -> Image {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let data = image.dataProvider?.data as Data?
        else { throw Failure.still("cannot decode \(path)") }
        let bpc = image.bitsPerComponent
        let comps = image.bitsPerPixel / bpc
        guard bpc == 8 || bpc == 16, comps >= 3 else {
            throw Failure.still("unsupported layout: \(bpc) bits x \(comps) components")
        }
        let alpha = image.alphaInfo
        let first = alpha == .first || alpha == .premultipliedFirst || alpha == .noneSkipFirst
        let offset = comps == 4 && first ? 1 : 0
        let little = image.bitmapInfo.contains(.byteOrder16Little)
        let stride = image.bytesPerRow
        let w = image.width, h = image.height
        var px = [Double](repeating: 0, count: w * h * 3)
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            for y in 0 ..< h {
                for x in 0 ..< w {
                    for c in 0 ..< 3 {
                        let s = (x * comps + offset + c)
                        let v: Double
                        if bpc == 8 {
                            v = Double(b[y * stride + s]) / 255
                        } else {
                            let at = y * stride + s * 2
                            let hi = little ? b[at + 1] : b[at], lo = little ? b[at] : b[at + 1]
                            v = Double(UInt16(hi) << 8 | UInt16(lo)) / 65535
                        }
                        px[(y * w + x) * 3 + c] = v
                    }
                }
            }
        }
        return Image(width: w, height: h, px: px)
    }

    /// The picture inside a letterbox/pillarbox: trims edge rows and columns that are black throughout.
    static func pictureBounds(_ img: Image, threshold: Double = 6.0 / 255) -> (x: Int, y: Int, w: Int, h: Int) {
        func colDark(_ x: Int) -> Bool {
            (0 ..< img.height).allSatisfy { y in (0 ..< 3).allSatisfy { img.px[(y * img.width + x) * 3 + $0] <= threshold } }
        }
        func rowDark(_ y: Int) -> Bool {
            (0 ..< img.width).allSatisfy { x in (0 ..< 3).allSatisfy { img.px[(y * img.width + x) * 3 + $0] <= threshold } }
        }
        var x0 = 0, x1 = img.width, y0 = 0, y1 = img.height
        while x0 < x1 - 1 && colDark(x0) { x0 += 1 }
        while x1 - 1 > x0 && colDark(x1 - 1) { x1 -= 1 }
        while y0 < y1 - 1 && rowDark(y0) { y0 += 1 }
        while y1 - 1 > y0 && rowDark(y1 - 1) { y1 -= 1 }
        return (x0, y0, x1 - x0, y1 - y0)
    }

    static func crop(_ img: Image, x: Int, y: Int, w: Int, h: Int) -> Image {
        var px = [Double](repeating: 0, count: w * h * 3)
        for row in 0 ..< h {
            let src = ((y + row) * img.width + x) * 3
            for i in 0 ..< w * 3 { px[row * w * 3 + i] = img.px[src + i] }
        }
        return Image(width: w, height: h, px: px)
    }

    /// Clockwise rotation by a multiple of 90, matching ffmpeg's transpose=1 (90) / transpose=2 (270).
    static func rotate(_ img: Image, clockwise degrees: Int) -> Image {
        let d = ((degrees % 360) + 360) % 360
        guard d != 0 else { return img }
        let w = d == 180 ? img.width : img.height
        let h = d == 180 ? img.height : img.width
        var px = [Double](repeating: 0, count: w * h * 3)
        for y in 0 ..< h {
            for x in 0 ..< w {
                let (sx, sy): (Int, Int)
                switch d {
                case 90: (sx, sy) = (y, img.height - 1 - x)
                case 180: (sx, sy) = (img.width - 1 - x, img.height - 1 - y)
                default: (sx, sy) = (img.width - 1 - y, x)
                }
                for c in 0 ..< 3 { px[(y * w + x) * 3 + c] = img.px[(sy * img.width + sx) * 3 + c] }
            }
        }
        return Image(width: w, height: h, px: px)
    }

    /// Area-weighted resample (exact box average for integer ratios, fractional overlap otherwise), so
    /// both sides reach the comparison grid by the same, mean-preserving operation.
    static func resample(_ img: Image, width w: Int, height h: Int) -> Image {
        func weights(_ n: Int, _ m: Int) -> [[(Int, Double)]] {
            let s = Double(n) / Double(m)
            return (0 ..< m).map { o in
                let a = Double(o) * s, b = Double(o + 1) * s
                var row: [(Int, Double)] = []
                for i in Int(a.rounded(.down)) ..< min(n, Int(b.rounded(.up))) {
                    let wgt = min(b, Double(i + 1)) - max(a, Double(i))
                    if wgt > 0 { row.append((i, wgt / s)) }
                }
                return row
            }
        }
        let wx = weights(img.width, w), wy = weights(img.height, h)
        var tmp = [Double](repeating: 0, count: w * img.height * 3)          // horizontal pass
        for y in 0 ..< img.height {
            for x in 0 ..< w {
                for (i, wgt) in wx[x] {
                    for c in 0 ..< 3 { tmp[(y * w + x) * 3 + c] += img.px[(y * img.width + i) * 3 + c] * wgt }
                }
            }
        }
        var out = [Double](repeating: 0, count: w * h * 3)                   // vertical pass
        for y in 0 ..< h {
            for (j, wgt) in wy[y] {
                for i in 0 ..< w * 3 { out[y * w * 3 + i] += tmp[j * w * 3 + i] * wgt }
            }
        }
        return Image(width: w, height: h, px: out)
    }

    /// Two renderings of the same frame on the same grid, in 8-bit levels: per-channel mean signed
    /// difference, mean and max absolute difference, and the fraction of samples more than 2 levels apart.
    static func pixelDiff(_ a: Image, _ b: Image) -> (mean: [Double], meanAbs: Double, maxAbs: Double, over2: Double) {
        var mean = [0.0, 0.0, 0.0]
        var abs_ = 0.0, maxAbs = 0.0, over = 0
        let n = a.width * a.height
        for i in 0 ..< n * 3 {
            let d = (a.px[i] - b.px[i]) * 255
            mean[i % 3] += d
            abs_ += abs(d)
            maxAbs = max(maxAbs, abs(d))
            if abs(d) > 2.5 { over += 1 }
        }
        return (mean.map { $0 / Double(n) }, abs_ / Double(n * 3), maxAbs.rounded(), Double(over) / Double(n * 3))
    }

    /// Means, rmse over all samples, and Pearson correlation of luma (structure: are these the same
    /// picture, aligned?). Both images must already share a grid.
    static func compare(_ live: Image, _ still: Image) -> Comparison {
        let n = live.width * live.height
        var se = 0.0
        for i in 0 ..< n * 3 { let d = live.px[i] - still.px[i]; se += d * d }
        func luma(_ img: Image, _ p: Int) -> Double {
            0.2126 * img.px[p * 3] + 0.7152 * img.px[p * 3 + 1] + 0.0722 * img.px[p * 3 + 2]
        }
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
        for p in 0 ..< n {
            let a = luma(live, p), b = luma(still, p)
            sa += a; sb += b; saa += a * a; sbb += b * b; sab += a * b
        }
        let nn = Double(n)
        let cov = sab / nn - sa / nn * sb / nn
        let va = saa / nn - sa * sa / nn / nn, vb = sbb / nn - sb * sb / nn / nn
        return Comparison(live: live.mean(), still: still.mean(), rmse: (se / Double(n * 3)).squareRoot(),
                          correlation: cov / max(1e-12, (va * vb).squareRoot()))
    }
}
