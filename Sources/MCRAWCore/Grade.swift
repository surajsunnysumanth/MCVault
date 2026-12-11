import Foundation
import simd

/// One clip's Develop settings. Stored per recording (content fingerprint), so copies share it.
///
/// Every control is pointwise, so the whole grade, the output transform and an optional look compile into
/// one 3D table keyed by the decoder's Apple Log (`GradeCube`), the same kind of table both renderers
/// already read. A default grade reproduces the standard look exactly.
public struct Grade: Codable, Equatable, Hashable, Sendable {
    public static let currentVersion = 1

    public var version = Grade.currentVersion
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
    /// 0…1. Neutralises colour in clipped highlights while the grade pulls them down (S2: the decoder leaves
    /// raw-clipped areas as a purple plateau that Exposure and Highlights would otherwise expose).
    public var neutraliseClipped: Double = 1
    /// `UserLook.id`; nil is the standard look.
    public var lookID: String?
    /// 0…1, a mix between the standard look and `lookID`.
    public var lookStrength: Double = 1

    public init() {}

    public static let exposureRange = -4.0 ... 4.0
    public static let toneRange = -100.0 ... 100.0
    public static let temperatureRange = 2000.0 ... 12000.0
    public static let tintRange = -150.0 ... 150.0

    public var isDefault: Bool { self == Grade() }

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
        g.neutraliseClipped = c(neutraliseClipped, 0 ... 1)
        g.lookStrength = c(lookStrength, 0 ... 1)
        return g
    }

    // A grade written by an older or newer build may lack keys; missing ones take their defaults.
    enum CodingKeys: String, CodingKey {
        case version, temperature, tint, exposure, contrast, highlights, shadows, whites, blacks, saturation, vibrance
        case neutraliseClipped, lookID, lookStrength
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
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
        neutraliseClipped = try c.decodeIfPresent(Double.self, forKey: .neutraliseClipped) ?? 1
        lookID = try c.decodeIfPresent(String.self, forKey: .lookID)
        lookStrength = try c.decodeIfPresent(Double.self, forKey: .lookStrength) ?? 1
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
///      → white balance                   (raw re-develop: M(target) · M(as shot)⁻¹; Bradford without metadata)
///      → exposure                        (× 2^EV)
///      → tone on max(R,G,B) in stops around 18% grey: highlights, shadows, whites, blacks, then contrast
///      → saturation and vibrance around BT.2020 luminance (greys never move)
///      → Apple Log
///
/// Neutralising runs first so its weight reads the decoder's own values, before any slider moves them.
public struct GradePipeline: Sendable {
    public let grade: Grade
    let whiteBalance: simd_double3x3?
    let toCamera: simd_double3x3?
    let neutralStrength: Double
    let gain: Double
    let highlights: Double, shadows: Double, contrast: Double, whites: Double, blacks: Double
    let saturation: Double, vibrance: Double

    /// `colour` is the clip's camera profile; nil (DirectLog, or a clip without a usable profile) uses a
    /// Bradford shift relative to a nominal 6500 K and leaves clipped highlights alone.
    public init(grade: Grade, colour: CameraColour?) {
        let g = grade.clamped()
        self.grade = g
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
        highlights = g.highlights / 100
        shadows = g.shadows / 100
        contrast = g.contrast / 100
        whites = g.whites / 100
        blacks = g.blacks / 100
        saturation = g.saturation / 100
        vibrance = g.vibrance / 100
        // Full strength once the grade pulls highlights half a stop; zero at rest, so a default grade (and a
        // brightening one) leaves the decoder's highlights exactly as they were.
        let pull = max(0, -g.exposure) + max(0, -highlights) * Self.highlightRange
        neutralStrength = colour == nil ? 0 : g.neutraliseClipped * min(1, pull / 0.5)
    }

    static let nominalTemperature = 6500.0
    /// Stops the Highlights and Shadows segments move at ±100.
    static let highlightRange = 1.5

    /// True when `evaluate` returns its input unchanged.
    public var isIdentity: Bool {
        whiteBalance == nil && gain == 1 && !hasTone && saturation == 0 && vibrance == 0 && neutralStrength == 0
    }

    var hasTone: Bool { highlights != 0 || shadows != 0 || contrast != 0 || whites != 0 || blacks != 0 }

    public func evaluate(_ log: SIMD3<Double>) -> SIMD3<Double> {
        if isIdentity { return log }
        var lin = SIMD3(AppleLog.toLinear(log.x), AppleLog.toLinear(log.y), AppleLog.toLinear(log.z))
        if neutralStrength > 0, let toCamera {
            let w = Self.smoothstep(0.80, 1.0, (toCamera * lin).max()) * neutralStrength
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
            if peak > 1e-7 {
                let s = log2(peak / 0.18)
                lin *= pow(2, tone(s) - s)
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
        return SIMD3(AppleLog.fromLinear(lin.x), AppleLog.fromLinear(lin.y), AppleLog.fromLinear(lin.z))
    }

    /// Stops in, stops out. Shaping first, contrast last: contrast scales the slope of the whole curve, so it
    /// can never fold a highlight or shadow segment back on itself (it did with contrast first).
    func tone(_ s: Double) -> Double {
        var v = s
        v += highlights * Self.highlightRange * Self.smoothstep(0.5, 4.0, s)
        v += shadows * Self.highlightRange * (1 - Self.smoothstep(-6.0, -0.5, s)) * Self.smoothstep(-10, -6, s)
        // Whites works above display white (linear 1.0 is 2.47 stops over grey), Blacks in the toe.
        v += whites * Self.smoothstep(1.5, 6.0, s)
        v += blacks * (1 - Self.smoothstep(-10.0, -5.5, s))
        return v * (1 + 0.5 * contrast)
    }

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

    /// The one table the renderers apply for this grade: Apple Log in, Rec.709-A out.
    ///
    /// `look` is the look's derived cube (`LookLibrary.preparedCube`, already re-encoded to Rec.709-A); nil
    /// plays the standard look. With a look, `grade.lookStrength` mixes it with the standard look. Nodes
    /// are clamped to 0…1, like every derived cube, so both renderers read identical values.
    public static func build(grade: Grade, colour: CameraColour?, look: CubeFile?, size: Int = draftSize) -> CubeFile {
        let pipeline = GradePipeline(grade: grade, colour: colour)
        let strength = look == nil ? 0 : pipeline.grade.lookStrength
        let n = size
        let d = Double(n - 1)
        var values = [Float](repeating: 0, count: n * n * n * 4)
        values.withUnsafeMutableBufferPointer { buf in
            let p = buf.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for gi in 0 ..< n {
                    for r in 0 ..< n {
                        let graded = pipeline.evaluate(SIMD3(Double(r) / d, Double(gi) / d, Double(b) / d))
                        var out = StandardLook.apply([graded.x, graded.y, graded.z])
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
