import Foundation
import simd

/// A small copy of one frame as the decoder delivered it, before any grade: what Auto and the grey picker read.
/// Reading the graded picture instead would make each press depend on the one before.
public struct FrameSample: Sendable {
    /// The grid, upright as the player shows it.
    public let width: Int
    public let height: Int
    /// Scene-linear BT.2020, 1 = diffuse white, row by row.
    public let pixels: [SIMD3<Double>]

    public init(width: Int, height: Int, pixels: [SIMD3<Double>]) {
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// The average around a point (0…1 on each axis, from the top left): about 1.5% of the picture's long side across,
    /// so sensor noise or one odd pixel does not decide.
    public func average(at x: Double, _ y: Double) -> SIMD3<Double>? {
        guard width > 0, height > 0, (0 ... 1).contains(x), (0 ... 1).contains(y) else { return nil }
        let cx = min(width - 1, Int(x * Double(width))), cy = min(height - 1, Int(y * Double(height)))
        let r = max(1, max(width, height) / 130)
        var sum = SIMD3<Double>.zero, n = 0.0
        for j in max(0, cy - r) ... min(height - 1, cy + r) {
            for i in max(0, cx - r) ... min(width - 1, cx + r) { sum += pixels[j * width + i]; n += 1 }
        }
        return sum / n
    }
}

/// Where on the picture a click in the viewer lands.
public enum PicturePoint {
    /// 0…1 on each axis from the picture's top left; nil outside it. `focus` is the picture point at the middle of
    /// the frame, `size` the picture as drawn.
    public static func at(_ click: CGPoint, frame: CGSize, size: CGSize, focus: CGPoint) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let p = CGPoint(x: focus.x + (click.x - frame.width / 2) / size.width,
                        y: focus.y + (click.y - frame.height / 2) / size.height)
        return (0 ... 1).contains(p.x) && (0 ... 1).contains(p.y) ? p : nil
    }
}

/// Where a player leaves the samples of its last few frames, by number: the decoder runs a little ahead of the
/// screen, and the picker must read the frame that is showing. Codes only while playing, which costs a fraction of
/// a millisecond a frame; they become light when somebody asks.
public final class FrameTap: @unchecked Sendable {
    static let longSide = 320
    private let lock = NSLock()
    static let kept = 6
    private struct Held {
        let frame: Int, codes: [UInt16], grid: (w: Int, h: Int, rotation: Int), input: DirectLogCST.Profile?
    }
    private var held: [Held] = []

    public init() {}

    /// `planes` is a renderer slot's memory: three tight 16-bit planes, unrotated.
    func take(_ planes: UnsafeRawPointer, width: Int, height: Int, rotation: Int, input: DirectLogCST.Profile?, frame: Int) {
        let block = max(1, (max(width, height) + Self.longSide - 1) / Self.longSide)
        let w = max(1, width / block), h = max(1, height / block), far = block / 2
        let p = planes.assumingMemoryBound(to: UInt16.self), plane = width * height
        var out = [UInt16](repeating: 0, count: w * h * 3)
        out.withUnsafeMutableBufferPointer { o in
            for c in 0 ..< 3 {
                let s = p + c * plane
                for j in 0 ..< h {
                    let a = s + j * block * width, b = a + far * width
                    for i in 0 ..< w {
                        let x = i * block
                        o[(j * w + i) * 3 + c] = UInt16((UInt32(a[x]) + UInt32(a[x + far]) + UInt32(b[x]) + UInt32(b[x + far]) + 2) / 4)
                    }
                }
            }
        }
        lock.lock(); defer { lock.unlock() }
        held.append(Held(frame: frame, codes: out, grid: (w, h, rotation), input: input))
        if held.count > Self.kept { held.removeFirst() }
    }

    /// A frame as light: the numbered one, or the newest. Nil when it is not here. Takes some 10 ms, so not for the
    /// main thread.
    public func sample(frame: Int? = nil) -> FrameSample? {
        lock.lock()
        let found = frame.map { n in held.last { $0.frame == n } } ?? held.last
        lock.unlock()
        guard let found else { return nil }
        let (codes, grid, input) = (found.codes, found.grid, found.input)
        let turned = grid.rotation % 180 != 0
        let w = turned ? grid.h : grid.w, h = turned ? grid.w : grid.h
        var pixels = [SIMD3<Double>](repeating: .zero, count: w * h)
        for y in 0 ..< h {
            for x in 0 ..< w {
                let (i, j): (Int, Int) = switch grid.rotation {
                case 90: (y, grid.h - 1 - x)
                case 180: (grid.w - 1 - x, grid.h - 1 - y)
                case 270: (grid.w - 1 - y, x)
                default: (x, y)
                }
                let k = (j * grid.w + i) * 3
                pixels[y * w + x] = Self.light(SIMD3(Double(codes[k]), Double(codes[k + 1]), Double(codes[k + 2])), input)
            }
        }
        return FrameSample(width: w, height: h, pixels: pixels)
    }

    /// As the shader reads a plane sample (`sourceRGB`, `toScene`).
    static func light(_ c: SIMD3<Double>, _ input: DirectLogCST.Profile?) -> SIMD3<Double> {
        if let input { return input.sceneLinear(SIMD3(c.z, c.x, c.y) / MovieDecode.whiteCode) }
        let y = (c.x - 256) / 3504, cb = (c.y - 2048) / 3584, cr = (c.z - 2048) / 3584
        let v = SIMD3(y + 1.4746 * cr, y - (0.0593 * 1.8814 / 0.6780) * cb - (0.2627 * 1.4746 / 0.6780) * cr, y + 1.8814 * cb) * (255.0 / 256)
        return SIMD3(AppleLog.toLinear(v.x), AppleLog.toLinear(v.y), AppleLog.toLinear(v.z))
    }
}

/// Auto white balance, auto exposure and the grey picker. Each answers with ordinary slider values, so what it did
/// can be seen and changed, and is stored, copied and exported like any other grade.
public enum AutoGrade {
    public struct White: Equatable, Sendable {
        public var temperature: Double
        public var tint: Double
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case tooDark, clipped, tooColourful, nothingNeutral

        public var description: String {
            switch self {
            case .tooDark: "That spot is too dark to judge. Pick a brighter grey."
            case .clipped: "That spot is blown out, so its colour is lost. Pick a grey that is not."
            case .tooColourful: "That spot is too colourful to be a grey. Pick something white or grey."
            case .nothingNeutral: "Nothing in this frame looks grey enough to judge by. Try another frame, or pick a grey yourself."
            }
        }
    }

    /// Below this light a channel is mostly noise (about 6 stops under mid grey).
    static let darkest = 0.003

    static func isClipped(_ p: SIMD3<Double>, colour: CameraColour?, input: DirectLogCST.Profile?) -> Bool {
        if let colour { return (colour.bt2020ToCamera * p).max() > 0.85 }
        return p.max() > (input?.ceiling ?? AppleLog.toLinear(1)) * 0.6 || GradePipeline.clippedByColour(p) > 0.3
    }

    /// Which of a frame's pixels have lost a channel. A movie does not say where its sensor clipped, which can be far
    /// under the log's ceiling, but green goes first, so blown sky and windows turn magenta once the phone has
    /// balanced them: bright, with red and blue both over green.
    static func clipped(_ frame: FrameSample, colour: CameraColour?, input: DirectLogCST.Profile?) -> [Bool] {
        let all = frame.pixels.map { isClipped($0, colour: colour, input: input) }
        guard colour == nil, !frame.pixels.isEmpty else { return all }
        let greens = frame.pixels.map(\.y).sorted()
        let bright = greens[greens.count * 999 / 1000] * 0.3
        return zip(all, frame.pixels).map { $0 || ($1.y > bright && min($1.x, $1.z) > $1.y * 1.08) }
    }

    // MARK: the grey picker

    /// The temperature and tint under which `pixel` (decoder light, ungraded) comes out grey. Exact for a raw clip:
    /// the pixel's own camera values are the neutral the raw is developed for.
    public static func white(grey pixel: SIMD3<Double>, colour: CameraColour?, input: DirectLogCST.Profile? = nil) throws -> White {
        guard pixel.max() > darkest, pixel.min() > 0 else { throw Failure.tooDark }
        guard !isClipped(pixel, colour: colour, input: input) else { throw Failure.clipped }
        let found: White
        if let colour {
            let camera = colour.bt2020ToCamera * pixel
            guard camera.min() > 0, let w = colour.solve(neutral: camera / camera.max()) else { throw Failure.tooColourful }
            found = White(temperature: w.temperature, tint: w.tint)
        } else {
            // The inverse of `genericWhiteBalance`, which shifts D65 by the slider's move from its nominal setting.
            let xyz = CameraColour.xyzD65ToBT2020.inverse * pixel
            let xy = SIMD2(xyz.x, xyz.y) / (xyz.x + xyz.y + xyz.z)
            let at = xy - CameraColour.d65 + CameraColour.xy(temperature: GradePipeline.nominalTemperature, tint: 0)
            guard let w = CameraColour.temperatureTint(at) else { throw Failure.tooColourful }
            found = White(temperature: w.temperature, tint: w.tint)
        }
        guard Grade.temperatureRange.contains(found.temperature), Grade.tintRange.contains(found.tint) else { throw Failure.tooColourful }
        return found
    }

    // MARK: auto white balance

    /// The light a frame was shot under, judged by what in it could be grey.
    ///
    /// Every pixel is asked which light would make it grey. Real greys agree with each other, whatever the scene's
    /// colours do, so the answer is where the votes pile up, not their average: a lawn or a red wall votes for lights
    /// that do not exist, or for nothing in particular. The camera's own choice weighs in, because it is usually near,
    /// but gives way to enough greys that disagree.
    public static func white(of frame: FrameSample, colour: CameraColour?, input: DirectLogCST.Profile? = nil) throws -> White {
        let origin = colour?.asShot.xy ?? CameraColour.xy(temperature: GradePipeline.nominalTemperature, tint: 0)
        guard let start = CameraColour.temperatureTint(origin),
              let adapt = CameraColour.bradford(from: CameraColour.d65, to: origin) else { throw Failure.nothingNeutral }
        let toLight = adapt * CameraColour.xyzD65ToBT2020.inverse

        struct Vote { var mired: Double, tint: Double, weight: Double, pixel: SIMD3<Double> }
        var votes: [Vote] = []
        // A white wall is only five times brighter than mid grey, so anything far over the frame's average is a sky, a
        // window or a lamp: a light, not a thing the light falls on, and no guide to what is grey.
        let average = exp2(frame.pixels.reduce(0) { $0 + log2(max($1.y, 1e-4)) } / Double(max(1, frame.pixels.count)))
        for (p, lost) in zip(frame.pixels, clipped(frame, colour: colour, input: input))
            where !lost && p.min() > 0 && p.max() > darkest && p.y < average * 8 {
            let xyz = toLight * p
            guard let t = CameraColour.temperatureTint(SIMD2(xyz.x, xyz.y) / (xyz.x + xyz.y + xyz.z)) else { continue }
            let mired = 1e6 / t.temperature
            guard (miredLow ..< miredHigh).contains(mired), abs(t.tint) < tintLimit else { continue }
            // Brighter pixels are cleaner and more often the white things, but a lamp should not outvote a room.
            votes.append(Vote(mired: mired, tint: t.tint, weight: pow(min(1, p.max()), 0.5), pixel: p / p.max()))
        }
        guard votes.count > max(50, frame.pixels.count / 100) else { throw Failure.nothingNeutral }

        let mBins = Int((miredHigh - miredLow) / miredStep), tBins = Int(2 * tintLimit / tintStep)
        var count = [Double](repeating: 0, count: mBins * tBins)
        for v in votes {
            count[Int((v.tint + tintLimit) / tintStep) * mBins + Int((v.mired - miredLow) / miredStep)] += v.weight
        }
        count = blur(blur(count, mBins, tBins, stride: 1, sigma: 2), mBins, tBins, stride: mBins, sigma: 1.5)
        let m0 = 1e6 / start.temperature
        var best = (at: 0, score: -1.0)
        for i in count.indices {
            let m = miredLow + (Double(i % mBins) + 0.5) * miredStep, t = -tintLimit + (Double(i / mBins) + 0.5) * tintStep
            let dm = (m - m0) / 60, dt = (t - start.tint) / 18
            let score = count[i] / (1 + dm * dm + dt * dt)
            if score > best.score { best = (i, score) }
        }

        // Settle on the middle of that pile, then solve for its colour exactly as the picker does.
        var m = miredLow + (Double(best.at % mBins) + 0.5) * miredStep, t = -tintLimit + (Double(best.at / mBins) + 0.5) * tintStep
        var grey = SIMD3<Double>.zero
        for _ in 0 ..< 8 {
            var sum = 0.0, sm = 0.0, st = 0.0
            grey = .zero
            for v in votes {
                let a = (v.mired - m) / 18, b = (v.tint - t) / 9
                let d = a * a + b * b
                guard d < 4 else { continue }
                let w = v.weight * exp(-d / 2)
                sum += w; sm += w * v.mired; st += w * v.tint; grey += v.pixel * w
            }
            guard sum > 0 else { throw Failure.nothingNeutral }
            grey /= sum
            let moved = abs(sm / sum - m) + abs(st / sum - t)
            m = sm / sum; t = st / sum
            if moved < 0.05 { break }
        }
        return try white(grey: grey * 0.5, colour: colour, input: input)
    }

    private static let miredLow = 85.0, miredHigh = 500.0, miredStep = 5.0
    private static let tintLimit = 60.0, tintStep = 4.0

    private static func blur(_ a: [Double], _ w: Int, _ h: Int, stride: Int, sigma: Double) -> [Double] {
        let r = Int((sigma * 3).rounded(.up)), k = (-r ... r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let along = stride == 1 ? w : h
        var out = a
        for i in a.indices {
            let at = stride == 1 ? i % w : i / w
            var s = 0.0
            for d in -r ... r where (0 ..< along).contains(at + d) { s += a[i + d * stride] * k[d + r] }
            out[i] = s
        }
        return out
    }

    // MARK: auto exposure

    /// Stops that put the picture's middle tones at a normal brightness, under the grade's white balance and base.
    ///
    /// Not all the way: a night street should not become a grey afternoon, nor snow a grey field, so a frame far from
    /// normal moves only part of the distance. Brightening stops before the bright parts of the picture are lost;
    /// the raw base's shoulder leaves more room for that than the standard one, which clips. What is blown already has
    /// no say: a window or a white sky should not keep the room dark.
    public static func exposure(of frame: FrameSample, grade: Grade, colour: CameraColour?, input: DirectLogCST.Profile? = nil) throws -> Double {
        var g = Grade()
        g.base = .standard                      // light in, light out: no shoulder in the way
        g.temperature = grade.temperature; g.tint = grade.tint
        let balance = GradePipeline(grade: g, colour: colour, input: input)
        var light: [Double] = [], sum = 0.0, weights = 0.0
        light.reserveCapacity(frame.pixels.count)
        var lost = clipped(frame, colour: colour, input: input)
        if lost.filter({ $0 }).count > lost.count * 2 / 3 { lost = lost.map { _ in false } }
        for j in 0 ..< frame.height {
            for i in 0 ..< frame.width where !lost[j * frame.width + i] {
                let v = max(simd_dot(GradePipeline.luma, balance.evaluate(linear: frame.pixels[j * frame.width + i])), 1e-4)
                light.append(v)
                // The subject is more often near the middle than in a corner.
                let x = (Double(i) + 0.5) / Double(frame.width) * 2 - 1, y = (Double(j) + 0.5) / Double(frame.height) * 2 - 1
                let w = 1 / (1 + x * x + y * y)
                sum += w * log2(v); weights += w
            }
        }
        guard weights > 0 else { throw Failure.nothingNeutral }
        light.sort()
        let bright = light[min(light.count - 1, light.count * 99 / 100)]
        let off = log2(normal) - sum / weights
        guard bright > darkest else { throw Failure.tooDark }
        var ev = off > 0 ? off * 0.65 : off * 0.5
        if ev > 0 { ev = max(0, min(ev, log2((grade.base == .raw ? 4.0 : 1.0) / bright))) }
        return (min(3, max(-2, ev)) * 20).rounded() / 20
    }

    /// The average (in stops) of a well-exposed picture: an 18% grey card.
    static let normal = 0.18
}

// MARK: - A clip that is not playing

extension AutoGrade {
    /// One frame of a clip as the decoder gives it, for Auto on clips nobody has open: the poster's frame, so the
    /// thumbnail shows what was judged. Runs a decoder, so one at a time; nil when the clip cannot be read.
    public static func frame(of r: PosterGenerator.Request, isCancelled: () -> Bool = { false }) -> FrameSample? {
        guard FileManager.default.fileExists(atPath: r.path) else { return nil }
        let src = LiveFrameSource(), tap = FrameTap(), done = DispatchSemaphore(value: 0)
        src.renderer = .metal
        src.wantsMovieSound = false
        src.tap = tap
        src.onPixelBuffer = { _ in done.signal() }
        src.onFrame = { _, _ in done.signal() }
        src.onEnd = { done.signal() }
        src.onError = { _ in done.signal() }
        guard (try? src.start(path: r.path, width: r.width, height: r.height, fps: r.fps, rotationDegrees: r.rotation,
                              frameCount: 0, startFrame: PosterGenerator.posterFrame(r), input: r.input)) != nil else { return nil }
        defer { src.stop() }
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, !isCancelled() {
            if done.wait(timeout: .now() + 0.1) == .success { return tap.sample() }
        }
        return nil
    }

    /// `grade` with Auto's white balance and exposure in it and everything else as it was. With nothing grey to judge
    /// by, the white balance stays and `balanced` is false. Throws when the frame is too dark to judge at all.
    public static func apply(to grade: Grade, frame: FrameSample, colour: CameraColour?,
                             input: DirectLogCST.Profile? = nil) throws -> (grade: Grade, balanced: Bool) {
        var g = grade, balanced = false
        if let w = try? white(of: frame, colour: colour, input: input) {
            g.temperature = w.temperature; g.tint = w.tint; balanced = true
        }
        g.exposure = try exposure(of: frame, grade: g, colour: colour, input: input)
        return (g.clamped(), balanced)
    }
}
