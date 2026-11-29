// Score an image at four rotations and report which one looks upright, using signals that
// only exist in a correctly-oriented image: readable text lines and upright faces.
// No window, no focus, no GUI.
import AppKit
import CoreGraphics
import Foundation
import Vision

// Rotate clockwise by turns*90. CG's positive rotation is counter-clockwise, hence the negation.
func rotate(_ src: CGImage, turns: Int) -> CGImage? {
    let t = ((turns % 4) + 4) % 4
    if t == 0 { return src }
    let w = src.width
    let h = src.height
    let swap = (t % 2 == 1)
    let nw = swap ? h : w
    let nh = swap ? w : h
    guard let ctx = CGContext(data: nil, width: nw, height: nh,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.translateBy(x: CGFloat(nw) / 2.0, y: CGFloat(nh) / 2.0)
    ctx.rotate(by: -CGFloat(t) * .pi / 2.0)
    ctx.translateBy(x: -CGFloat(w) / 2.0, y: -CGFloat(h) / 2.0)
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()
}

struct Score {
    let turns: Int
    let chars: Int
    let textConf: Double
    let lines: Int
    let faces: Int
    let faceConf: Double

    // Text only counts when it is actually legible; a face that a detector finds upright is a
    // stronger signal than a glyph it thinks it half-sees.
    var total: Double {
        Double(chars) * 0.04 + textConf * 1.6 + Double(lines) * 0.3
            + Double(faces) * 4.0 + faceConf * 2.0
    }
}

func score(_ img: CGImage, turns: Int) -> Score {
    let text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.usesLanguageCorrection = true
    let faces = VNDetectFaceRectanglesRequest()
    let handler = VNImageRequestHandler(cgImage: img, options: [:])
    do { try handler.perform([text, faces]) } catch { }

    var chars = 0
    var conf = 0.0
    let obs = text.results ?? []
    for o in obs {
        guard let c = o.topCandidates(1).first else { continue }
        chars += c.string.trimmingCharacters(in: .whitespacesAndNewlines).count
        conf += Double(c.confidence)
    }
    var faceConf = 0.0
    let fobs = faces.results ?? []
    for f in fobs { faceConf += Double(f.confidence) }
    return Score(turns: turns, chars: chars, textConf: conf, lines: obs.count,
                 faces: fobs.count, faceConf: faceConf)
}

func load(_ path: String) -> CGImage? {
    if path.lowercased().hasSuffix(".ppm") {
        return loadPPM(path)
    }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

// Minimal binary P6 reader: dumpframes writes 16-bit PPM, which ImageIO will not open.
func loadPPM(_ path: String) -> CGImage? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
    var idx = 0
    var fields: [String] = []
    var buf = [UInt8]()
    while fields.count < 4 && idx < data.count {
        let b = data[idx]
        if b == 0x23 { // '#'
            while idx < data.count && data[idx] != 0x0A { idx += 1 }
            continue
        }
        if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
            if !buf.isEmpty { fields.append(String(decoding: buf, as: UTF8.self)); buf.removeAll() }
            idx += 1
            continue
        }
        buf.append(b)
        idx += 1
    }
    if !buf.isEmpty && fields.count < 4 { fields.append(String(decoding: buf, as: UTF8.self)) }
    guard fields.count >= 4, fields[0] == "P6",
          let w = Int(fields[1]), let h = Int(fields[2]), let maxv = Int(fields[3]) else { return nil }
    let bytesPerSample = maxv > 255 ? 2 : 1
    let needed = w * h * 3 * bytesPerSample
    // PPM allows any amount of whitespace after maxval; align from the end of the file instead
    // of guessing how many bytes the header consumed.
    let start = data.count - needed
    guard start > 0, start >= idx - 8 else { return nil }
    let src = [UInt8](data[start ..< start + needed])
    // Downscale to a sane size for Vision: full 4080x3060 frames are slow to rotate.
    var rgb = [UInt8](repeating: 0, count: w * h * 3)
    if bytesPerSample == 2 {
        for i in 0 ..< (w * h * 3) { rgb[i] = src[i * 2] } // big-endian high byte
    } else {
        rgb = src
    }
    guard let provider = CGDataProvider(data: Data(rgb) as CFData) else { return nil }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24,
                   bytesPerRow: w * 3, space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

let args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty else {
    print("usage: orient <image> [more images...]   (prints the rotation that looks upright)")
    exit(2)
}

let json = args.contains("--json")
for path in args where !path.hasPrefix("--") {
    guard let base = load(path) else {
        print("\(path)\tUNREADABLE")
        continue
    }
    // Work at a modest size: Vision does not need full resolution and rotation gets expensive.
    let maxSide = 1000.0
    let scale = min(1.0, maxSide / Double(max(base.width, base.height)))
    let w = Int(Double(base.width) * scale)
    let h = Int(Double(base.height) * scale)
    guard let small = rotate(base, turns: 0)?.resized(to: w, height: h) ?? base.resized(to: w, height: h) else {
        print("\(path)\tRESIZE_FAILED")
        continue
    }

    var scores: [Score] = []
    for t in [0, 90, 180, 270] {
        guard let r = rotate(small, turns: t / 90) else { continue }
        scores.append(score(r, turns: t))
    }
    let best = scores.max { $0.total < $1.total }
    let sorted = scores.sorted { $0.total > $1.total }
    let margin = sorted.count > 1 ? sorted[0].total - sorted[1].total : 0

    if json {
        let dict: [String: Any] = [
            "path": path,
            "best": best?.turns ?? -1,
            "margin": margin,
            "scores": scores.map { ["turns": $0.turns, "total": $0.total, "chars": $0.chars,
                                    "lines": $0.lines, "faces": $0.faces] }
        ]
        if let d = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
           let s = String(data: d, encoding: .utf8) { print(s) }
    } else {
        let name = (path as NSString).lastPathComponent
        print("\(name)  best=\(best?.turns ?? -1)°  margin=\(String(format: "%.1f", margin))")
        for s in scores {
            print(String(format: "   %4d°  total=%6.1f  chars=%4d  lines=%2d  faces=%d",
                         s.turns, s.total, s.chars, s.lines, s.faces))
        }
    }
}

extension CGImage {
    func resized(to w: Int, height h: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
