import Foundation

/// A camera log encoding and the gamut it was shot in, developed to Rec.709.
///
/// A DirectLog file is not raw: nothing can be re-developed from it, so the only honest transform is a colour
/// space transform. The description of *which* transform comes from the platform metadata in the file name
/// (`DirectLog.Recording`), because the container's own colour tags are wrong or empty on every sample the
/// owner has shot — an ARRI Log C3 file measures as `unknown` transfer, and one of them claims `bt2020`.
///
///     log curve -> scene linear -> gamut matrix -> Rec.709 OETF
///
/// **No tone mapping**, like Resolve's CST with tone mapping set to None: scene-linear values past 1.0 encode
/// to display white, so a highlight five stops over mid grey is a flat patch. That is the transform, not a
/// bug, and it is the one the owner asked for (`docs/HANDOFF-2026-11-29-b.md`, item 2).
///
/// The gamut matrices are **derived from published primaries** at first use rather than typed in: a matrix
/// copied from a white paper is a number nobody can check, while a derivation can be tested for the things
/// that must be true of any of them (white stays white; a round trip is the identity) and against the one
/// published matrix whose first row is memorable (Panasonic's V-Gamut → BT.709, `1.806576 -0.695698
/// -0.110878`), which this derivation reproduces to 1e-5.
public enum DirectLogCST {

    // MARK: - Profiles

    /// The pairs this app can actually develop. Anything else is left as recorded — a wrong transform is
    /// worse than none, and the card says which it is doing.
    public enum Profile: String, Sendable, CaseIterable {
        case arriLogC3
        case panasonicVLog
        case appleLog
        /// Samsung Log, from the Blackmagic Camera app on Galaxy phones.
        case samsungLog
        case arriLogC4
        /// Sony records S-Log3 in either of two gamuts, so each is its own profile.
        case sonySLog3
        case sonySLog3Cine

        /// The transfer's full name, as `DirectLog.Recording` spells it.
        public var transferName: String {
            switch self {
            case .arriLogC3: "ARRI Log C3"
            case .panasonicVLog: "Panasonic V-Log"
            case .appleLog: "Apple Log"
            case .samsungLog: "Samsung Log"
            case .arriLogC4: "ARRI Log C4"
            case .sonySLog3, .sonySLog3Cine: "Sony S-Log3"
            }
        }

        /// The gamut the camera records that transfer in, used when the file only names the transfer.
        public var gamutName: String {
            switch self {
            case .arriLogC3: "ARRI Wide Gamut 3"
            case .panasonicVLog: "Panasonic V-Gamut"
            case .appleLog, .samsungLog: "BT.2020"
            case .arriLogC4: "ARRI Wide Gamut 4"
            case .sonySLog3: "Sony S-Gamut3"
            case .sonySLog3Cine: "Sony S-Gamut3.Cine"
            }
        }

        /// `ARRI Log C3 → Rec.709`, for the chip and the card.
        public var displayName: String { "\(transferName) → Rec.709" }

        var curve: LogCurve {
            switch self {
            case .arriLogC3: .logC3
            case .panasonicVLog: .vLog
            case .appleLog: .appleLog
            case .samsungLog: .samsungLog
            case .arriLogC4: .logC4
            case .sonySLog3, .sonySLog3Cine: .sLog3
            }
        }

        var gamut: Gamut {
            switch self {
            case .arriLogC3: .arriWideGamut3
            case .panasonicVLog: .vGamut
            case .appleLog, .samsungLog: .rec2020
            case .arriLogC4: .arriWideGamut4
            case .sonySLog3: .sGamut3
            case .sonySLog3Cine: .sGamut3Cine
            }
        }
    }

    /// Picks a profile from a file's own description, preferring the name over the catalogue's columns.
    ///
    /// The name is what the recording app wrote; the container's colour tags are wrong or empty on every
    /// sample the owner has. The HEVC sample is the one that proves it: its stream claims `bt2020` primaries
    /// while the name, and the camera, say ARRI Wide Gamut 3 — taking the column at face value found no
    /// profile at all and left the clip flat while the other three developed.
    public static func profile(filename: String, colorSpace: String?, transfer: String?) -> Profile? {
        if let recording = DirectLog.recognise(filename: filename),
           let named = profile(colorSpace: recording.colorSpace, transfer: recording.transfer) {
            return named
        }
        return profile(colorSpace: colorSpace, transfer: transfer)
    }

    /// Picks a profile from the names `DirectLog` parsed out of the file name.
    ///
    /// A missing gamut means the camera's own: MotionCam writes `…_LogC3_ARRI-WG3.mov` on the phone but the
    /// Android build often writes only the transfer, and a log file in BT.709 primaries is not a thing this
    /// app has to guess about.
    public static func profile(colorSpace: String?, transfer: String?) -> Profile? {
        switch transfer {
        case "ARRI Log C3":
            switch colorSpace {
            case nil, "ARRI Wide Gamut 3"?: return .arriLogC3
            default: return nil
            }
        case "Panasonic V-Log":
            switch colorSpace {
            case nil, "Panasonic V-Gamut"?: return .panasonicVLog
            default: return nil
            }
        case "Apple Log":
            switch colorSpace {
            case nil, "BT.2020"?, "bt2020"?: return .appleLog
            default: return nil
            }
        case "Samsung Log":
            switch colorSpace {
            case nil, "BT.2020"?, "bt2020"?: return .samsungLog
            default: return nil
            }
        case "ARRI Log C4":
            switch colorSpace {
            case nil, "ARRI Wide Gamut 4"?: return .arriLogC4
            default: return nil
            }
        case "Sony S-Log3":
            // Two gamuts are usual and neither is the default: a name that does not say which is left as recorded.
            switch colorSpace {
            case "Sony S-Gamut3"?: return .sonySLog3
            case "Sony S-Gamut3.Cine"?: return .sonySLog3Cine
            default: return nil
            }
        default:
            return nil
        }
    }

    // MARK: - Curves

    /// The inverse of a camera's log encoding: encoded value -> scene linear, where 0.18 is 18% grey.
    public enum LogCurve: Sendable {
        case logC3
        case vLog
        case appleLog
        case samsungLog
        case logC4
        case sLog3

        /// ARRI Log C3 (SUP 3.x, EI 800), published constants.
        private static let c3: (cut: Double, a: Double, b: Double, c: Double, d: Double, e: Double, f: Double)
            = (0.010591, 5.555556, 0.052272, 0.247190, 0.385537, 5.367655, 0.092809)
        /// Panasonic V-Log, published constants.
        private static let vl: (cut: Double, b: Double, c: Double, d: Double, e: Double, f: Double)
            = (0.01, 0.00873, 0.241514, 0.598206, 5.6, 0.125)

        /// Samsung Log, read off Samsung's own "Samsung Log to Linear 1DLUT v1.0" (the table Resolve installs),
        /// which these reproduce to 1.3e-5 across its whole range, -0.05…12. The toe is not a straight line but
        /// a second log, mirrored: `v = tc·log10(to - x) + td` at or below the cut.
        static let sl: (cut: Double, b: Double, c: Double, d: Double, tc: Double, to: Double, td: Double)
            = (0.01, 0.00036451, 0.25898495, 0.72050489, -0.20942, 0.016904, -0.24597)

        private typealias Constants = (cut: Double, a: Double, b: Double, c: Double, d: Double, e: Double, f: Double)
        /// Sony S-Log3, from Sony's formula in 10-bit codes: black 95, 18% grey 420, 90% white 598.
        private static let s3: Constants = {
            let cut = 0.01125, knee = 171.2102946929
            return (cut, 1 / 0.19, 0.01 / 0.19, 261.5 / 1023, 420.0 / 1023, (knee - 95) / cut / 1023, 95.0 / 1023)
        }()
        /// ARRI Log C4, from ARRI's specification (log2 there, log10 here).
        private static let c4: Constants = {
            let a = (pow(2, 18.0) - 16) / 117.45, b = (1023.0 - 95) / 1023, c = 95.0 / 1023
            let s = 7 * log(2.0) * pow(2, 7 - 14 * c / b) / (a * b)
            let t = (pow(2, 14 * (-c / b) + 6) - 64) / a
            return (t, a, 64, b / 14 / log10(2.0), c - 6 * b / 14, 1 / s, -t / s)
        }()

        /// Encoded -> linear. Both curves are published in this direction; the encode is here so the
        /// published anchors (18 % grey) can be tested rather than re-derived.
        public func toLinear(_ v: Double) -> Double {
            switch self {
            case .logC3:
                let k = Self.c3
                let knee = k.e * k.cut + k.f
                if v >= knee { return (pow(10, (v - k.d) / k.c) - k.b) / k.a }
                return (v - k.f) / k.e
            case .vLog:
                let k = Self.vl
                let knee = k.c * log10(k.cut + k.b) + k.d
                if v >= knee { return pow(10, (v - k.d) / k.c) - k.b }
                return (v - k.f) / k.e
            case .appleLog:
                return AppleLog.toLinear(v)
            case .samsungLog:
                let k = Self.sl
                if v >= k.tc * log10(k.to - k.cut) + k.td { return pow(10, (v - k.d) / k.c) - k.b }
                return k.to - pow(10, (v - k.td) / k.tc)
            case .sLog3, .logC4:
                let k = self == .sLog3 ? Self.s3 : Self.c4
                if v >= k.e * k.cut + k.f { return (pow(10, (v - k.d) / k.c) - k.b) / k.a }
                return (v - k.f) / k.e
            }
        }

        /// Linear -> encoded, the direction the camera works in.
        public func fromLinear(_ x: Double) -> Double {
            switch self {
            case .logC3:
                let k = Self.c3
                if x > k.cut { return k.c * log10(k.a * x + k.b) + k.d }
                return k.e * x + k.f
            case .vLog:
                let k = Self.vl
                if x < k.cut { return k.e * x + k.f }
                return k.c * log10(x + k.b) + k.d
            case .appleLog:
                return AppleLog.fromLinear(x)
            case .samsungLog:
                let k = Self.sl
                if x > k.cut { return k.c * log10(x + k.b) + k.d }
                return k.tc * log10(k.to - x) + k.td
            case .sLog3, .logC4:
                let k = self == .sLog3 ? Self.s3 : Self.c4
                return x > k.cut ? k.c * log10(k.a * x + k.b) + k.d : k.e * x + k.f
            }
        }

        /// The constants as the shader takes them: `x > cut ? c·log10(a·x + b) + d : e·x + f`, with `toe` 0. A
        /// non-zero `toe` makes the lower part `e·log10(toe - x) + f`. Nil for Apple Log, whose toe is a square and
        /// which the shader already has.
        var shaderConstants: (cut: Double, a: Double, b: Double, c: Double, d: Double, e: Double, f: Double, toe: Double)? {
            switch self {
            case .logC3: let k = Self.c3; return (k.cut, k.a, k.b, k.c, k.d, k.e, k.f, 0)
            case .vLog: return (Self.vl.cut, 1, Self.vl.b, Self.vl.c, Self.vl.d, Self.vl.e, Self.vl.f, 0)
            case .samsungLog: let k = Self.sl; return (k.cut, 1, k.b, k.c, k.d, k.tc, k.td, k.to)
            case .sLog3, .logC4:
                let k = self == .sLog3 ? Self.s3 : Self.c4
                return (k.cut, k.a, k.b, k.c, k.d, k.e, k.f, 0)
            case .appleLog: return nil
            }
        }
    }

    /// Rec.709 / Rec.1886 camera OETF (BT.709-6), linear light -> display code.
    public static func rec709OETF(_ x: Double) -> Double {
        let v = min(1, max(0, x))
        return v < 0.018 ? 4.5 * v : 1.099 * pow(v, 0.45) - 0.099
    }

    // MARK: - Gamuts and matrices

    /// A set of primaries and a white point, as CIE 1931 xy.
    public struct Primaries: Sendable {
        public let red: (x: Double, y: Double)
        public let green: (x: Double, y: Double)
        public let blue: (x: Double, y: Double)
        public let white: (x: Double, y: Double)

        public static let d65: (x: Double, y: Double) = (0.3127, 0.3290)

        /// Rec.709 / sRGB primaries.
        public static let rec709 = Primaries(red: (0.640, 0.330), green: (0.300, 0.600),
                                             blue: (0.150, 0.060), white: d65)
        /// ARRI Wide Gamut 3 (ARRI's published chromaticities, D65). AWG3 keeps the original Wide Gamut
        /// primaries; the "3" is the log/colour pipeline version, not a different gamut.
        public static let arriWideGamut3 = Primaries(red: (0.6840, 0.3130), green: (0.2210, 0.8480),
                                                     blue: (0.0861, -0.1020), white: d65)
        /// BT.2020: where every grade happens.
        public static let rec2020 = Primaries(red: (0.708, 0.292), green: (0.170, 0.797),
                                              blue: (0.131, 0.046), white: d65)
        /// Panasonic V-Gamut (V-Log white paper, D65).
        public static let vGamut = Primaries(red: (0.730, 0.280), green: (0.165, 0.840),
                                             blue: (0.100, -0.030), white: d65)
        /// ARRI Wide Gamut 4 (Log C4 specification, D65).
        public static let arriWideGamut4 = Primaries(red: (0.7347, 0.2653), green: (0.1424, 0.8576),
                                                     blue: (0.0991, -0.0308), white: d65)
        /// Sony S-Gamut3 and S-Gamut3.Cine (Sony's S-Log3 technical summary, D65).
        public static let sGamut3 = Primaries(red: (0.730, 0.280), green: (0.140, 0.855),
                                              blue: (0.100, -0.050), white: d65)
        public static let sGamut3Cine = Primaries(red: (0.766, 0.275), green: (0.225, 0.800),
                                                  blue: (0.089, -0.087), white: d65)
    }

    public enum Gamut: Sendable {
        case rec709, rec2020, arriWideGamut3, vGamut, arriWideGamut4, sGamut3, sGamut3Cine

        var primaries: Primaries {
            switch self {
            case .rec709: .rec709
            case .rec2020: .rec2020
            case .arriWideGamut3: .arriWideGamut3
            case .vGamut: .vGamut
            case .arriWideGamut4: .arriWideGamut4
            case .sGamut3: .sGamut3
            case .sGamut3Cine: .sGamut3Cine
            }
        }
    }

    /// Linear RGB in one gamut -> linear RGB in another, both D65. Derived, and cached: the derivation inverts
    /// a 3×3 matrix and is not worth repeating per pixel or per frame.
    public static func matrix(from: Gamut, to: Gamut) -> [[Double]] {
        let key = "\(from)->\(to)"
        if let cached = matrixCache[key] { return cached }
        // from-RGB -> XYZ -> to-RGB.
        let m = multiply(inverse(xyz(to.primaries)), xyz(from.primaries))
        matrixCache[key] = m
        return m
    }

    private static var matrixCache: [String: [[Double]]] = [:]

    /// Linear RGB of a gamut -> XYZ, columns scaled so that the white point lands on the white's XYZ.
    public static func xyz(_ p: Primaries) -> [[Double]] {
        let r = xyzOf(p.red), g = xyzOf(p.green), b = xyzOf(p.blue)
        let m: [[Double]] = [[r.0, g.0, b.0], [r.1, g.1, b.1], [r.2, g.2, b.2]]
        let w = xyzOf(p.white)
        let s = apply(inverse(m), [w.0, w.1, w.2])
        return [[m[0][0] * s[0], m[0][1] * s[1], m[0][2] * s[2]],
                [m[1][0] * s[0], m[1][1] * s[1], m[1][2] * s[2]],
                [m[2][0] * s[0], m[2][1] * s[1], m[2][2] * s[2]]]
    }

    /// `X = x/y`, `Y = 1`, `Z = (1 - x - y)/y` — the primary as a colour with unit luminance.
    static func xyzOf(_ c: (x: Double, y: Double)) -> (Double, Double, Double) {
        (c.x / c.y, 1, (1 - c.x - c.y) / c.y)
    }

    static func apply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        (0 ..< 3).map { i in m[i][0] * v[0] + m[i][1] * v[1] + m[i][2] * v[2] }
    }

    static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        var out = [[Double]](repeating: [Double](repeating: 0, count: 3), count: 3)
        for i in 0 ..< 3 {
            for j in 0 ..< 3 {
                var sum = 0.0
                for k in 0 ..< 3 { sum += a[i][k] * b[k][j] }
                out[i][j] = sum
            }
        }
        return out
    }

    static func inverse(_ m: [[Double]]) -> [[Double]] {
        let a = m[0][0], b = m[0][1], c = m[0][2]
        let d = m[1][0], e = m[1][1], f = m[1][2]
        let g = m[2][0], h = m[2][1], i = m[2][2]
        let det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
        return [[(e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det],
                [(f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det],
                [(d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det]]
    }

    // MARK: - The transform

    /// Encoded R'G'B' (0...1, as stored) -> display-encoded Rec.709 (0...1, as the screen wants it).
    public static func develop(_ rgb: [Double], profile: Profile) -> [Double] {
        // Apple Log has one conversion in this app, whichever file it comes from.
        if profile == .appleLog { return StandardLook.apply(rgb) }
        let linear = rgb.map { max(0, profile.curve.toLinear($0)) }
        let m = matrix(from: profile.gamut, to: .rec709)
        return apply(m, linear).map(rec709OETF)
    }

    /// What the ffmpeg chain uses: a `.cube` for this profile, generated once.
    public static func cubeURL(for profile: Profile) -> URL? {
        ColourLUT.directLogURL(profile)
    }
}
