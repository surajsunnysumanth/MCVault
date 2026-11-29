import Foundation
import MCRAWCore

/// How much of a frame the standard look clips to display white, measured on the decoder's own output.
///
/// One frame straight off `mcraw4vulkan pipe`, converted exactly as the Metal shader converts it (BT.2020
/// NCL video range, swscale's 255/256 gain) but without the clamps, then through Apple Log to scene-linear
/// Rec.709. A pixel is "at display white" when any channel is >= 1.0 there: the CST's OETF clips it.
enum HighlightSurvey {
    struct Stats {
        var pixels = 0
        var yMax = 0
        /// Y above 12-bit video white (3760): stored past the declared white, the decoder's headroom.
        var superWhite = 0
        /// Any R'G'B' channel past 1.0: clipped by the rgb48 stage before the cube.
        var logOver = 0
        /// Any linear Rec.709 channel >= 1.0: display white under the standard look.
        var displayWhite = 0
        var linearMax = 0.0

        func pct(_ n: Int) -> Double { pixels > 0 ? Double(n) / Double(pixels) * 100 : 0 }
    }

    /// Reads frame `frame` (0-based) of the clip and measures every `stride`-th pixel on both axes.
    static func measure(path: String, width: Int, height: Int, frame: Int, stride: Int = 4) throws -> Stats {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-hl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/local/bin/mcraw4vulkan")
        p.arguments = ["pipe", "--gpu", path]
        p.currentDirectoryURL = work
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        defer { p.terminate(); p.waitUntilExit() }
        let planeWords = width * height
        let frameBytes = planeWords * 6
        let handle = out.fileHandleForReading
        var data = Data()
        for _ in 0 ... frame {
            data = handle.readData(ofLength: frameBytes)
            guard data.count == frameBytes else { throw LookCheck.Failure.live("short read at frame \(frame)") }
        }
        var s = Stats()
        data.withUnsafeBytes { raw in
            let w = raw.bindMemory(to: UInt16.self)
            for y in Swift.stride(from: 0, to: height, by: stride) {
                for x in Swift.stride(from: 0, to: width, by: stride) {
                    let i = y * width + x
                    let yc = Int(UInt16(littleEndian: w[i]))
                    let cb = Double(UInt16(littleEndian: w[planeWords + i]))
                    let cr = Double(UInt16(littleEndian: w[2 * planeWords + i]))
                    let Y = (Double(yc) - 256) / 3504, Cb = (cb - 2048) / 3584, Cr = (cr - 2048) / 3584
                    let rgb = [Y + 1.4746 * Cr,
                               Y - (0.0593 * 1.8814 / 0.6780) * Cb - (0.2627 * 1.4746 / 0.6780) * Cr,
                               Y + 1.8814 * Cb].map { max(0, $0 * 255 / 256) }
                    let lin = StandardLook.linear709(rgb)
                    let peak = lin.max()!
                    s.pixels += 1
                    s.yMax = max(s.yMax, yc)
                    if yc > 3760 { s.superWhite += 1 }
                    if rgb.contains(where: { $0 > 1 }) { s.logOver += 1 }
                    if peak >= 1 { s.displayWhite += 1 }
                    s.linearMax = max(s.linearMax, peak)
                }
            }
        }
        return s
    }
}
