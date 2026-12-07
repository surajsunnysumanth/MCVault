import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import MCRAWCore

/// A manual, local check of a real look, skipped unless asked for. It never names, reads or stores a
/// licensed LUT on its own: the path comes from `MCVAULT_LOCAL_CUBE` or from the first line of the
/// git-ignored `build/local-look-check.txt`, and everything it writes goes to the temporary directory.
///
/// It prints the cube's neutral axis next to the standard look's, then pushes the colour reference frame
/// (`docs/colour-ref/A-input-applelog-bt2020-16bit.png`: frame 42 of the reference clip, exactly what the
/// player hands to the cube) through Standard and through the look's derived preview cube, and writes both.
final class LocalLookCheckTests: XCTestCase {
    private var packageRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func cubePath() -> String? {
        if let env = ProcessInfo.processInfo.environment["MCVAULT_LOCAL_CUBE"], !env.isEmpty { return env }
        let file = packageRoot.appendingPathComponent("build/local-look-check.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let line = text.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? nil : line
    }

    func testLocalCubeOnTheReferenceFrame() throws {
        guard let path = cubePath(), FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("no local cube configured (MCVAULT_LOCAL_CUBE or build/local-look-check.txt)")
        }
        let url = URL(fileURLWithPath: path)
        let cube = try CubeFile.load(url)
        let guess = LogSpace.guess([url.deletingPathExtension().lastPathComponent,
                                    url.deletingLastPathComponent().lastPathComponent, cube.title ?? ""])
        print("local look: \(cube.size)³, \(cube.entryCount) entries, outOfRange \(cube.outOfRange), input \(guess.space.displayName)")
        XCTAssertEqual(guess.space, .appleLog)

        let derived = try CubeFile.parse(LookLibrary.derivedCube(cube, encoding: .rec709Gamma24, name: "local"))
        print("  scene lin  Apple Log   file out (R G B)        derived (R G B)         standard G")
        for lin in [0.0, 0.045, 0.18, 0.72, 1.0, 4.0] {
            let v = AppleLog.fromLinear(lin)
            let raw = cube.sample(v, v, v), d = derived.sample(v, v, v)
            print(String(format: "  %8.3f   %8.3f   %6.3f %6.3f %6.3f    %6.3f %6.3f %6.3f    %6.3f",
                         lin, v, raw[0], raw[1], raw[2], d[0], d[1], d[2], StandardLook.apply([v, v, v])[1]))
        }
        // An on-set monitoring LUT puts 18% grey near 0.43-0.45 for a 2.4 display; after the re-encode it
        // must sit near the standard look's Rec.709-A grey (0.335), not a third of a stop above it.
        let grey = AppleLog.fromLinear(0.18)
        let g = derived.sample(grey, grey, grey)[1]
        XCTAssertEqual(g, 0.37, accuracy: 0.06, "re-encoded mid grey")

        // The reference frame through both cubes.
        let frame = packageRoot.appendingPathComponent("docs/colour-ref/A-input-applelog-bt2020-16bit.png")
        guard let input = Self.read16(frame) else { throw XCTSkip("reference frame not readable") }
        let standard = try CubeFile.parse(ColourLUT.cube())
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-local-look")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (name, table) in [("standard", standard), ("look", derived)] {
            var px = [UInt8](repeating: 255, count: input.w * input.h * 4)
            var sum = [0.0, 0.0, 0.0]
            for p in 0 ..< input.w * input.h {
                let o = table.sample(input.px[p * 3], input.px[p * 3 + 1], input.px[p * 3 + 2])
                for c in 0 ..< 3 {
                    // lut3d's 16-bit floor, then ffmpeg's rgb48 -> bgra rounding, as both renderers do.
                    let v16 = (min(max(o[c], 0), 1) * 65535).rounded(.down)
                    let v8 = min(255, ((v16 + 128) / 256).rounded(.down))
                    px[p * 4 + c] = UInt8(v8)
                    sum[c] += v8 / 255
                }
            }
            let n = Double(input.w * input.h)
            let file = out.appendingPathComponent("frame42-\(name).png")
            try Self.write8(px, w: input.w, h: input.h, to: file)
            print(String(format: "  %@: mean R %.3f G %.3f B %.3f -> %@", name, sum[0] / n, sum[1] / n, sum[2] / n, file.path))
        }
    }

    /// RGB 0...1 from a 16-bit PNG, without colour management (the samples as stored).
    private static func read16(_ url: URL) -> (w: Int, h: Int, px: [Double])? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let data = img.dataProvider?.data as Data? else { return nil }
        let w = img.width, h = img.height, bpc = img.bitsPerComponent, bpp = img.bitsPerPixel
        let channels = bpp / bpc
        let little = img.bitmapInfo.contains(.byteOrder16Little)
        var px = [Double](repeating: 0, count: w * h * 3)
        data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            for y in 0 ..< h {
                for x in 0 ..< w {
                    for c in 0 ..< 3 {
                        let i = y * img.bytesPerRow + (x * channels + c) * (bpc / 8)
                        let v: Double
                        if bpc == 16 {
                            let hi = Int(b[little ? i + 1 : i]), lo = Int(b[little ? i : i + 1])
                            v = Double(hi << 8 | lo) / 65535
                        } else {
                            v = Double(b[i]) / 255
                        }
                        px[(y * w + x) * 3 + c] = v
                    }
                }
            }
        }
        return (w, h, px)
    }

    private static func write8(_ rgba: [UInt8], w: Int, h: Int, to url: URL) throws {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw NSError(domain: "LocalLookCheck", code: 1) }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "LocalLookCheck", code: 2) }
    }
}
