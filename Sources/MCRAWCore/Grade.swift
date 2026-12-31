import Foundation
import simd

/// One clip's Develop settings. Stored per recording (content fingerprint), so copies share it.
///
/// Most controls are pointwise and compile, with the output transform and an optional look, into one 3D
/// table keyed by the decoder's Apple Log (`GradeCube`). Highlights, Shadows and Clarity are regional: they
/// read each pixel's neighbourhood, so they run on the GPU ahead of the table (`LocalTone`). `GradeRender`
/// builds both halves.
public struct Grade: Codable, Equatable, Hashable, Sendable {
    public static let currentVersion = 2

    /// Where the grade starts from.
    public enum Base: String, Codable, Sendable, CaseIterable {
        /// A raw developer's start: the standard look below the upper highlights, then a shoulder that rolls
        /// everything the camera recorded (up to Apple Log's ceiling) under display white instead of clipping it.
        case raw
        /// Apple Log to Rec.709 exactly as Resolve's conversion shows it, clipping 2.5 stops over grey.
        case standard
    }

    /// What gives the clip its colour.
    public enum Finish: String, Codable, Sendable, CaseIterable { case standard, look, film }

    public var version = Grade.currentVersion
    /// This clip's own choice. Nil follows the look the library plays. `lookID`, `lookStrength` and `film` stay when another
    /// is chosen, so that going back finds them as they were.
    public var finish: Finish?
    /// New grades start raw. Grades stored before there was a choice decode as `.standard`, so they keep the
    /// picture they were made on.
    public var base: Base = .raw
    /// White balance as the light's colour temperature, Kelvin. Nil is as shot.
    public var temperature: Double?
    /// DNG tint: positive magenta, negative green. Nil is as shot.
    public var tint: Double?
    /// Stops, −4…+4.
    public var exposure: Double = 0
    /// −100…+100.
    public var contrast: Double = 0
    /// −100…+100.
    public var highlights: Double = 0
    /// −100…+100.
    public var shadows: Double = 0
    /// −100…+100: the top of the range (display white and above), beyond what Highlights reaches.
    public var whites: Double = 0
    /// −100…+100: the bottom of the range, below what Shadows reaches.
    public var blacks: Double = 0
    /// −100…+100: every colour's distance from grey; −100 is monochrome.
    public var saturation: Double = 0
    /// −100…+100: like saturation, but weighted towards colours that are not already saturated.
    public var vibrance: Double = 0
    /// −100…+100: local contrast in the midtones; texture and edges against their surroundings.
    public var clarity: Double = 0
    /// 0…1. Neutralises colour in clipped highlights while the grade pulls them down (S2: the decoder leaves
    /// raw-clipped areas as a purple plateau that Exposure and Highlights would otherwise expose).
    public var neutraliseClipped: Double = 1
    /// `UserLook.id`, for `Finish.look`.
    public var lookID: String?
    /// 0…1, a mix between the standard look and `lookID`.
    public var lookStrength: Double = 1
    /// The film last chosen for this clip, for `Finish.film`.
    public var film: Film?

    /// The film this clip is seen through; nil is none.
    public var activeFilm: Film? { finish == .film ? film : nil }

    /// Without what is only remembered: two grades that are equal here give the same picture.
    public var active: Grade {
        var g = self
        if finish == .film, film == nil { g.finish = .standard }
        if finish == .look, lookID == nil { g.finish = .standard }
        if g.finish != .film { g.film = nil }
        if g.finish != .look { g.lookID = nil }
        if g.finish == .standard || g.finish == .film { g.lookStrength = 1 }
        return g
    }

    /// What is played and exported while the library plays the look `library` (nil: the standard one).
    public func resolved(library: String?) -> Grade {
        var g = self
        if g.finish == nil { g.finish = library == nil ? .standard : .look; g.lookID = library }
        return g.active
    }

    public init() {}

    public static let exposureRange = -4.0 ... 4.0
    public static let toneRange = -100.0 ... 100.0
    public static let temperatureRange = 2000.0 ... 12000.0
    public static let tintRange = -150.0 ... 150.0

    /// As shot: no edit, no look and no film of its own.
    public var isDefault: Bool {
        var g = active
        if g.finish == .standard { g.finish = nil }
        return g == Grade()
    }

    /// Nothing of this clip's own: it plays as the library does.
    public var followsLibrary: Bool { finish == nil && isDefault }

    /// Every value inside its range. Applied before storing and before building a cube.
    public func clamped() -> Grade {
        func c(_ v: Double, _ r: ClosedRange<Double>) -> Double { v.isFinite ? min(r.upperBound, max(r.lowerBound, v)) : 0 }
        var g = self
        g.temperature = temperature.flatMap { $0.isFinite ? c($0, Self.temperatureRange) : nil }
        g.tint = tint.flatMap { $0.isFinite ? c($0, Self.tintRange) : nil }
        g.exposure = c(exposure, Self.exposureRange)
        g.contrast = c(contrast, Self.toneRange)
        g.highlights = c(highlights, Self.toneRange)
        g.shadows = c(shadows, Self.toneRange)
        g.whites = c(whites, Self.toneRange)
        g.blacks = c(blacks, Self.toneRange)
        g.saturation = c(saturation, Self.toneRange)
        g.vibrance = c(vibrance, Self.toneRange)
        g.clarity = c(clarity, Self.toneRange)
        g.neutraliseClipped = c(neutraliseClipped, 0 ... 1)
        g.lookStrength = c(lookStrength, 0 ... 1)
        g.film = film?.clamped()
        return g
    }

    // A grade written by an older or newer build may lack keys; missing ones take their defaults.
    enum CodingKeys: String, CodingKey {
        case version, base, temperature, tint, exposure, contrast, highlights, shadows, whites, blacks, saturation
        case vibrance, clarity, neutraliseClipped, lookID, lookStrength, film, finish
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        base = try c.decodeIfPresent(Base.self, forKey: .base) ?? .standard
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        tint = try c.decodeIfPresent(Double.self, forKey: .tint)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
        whites = try c.decodeIfPresent(Double.self, forKey: .whites) ?? 0
        blacks = try c.decodeIfPresent(Double.self, forKey: .blacks) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        vibrance = try c.decodeIfPresent(Double.self, forKey: .vibrance) ?? 0
        clarity = try c.decodeIfPresent(Double.self, forKey: .clarity) ?? 0
        neutraliseClipped = try c.decodeIfPresent(Double.self, forKey: .neutraliseClipped) ?? 1
        lookID = try c.decodeIfPresent(String.self, forKey: .lookID)
        lookStrength = try c.decodeIfPresent(Double.self, forKey: .lookStrength) ?? 1
        // A film from a build that stores more than this one can read must not cost the clip its grade.
        film = try? c.decodeIfPresent(Film.self, forKey: .film)
        // Before there was a choice, a clip that had a film was seen through it.
        finish = (try? c.decodeIfPresent(Finish.self, forKey: .finish)) ?? (film == nil ? nil : .film)
    }

    /// Compact JSON, sorted keys, so equal grades store identical text.
    public func payload() throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return String(decoding: try e.encode(self), as: UTF8.self)
    }

    public static func decode(payload: String) throws -> Grade {
        try JSONDecoder().decode(Grade.self, from: Data(payload.utf8))
    }
}

// MARK: - The maths

/// Apple Log R'G'B' → graded Apple Log R'G'B', for one clip.
///
/// Order, per value:
///
///     Apple Log → scene linear BT.2020
///      → neutralise clipped highlights   (camera-space clip weight from the as-shot matrix; blend to grey)
///      → [local] highlights, shadows, clarity: a gain from the pixel's neighbourhood (`LocalTone`, GPU)
///      → white balance                   (raw re-develop: M(target) · M(as shot)⁻¹; Bradford without metadata)
///      → exposure                        (× 2^EV)
///      → tone on max(R,G,B), as screen lightness: contrast, [global] highlights, shadows, whites, blacks,
///        then the raw base's shoulder
///      → saturation and vibrance around BT.2020 luminance (greys never move)
///      → Apple Log
///
/// Neutralising runs first so its weight reads the decoder's own values, before any slider moves them.
/// `Stage.full` is everything pointwise (highlights and shadows as global curves, no clarity): the reference,
/// and the fallback where no GPU stage runs. `Stage.afterLocal` is what the table holds when `LocalTone` has
/// already neutralised and applied highlights, shadows and clarity.
extension Grade {
    /// This grade pasted onto a clip whose own grade is `target`. Without `whiteBalance` the target keeps
    /// its temperature and tint: clips shot under other light usually need their own.
    public func pasted(onto target: Grade, whiteBalance: Bool) -> Grade {
        var g = self
        if !whiteBalance {
            g.temperature = target.temperature
            g.tint = target.tint
        }
        return g.clamped()
    }
}

public struct GradePipeline: Sendable {
    public enum Stage: Sendable { case full, afterLocal }

    public let grade: Grade
    public let stage: Stage
    let whiteBalance: simd_double3x3?
    let toCamera: simd_double3x3?
    let neutralStrength: Double
    let gain: Double
    let highlights: Double, shadows: Double, contrast: Double, whites: Double, blacks: Double
    let saturation: Double, vibrance: Double
    let rolloff: Bool
    /// The neutralise strength the grade asks for, whichever stage applies it.
    let neutralRequested: Double
    /// Where the raw base's shoulder reaches display white: the source encoding's own ceiling.
    let shoulderWhite: Double
    /// A DirectLog movie: no sensor values left to weigh clipping in, so it is told by its colour.
    let neutraliseByColour: Bool

    /// `colour` is the clip's camera profile; nil (DirectLog, or a clip without a usable profile) uses a
    /// Bradford shift relative to a nominal 6500 K and leaves clipped highlights alone.
    /// `input` is a DirectLog clip's own log; nil is the decoder's Apple Log.
    /// `forFilm`: graded light for a film stock, which has a shoulder of its own and is given everything recorded.
    public init(grade: Grade, colour: CameraColour?, stage: Stage = .full, input: DirectLogCST.Profile? = nil, forFilm: Bool = false) {
        let g = grade.clamped()
        neutraliseByColour = input != nil
        shoulderWhite = input.map { (Self.screen($0.ceiling) - Self.shoulderKnee) / (1 - Self.shoulderKnee) }
            ?? Self.shoulderWhite
        self.grade = g
        self.stage = stage
        toCamera = colour?.bt2020ToCamera

        let asShotT = colour?.asShot.temperature ?? Self.nominalTemperature
        let asShotTint = colour?.asShot.tint ?? 0
        let t = g.temperature ?? asShotT, tint = g.tint ?? asShotTint
        if abs(t - asShotT) < 1e-9 && abs(tint - asShotTint) < 1e-9 {
            whiteBalance = nil
        } else if let colour {
            whiteBalance = colour.whiteBalance(temperature: t, tint: tint)
        } else {
            whiteBalance = Self.genericWhiteBalance(temperature: t, tint: tint)
        }

        gain = pow(2, g.exposure)
        let local = stage == .afterLocal
        highlights = local ? 0 : g.highlights / 100
        shadows = local ? 0 : g.shadows / 100
        rolloff = g.base == .raw && !forFilm
        contrast = g.contrast / 100
        whites = g.whites / 100
        blacks = g.blacks / 100
        saturation = g.saturation / 100
        vibrance = g.vibrance / 100
        // Full strength once the grade pulls highlights half a stop; zero at rest, so a default grade (and a
        // brightening one) leaves the decoder's highlights exactly as they were.
        // Highlights −100 brings display white down by about a stop and a half, Whites −100 by a little.
        // The raw base shows everything up to the ceiling, plateaus included, so it neutralises at rest.
        let pull = max(0, -g.exposure) + max(0, -g.highlights / 100) * 1.5 + max(0, -whites) * 0.5
        neutralRequested = colour == nil && input == nil ? 0 : g.neutraliseClipped * (rolloff || forFilm ? 1 : min(1, pull / 0.5))
        neutralStrength = local ? 0 : neutralRequested
    }

    static let nominalTemperature = 6500.0

    /// True when `evaluate` returns its input unchanged.
    public var isIdentity: Bool {
        whiteBalance == nil && gain == 1 && !hasTone && saturation == 0 && vibrance == 0 && neutralStrength == 0
    }

    var hasTone: Bool { highlights != 0 || shadows != 0 || contrast != 0 || whites != 0 || blacks != 0 || rolloff }

    public func evaluate(_ log: SIMD3<Double>) -> SIMD3<Double> {
        if isIdentity { return log }
        let lin = evaluate(linear: SIMD3(AppleLog.toLinear(log.x), AppleLog.toLinear(log.y), AppleLog.toLinear(log.z)))
        return SIMD3(AppleLog.fromLinear(lin.x), AppleLog.fromLinear(lin.y), AppleLog.fromLinear(lin.z))
    }

    /// The grade itself, scene-linear BT.2020 in and out, with no encoding and no ceiling on either side.
    public func evaluate(linear source: SIMD3<Double>) -> SIMD3<Double> {
        if isIdentity { return source }
        var lin = source
        if neutralStrength > 0 {
            let w = (neutraliseByColour ? Self.clippedByColour(lin)
                     : toCamera.map { Self.smoothstep(0.80, 1.0, ($0 * lin).max()) } ?? 0) * neutralStrength
            if w > 0 {
                let y = simd_dot(Self.luma, lin)
                lin += (SIMD3(repeating: y) - lin) * w
            }
        }
        if let whiteBalance { lin = whiteBalance * lin }
        lin *= gain
        if hasTone {
            // On the brightest channel, scaling all three by one ratio: lightness moves, hue does not.
            let peak = lin.max()
            if peak > 1e-9 {
                var x = tone(Self.screen(peak))
                if rolloff { x = Self.shoulder(x, white: shoulderWhite) }
                lin *= Self.linear(screen: x) / peak
                if rolloff, x > Self.whiteMix {
                    // Path to white: what nears display white loses its colour, as film and raw developers
                    // do, so a bright lamp ends white rather than as a flat saturated blob.
                    let w = Self.smoothstep(Self.whiteMix, 1, x) * 0.7
                    let y = simd_dot(Self.luma, lin)
                    lin += (SIMD3(repeating: y) - lin) * w
                }
            }
        }
        if saturation != 0 || vibrance != 0 {
            let y = simd_dot(Self.luma, lin)
            let peak = lin.max()
            var k = 1 + saturation
            if vibrance != 0, peak > 1e-7 {
                // How colourful it already is, 0 (grey) to 1 (a primary): vibrance fades out towards 1.
                let chroma = min(1, max(0, (peak - lin.min()) / peak))
                k *= 1 + vibrance * (1 - chroma) * (1 - chroma)
            }
            lin = SIMD3(repeating: y) + (lin - SIMD3(repeating: y)) * max(0, k)
        }
        return lin
    }

    /// Stops in, stops out. Shaping first, contrast last: contrast scales the slope of the whole curve, so it
    /// can never fold a highlight or shadow segment back on itself (it did with contrast first).
    /// The tone controls, on screen lightness `x` (0 black, 1 display white, above 1 the highlights the
    /// standard look clips). Every control is zoned where a viewer sees it, as Lightroom's are:
    ///
    ///     Blacks       x < 0.25   (screen 0…64)     the black point
    ///     Shadows      x < 0.6, peak near 0.2        the lower tones
    ///     Contrast     an S around mid grey (0.335), ends held
    ///     Highlights   x > 0.35;  pulling it down compresses everything above, clipped areas included,
    ///                             back under display white
    ///     Whites       x > 0.5    the white point
    ///
    /// Each step is monotonic on its own, so their composition is too: no setting folds the curve.
    func tone(_ x0: Double) -> Double {
        var x = x0
        let p = Self.midGreyScreen
        if contrast != 0, x < 1 {
            x += contrast * 1.3 * (x - p) * x * (1 - x)
        }
        x = Self.highlightsShadows(x, highlights: highlights, shadows: shadows)
        if whites > 0 {
            x += whites * 0.15 * Self.smoothstep(0.5, 1.0, x)
        } else if whites < 0 {
            x += whites * 0.15 * Self.smoothstep(0.55, 1.1, x)
        }
        if blacks > 0, x < 0.25 {
            x += blacks * 0.05 * (1 - x / 0.25) * (1 - x / 0.25)
        } else if blacks < 0, x < 0.3 {
            x *= 1 + blacks * 0.7 * (1 - x / 0.3) * (1 - x / 0.3)
        }
        return max(0, x)
    }

    /// The raw base's shoulder, on screen lightness: unchanged up to `knee`, then a rational roll-off whose
    /// slope starts at 1 and which reaches display white exactly at Apple Log's ceiling (12× diffuse white,
    /// 6.1 stops over grey). The standard look's display white lands near 0.90; Whites puts it back.
    static func shoulder(_ x: Double, white uw: Double = shoulderWhite) -> Double {
        guard x > shoulderKnee else { return x }
        let u = (x - shoulderKnee) / (1 - shoulderKnee)
        let h = min(1, u * (1 + u / (uw * uw)) / (1 + u))
        return shoulderKnee + (1 - shoulderKnee) * h
    }

    /// How much a pixel looks like a clipped area without any sensor data, 0…1. When every channel clips, the
    /// white balance lifts red and blue over green, so it comes out brighter than diffuse white *and* magenta:
    /// green the lowest channel by a margin. Skies, skin, foliage and warm or blue lamps never are both; a
    /// magenta light above diffuse white is the one thing this can take for clipping, and the toggle is for it.
    static func clippedByColour(_ lin: SIMD3<Double>) -> Double {
        let peak = lin.max()
        guard peak > 0.8 else { return 0 }
        return smoothstep(0.8, 1.2, peak) * smoothstep(0.02, 0.15, (min(lin.x, lin.z) - lin.y) / peak)
    }

    static let shoulderKnee = 0.8
    static let shoulderWhite = (screen(AppleLog.toLinear(1)) - shoulderKnee) / (1 - shoulderKnee)
    static let whiteMix = 0.9

    /// Highlights and Shadows on screen lightness, −1…+1 each. Global in `Stage.full`; the local stage reads
    /// the same curve at the neighbourhood's brightness.
    static func highlightsShadows(_ x0: Double, highlights: Double, shadows: Double) -> Double {
        var x = x0
        if highlights < 0 {
            let knee = 0.45
            if x > knee {
                let t = x - knee
                x = knee + t / (1 + -highlights * 1.6 * t)
            }
        } else if highlights > 0 {
            x += highlights * 0.12 * bump(x, 0.35, 0.72, 1.05)
        }
        if shadows != 0, x < 0.6 {
            let shape = x * (1 - x / 0.6) * (1 - x / 0.6)
            x += shadows * (shadows > 0 ? 1.6 : 0.9) * shape
        }
        return x
    }

    /// Rises from `a` to 1 at `peak`, falls back to 0 at `b`.
    static func bump(_ x: Double, _ a: Double, _ peak: Double, _ b: Double) -> Double {
        smoothstep(a, peak, x) * (1 - smoothstep(peak, b, x))
    }

    /// Scene linear → screen lightness through the standard look, without its clip at 1.
    static func screen(_ lin: Double) -> Double {
        let v = max(0, lin)
        let e = v > 0.018 ? 1.099 * pow(v, 0.45) - 0.099 : 4.5 * v
        return pow(e, StandardLook.displayGamma / StandardLook.appleGamma)
    }

    /// The inverse of `screen`.
    static func linear(screen x: Double) -> Double {
        let e = pow(max(0, x), StandardLook.appleGamma / StandardLook.displayGamma)
        return e >= 0.081 ? pow((e + 0.099) / 1.099, 1 / 0.45) : e / 4.5
    }

    static let midGreyScreen = screen(0.18)

    static let luma = SIMD3<Double>(0.2627, 0.6780, 0.0593)

    static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// Without a camera profile: adapt "light of temperature T, tint" to D65 in linear BT.2020, relative to a
    /// nominal 6500 K so the as-shot setting is exactly the identity.
    static func genericWhiteBalance(temperature: Double, tint: Double) -> simd_double3x3? {
        let shift = CameraColour.xy(temperature: temperature, tint: tint)
            - CameraColour.xy(temperature: nominalTemperature, tint: 0)
        guard let cat = CameraColour.bradford(from: CameraColour.d65 + shift, to: CameraColour.d65) else { return nil }
        let toXYZ = CameraColour.xyzD65ToBT2020.inverse
        return CameraColour.xyzD65ToBT2020 * cat * toXYZ
    }
}

// MARK: - The table

public enum GradeCube {
    /// 33³ while a slider moves, 65³ when it settles and for export (S1: 2.6 ms and 16–20 ms).
    public static let draftSize = ColourLUT.size
    public static let finalSize = CubeFile.largeSize

    /// The one table the renderers apply for this grade: Apple Log in (or `input`, a DirectLog clip's own
    /// log), Rec.709-A out.
    ///
    /// `look` is the look's derived cube (`LookLibrary.preparedCube`, already re-encoded to Rec.709-A); nil
    /// plays the standard look. With a look, `grade.lookStrength` mixes it with the standard look. Nodes
    /// are clamped to 0…1, like every derived cube, so both renderers read identical values.
    public static func build(grade: Grade, colour: CameraColour?, look: CubeFile?, size: Int = draftSize,
                             stage: GradePipeline.Stage = .full, input: DirectLogCST.Profile? = nil) -> CubeFile {
        let pipeline = GradePipeline(grade: grade, colour: colour, stage: stage, input: input)
        let strength = look == nil ? 0 : pipeline.grade.lookStrength
        let n = size
        let d = Double(n - 1)
        var values = [Float](repeating: 0, count: n * n * n * 4)
        values.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for gi in 0 ..< n {
                    for r in 0 ..< n {
                        let node = SIMD3(Double(r) / d, Double(gi) / d, Double(b) / d)
                        let graded: SIMD3<Double>   // Apple Log, as a look wants it
                        var out: [Double]
                        if let input {
                            let lin = pipeline.evaluate(linear: input.sceneLinear(node))
                            out = StandardLook.display(linear: [lin.x, lin.y, lin.z])
                            graded = SIMD3(AppleLog.fromLinear(lin.x), AppleLog.fromLinear(lin.y), AppleLog.fromLinear(lin.z))
                        } else {
                            graded = pipeline.evaluate(node)
                            out = StandardLook.apply([graded.x, graded.y, graded.z])
                        }
                        if strength > 0, let look {
                            let l = look.sample(graded.x, graded.y, graded.z)
                            out = (0 ..< 3).map { out[$0] + (l[$0] - out[$0]) * strength }
                        }
                        let i = ((b * n + gi) * n + r) * 4
                        p[i] = Float(min(1, max(0, out[0])))
                        p[i + 1] = Float(min(1, max(0, out[1])))
                        p[i + 2] = Float(min(1, max(0, out[2])))
                    }
                }
            }
        }
        return CubeFile(title: "mcvault grade", size: n, values: values)
    }
}
