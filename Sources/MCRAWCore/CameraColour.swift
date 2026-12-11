import Foundation
import simd

/// The decoder's colour step for one clip, rebuilt from the container's own metadata.
///
/// `mcraw4vulkan pipe` turns camera RGB into scene-linear BT.2020 with one 3×3 per clip (policy
/// `StrictMotionCamForwardMatrixColorV2`, the DNG SDK's white solve). This is a port of that solve,
/// `strict_motioncam_color/mod.rs` in the engine. Develop needs it for two things the decoder cannot do:
///
/// - **White balance as a raw re-develop.** WB is a diagonal scale in camera space, before the matrix. Undoing
///   the as-shot matrix and applying the one solved for another white gives
///   `M(target) · M(asShot)⁻¹` on the decoder's linear BT.2020, which is what the raw would have rendered
///   with that white (up to clipping). The spike's Bradford-in-BT.2020 shift ran about 0.8× hot.
/// - **Where the raw clipped.** `M(asShot)⁻¹` maps a decoded value back to camera RGB relative to the
///   white level, so a pointwise cube can tell how close each colour came to clipping (S2).
///
/// Values are row-major 3×3 as the container stores them. Nothing here reads pixels.
public struct CameraColour: Sendable, Equatable {
    struct Slot: Sendable, Equatable {
        var temperature: Double
        var colorMatrix: simd_double3x3
        var cameraCalibration: simd_double3x3
        var forwardMatrix: simd_double3x3?
    }

    /// The solved white for one camera neutral.
    public struct White: Sendable, Equatable {
        public var xy: SIMD2<Double>
        /// Correlated colour temperature, Kelvin (the DNG SDK's definition, as Lightroom shows it).
        public var temperature: Double
        /// DNG tint: positive is magenta, negative green.
        public var tint: Double
        /// Camera RGB (relative to the white level) to scene-linear BT.2020, D65.
        public var cameraToBT2020: simd_double3x3
    }

    let slots: [Slot]               // sorted by temperature, one or two
    let analogBalance: SIMD3<Double>
    /// The clip's camera neutral, normalised to a maximum of 1.
    public let asShotNeutral: SIMD3<Double>
    /// The white the decoder rendered with.
    public private(set) var asShot: White

    var isColorMatrixOnly: Bool { slots.contains { $0.forwardMatrix == nil } }

    // MARK: building

    /// `metadata` is the container's camera metadata; `asShotNeutral` comes from the frame (MotionCam stores
    /// it per frame and the decoder solves per frame; a clip's frames share it unless AWB was left running).
    /// Nil when the metadata does not describe a profile the decoder would accept.
    public init?(metadata: [String: Any], asShotNeutral: [Double]) {
        var slots: [Slot] = []
        for n in 1 ... 2 {
            let keys = ["colorIlluminant\(n)", "colorMatrix\(n)", "calibrationMatrix\(n)", "forwardMatrix\(n)"]
            guard keys.contains(where: { metadata[$0] != nil }) else { continue }
            guard let temperature = Self.illuminantTemperature(metadata["colorIlluminant\(n)"]),
                  let cm = Self.matrix(metadata["colorMatrix\(n)"]) else { return nil }
            let cc = Self.matrix(metadata["calibrationMatrix\(n)"]) ?? matrix_identity_double3x3
            var fm: simd_double3x3?
            if let raw = Self.matrix(metadata["forwardMatrix\(n)"]) {
                guard let normalised = Self.normaliseForward(raw) else { return nil }
                fm = normalised
            }
            slots.append(Slot(temperature: temperature, colorMatrix: cm, cameraCalibration: cc, forwardMatrix: fm))
        }
        guard (1 ... 2).contains(slots.count) else { return nil }
        if slots.count == 2 {
            guard slots[0].temperature != slots[1].temperature else { return nil }
            // A ForwardMatrix on one slot only is a set the decoder refuses.
            guard (slots[0].forwardMatrix == nil) == (slots[1].forwardMatrix == nil) else { return nil }
        }
        slots.sort { $0.temperature < $1.temperature }

        var ab = SIMD3<Double>(1, 1, 1)
        if let raw = Self.numbers(metadata["analogBalance"]) {
            guard raw.count == 3, raw.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
            ab = SIMD3(raw[0], raw[1], raw[2])
        }

        guard asShotNeutral.count == 3, asShotNeutral.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let peak = asShotNeutral.max()!
        let neutral = SIMD3(asShotNeutral[0], asShotNeutral[1], asShotNeutral[2]) / peak

        self.slots = slots
        self.analogBalance = ab
        self.asShotNeutral = neutral
        // Placeholder so `solve` can run on self; replaced immediately.
        self.asShot = White(xy: Self.d50, temperature: 5000, tint: 0, cameraToBT2020: matrix_identity_double3x3)
        guard let white = solve(neutral: neutral) else { return nil }
        self.asShot = white
    }

    /// Reads the container and the first frame's neutral. Nil for clips without a usable profile.
    public static func load(url: URL) -> CameraColour? {
        guard let container = try? MCRAWContainer.parse(url: url),
              let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let frame = try? container.frameMetadata(index: 0, handle: fh) else { return nil }
        return CameraColour(metadata: container.metadata, asShotNeutral: frame.asShotNeutral)
    }

    // MARK: white balance

    /// The camera neutral a light of `temperature` / `tint` would produce.
    public func neutral(temperature: Double, tint: Double) -> SIMD3<Double>? {
        let xy = Self.xy(temperature: temperature, tint: tint)
        guard let white = Self.xyToXYZ(xy) else { return nil }
        let facts = interpolate(temperature: temperature)
        let xyzToCamera = simd_double3x3(diagonal: analogBalance) * facts.cameraCalibration * facts.colorMatrix
        let cam = xyzToCamera * white
        guard cam.min() > 0, let peak = Optional(cam.max()), peak.isFinite else { return nil }
        return cam / peak
    }

    /// Linear BT.2020 → linear BT.2020: the decoder's output re-developed for another white. Identity when
    /// `temperature` and `tint` are the as-shot values; nil when the white cannot be solved.
    public func whiteBalance(temperature: Double, tint: Double) -> simd_double3x3? {
        guard let n = neutral(temperature: temperature, tint: tint), let target = solve(neutral: n) else {
            return nil
        }
        return target.cameraToBT2020 * asShot.cameraToBT2020.inverse
    }

    /// Decoded linear BT.2020 → camera RGB relative to the white level (1.0 = the raw clipped).
    public var bt2020ToCamera: simd_double3x3 { asShot.cameraToBT2020.inverse }

    // MARK: the solve (engine: `StrictMotionCamForwardMatrixColorV2::resolve`)

    public func solve(neutral: SIMD3<Double>) -> White? {
        let ab = simd_double3x3(diagonal: analogBalance)
        var xy = Self.d50
        var converged = false
        for _ in 0 ..< 64 {
            guard let tt = Self.temperatureTint(xy) else { return nil }
            let f = interpolate(temperature: tt.temperature)
            let xyzToCamera = ab * f.cameraCalibration * f.colorMatrix
            guard abs(xyzToCamera.determinant) > 1e-300 else { return nil }
            let xyz = xyzToCamera.inverse * neutral
            let sum = xyz.x + xyz.y + xyz.z
            guard sum > 0, sum.isFinite else { return nil }
            let next = SIMD2(xyz.x / sum, xyz.y / sum)
            let delta = abs(next.x - xy.x) + abs(next.y - xy.y)
            xy = next
            if delta < 1e-7 { converged = true; break }
        }
        guard converged, let tt = Self.temperatureTint(xy) else { return nil }
        let f = interpolate(temperature: tt.temperature)
        let abcc = ab * f.cameraCalibration
        let t50: simd_double3x3
        if let fm = f.forwardMatrix {
            let reference = abcc.inverse * neutral
            guard reference.min() > 0 else { return nil }
            t50 = fm * simd_double3x3(diagonal: 1 / reference) * abcc.inverse
        } else {
            // DNG 1.7.1.0 pp. 101–103: ColorMatrix only, adapted from the solved white to D50.
            guard let cat = Self.bradford(from: xy, to: Self.d50) else { return nil }
            t50 = cat * (abcc * f.colorMatrix).inverse
        }
        let m = Self.xyzD65ToBT2020 * Self.bradfordD50ToD65 * t50
        guard (0 ..< 3).allSatisfy({ c in (0 ..< 3).allSatisfy { m[c][$0].isFinite } }) else { return nil }
        return White(xy: xy, temperature: tt.temperature, tint: tt.tint, cameraToBT2020: m)
    }

    struct Facts {
        var colorMatrix: simd_double3x3
        var cameraCalibration: simd_double3x3
        var forwardMatrix: simd_double3x3?
    }

    func interpolate(temperature: Double) -> Facts {
        let low = slots[0], high = slots[slots.count - 1]
        guard slots.count == 2 else {
            return Facts(colorMatrix: low.colorMatrix, cameraCalibration: low.cameraCalibration,
                         forwardMatrix: low.forwardMatrix)
        }
        // Weight of the low-temperature slot, linear in inverse temperature.
        let w: Double
        if temperature <= low.temperature { w = 1 }
        else if temperature >= high.temperature { w = 0 }
        else { w = (1 / temperature - 1 / high.temperature) / (1 / low.temperature - 1 / high.temperature) }
        func lerp(_ a: simd_double3x3, _ b: simd_double3x3) -> simd_double3x3 { w * a + (1 - w) * b }
        var fm: simd_double3x3?
        if let a = low.forwardMatrix, let b = high.forwardMatrix { fm = lerp(a, b) }
        return Facts(colorMatrix: lerp(low.colorMatrix, high.colorMatrix),
                     cameraCalibration: lerp(low.cameraCalibration, high.cameraCalibration), forwardMatrix: fm)
    }

    // MARK: constants (engine `policy.rs`)

    static let d50 = SIMD2<Double>(0.3457, 0.3585)
    static let d65 = SIMD2<Double>(0.3127, 0.3290)

    static let bradfordCone = simd_double3x3(rows: [
        SIMD3(0.8951, 0.2664, -0.1614), SIMD3(-0.7502, 1.7135, 0.0367), SIMD3(0.0389, -0.0685, 1.0296),
    ])
    static let bradfordD50ToD65 = simd_double3x3(rows: [
        SIMD3(0.9554734214880751, -0.023098454948764627, 0.06325924320057069),
        SIMD3(-0.0283697093338637, 1.0099953980813043, 0.021041441191917306),
        SIMD3(0.01231401486448199, -0.020507649298898974, 1.3303659262421241),
    ])
    static let xyzD65ToBT2020 = simd_double3x3(rows: [
        SIMD3(1.716651187971268, -0.355670783776392, -0.25336628137366),
        SIMD3(-0.666684351832489, 1.616481236634939, 0.015768545813911),
        SIMD3(0.017639857445311, -0.042770613257809, 0.942103121235474),
    ])

    /// Adobe DNG SDK `kTempTable`: reciprocal megakelvin, u, v, isotherm slope.
    static let tempTable: [(r: Double, u: Double, v: Double, t: Double)] = [
        (0, 0.18006, 0.26352, -0.24341), (10, 0.18066, 0.26589, -0.25479), (20, 0.18133, 0.26846, -0.26876),
        (30, 0.18208, 0.27119, -0.28539), (40, 0.18293, 0.27407, -0.30470), (50, 0.18388, 0.27709, -0.32675),
        (60, 0.18494, 0.28021, -0.35156), (70, 0.18611, 0.28342, -0.37915), (80, 0.18740, 0.28668, -0.40955),
        (90, 0.18880, 0.28997, -0.44278), (100, 0.19032, 0.29326, -0.47888), (125, 0.19462, 0.30141, -0.58204),
        (150, 0.19962, 0.30921, -0.70471), (175, 0.20525, 0.31647, -0.84901), (200, 0.21142, 0.32312, -1.0182),
        (225, 0.21807, 0.32909, -1.2168), (250, 0.22511, 0.33439, -1.4512), (275, 0.23247, 0.33904, -1.7298),
        (300, 0.24010, 0.34308, -2.0637), (325, 0.24702, 0.34655, -2.4681), (350, 0.25591, 0.34951, -2.9641),
        (375, 0.26400, 0.35200, -3.5814), (400, 0.27218, 0.35407, -4.3633), (425, 0.28039, 0.35577, -5.3762),
        (450, 0.28863, 0.35714, -6.7262), (475, 0.29685, 0.35823, -8.5955), (500, 0.30505, 0.35907, -11.324),
        (525, 0.31320, 0.35968, -15.628), (550, 0.32129, 0.36011, -23.325), (575, 0.32931, 0.36038, -40.770),
        (600, 0.33724, 0.36051, -116.45),
    ]

    // MARK: colorimetry helpers

    static func xyToXYZ(_ xy: SIMD2<Double>) -> SIMD3<Double>? {
        guard xy.x > 0, xy.y > 0, xy.x + xy.y < 1 else { return nil }
        return SIMD3(xy.x / xy.y, 1, (1 - xy.x - xy.y) / xy.y)
    }

    static func bradford(from source: SIMD2<Double>, to target: SIMD2<Double>) -> simd_double3x3? {
        guard let s = xyToXYZ(source), let t = xyToXYZ(target) else { return nil }
        let sl = bradfordCone * s, tl = bradfordCone * t
        guard sl.min() > 0, tl.min() > 0 else { return nil }
        return bradfordCone.inverse * simd_double3x3(diagonal: tl / sl) * bradfordCone
    }

    /// DNG SDK `dng_temperature::Set_xy_coord`.
    static func temperatureTint(_ xy: SIMD2<Double>) -> (temperature: Double, tint: Double)? {
        let den = 1.5 - xy.x + 6 * xy.y
        guard den != 0, xy.x.isFinite, xy.y.isFinite else { return nil }
        let u = 2 * xy.x / den, v = 3 * xy.y / den
        var lastDt = 0.0, lastDu = 0.0, lastDv = 0.0
        for i in 1 ..< tempTable.count {
            let e = tempTable[i]
            let len = (1 + e.t * e.t).squareRoot()
            var du = 1 / len, dv = e.t / len
            var dt = -(u - e.u) * dv + (v - e.v) * du
            if dt <= 0 || i == tempTable.count - 1 {
                dt = max(0, -dt)
                let f = i == 1 ? 0 : dt / (lastDt + dt)
                let r = tempTable[i - 1].r * f + e.r * (1 - f)
                guard r > 0, r.isFinite else { return nil }
                let lu = tempTable[i - 1].u * f + e.u * (1 - f)
                let lv = tempTable[i - 1].v * f + e.v * (1 - f)
                du = du * (1 - f) + lastDu * f
                dv = dv * (1 - f) + lastDv * f
                let l = (du * du + dv * dv).squareRoot()
                du /= l; dv /= l
                let tint = ((u - lu) * du + (v - lv) * dv) * -3000
                return (1e6 / r, tint)
            }
            lastDt = dt; lastDu = du; lastDv = dv
        }
        return nil
    }

    /// DNG SDK `dng_temperature::Get_xy_coord`, the inverse of `temperatureTint`.
    static func xy(temperature: Double, tint: Double) -> SIMD2<Double> {
        let r = 1e6 / temperature
        let offset = tint * (1.0 / -3000.0)
        for i in 0 ... 29 where r < tempTable[i + 1].r || i == 29 {
            let a = tempTable[i], b = tempTable[i + 1]
            let f = (b.r - r) / (b.r - a.r)
            var u = a.u * f + b.u * (1 - f)
            var v = a.v * f + b.v * (1 - f)
            let l1 = (1 + a.t * a.t).squareRoot(), l2 = (1 + b.t * b.t).squareRoot()
            let uu1 = 1 / l1, vv1 = a.t / l1, uu2 = 1 / l2, vv2 = b.t / l2
            var uu3 = uu1 * f + uu2 * (1 - f), vv3 = vv1 * f + vv2 * (1 - f)
            let l3 = (uu3 * uu3 + vv3 * vv3).squareRoot()
            uu3 /= l3; vv3 /= l3
            u += uu3 * offset
            v += vv3 * offset
            return SIMD2(1.5 * u / (u - 4 * v + 2), v / (u - 4 * v + 2))
        }
        return d65
    }

    static func normaliseForward(_ m: simd_double3x3) -> simd_double3x3? {
        let rows = m * SIMD3<Double>(1, 1, 1)
        guard (0 ..< 3).allSatisfy({ rows[$0].isFinite && abs(rows[$0]) > 1e-12 }),
              let pcs = xyToXYZ(d50) else { return nil }
        return simd_double3x3(diagonal: pcs / rows) * m
    }

    // MARK: metadata parsing

    static func numbers(_ value: Any?) -> [Double]? {
        guard let array = value as? [Any] else { return nil }
        var out: [Double] = []
        for item in array {
            if let row = item as? [Any] {
                guard let inner = numbers(row) else { return nil }
                out += inner
            } else if let n = item as? NSNumber {
                out.append(n.doubleValue)
            } else {
                return nil
            }
        }
        return out
    }

    static func matrix(_ value: Any?) -> simd_double3x3? {
        guard let v = numbers(value), v.count == 9, v.allSatisfy(\.isFinite) else { return nil }
        return simd_double3x3(rows: [SIMD3(v[0], v[1], v[2]), SIMD3(v[3], v[4], v[5]), SIMD3(v[6], v[7], v[8])])
    }

    /// DNG calibration illuminants the decoder accepts: A, D55, D65, D50.
    static func illuminantTemperature(_ value: Any?) -> Double? {
        var code: Int?
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-") {
            case "standarda", "standard-a", "standard-light-a", "std-a", "a": code = 17
            case "d55": code = 20
            case "d65": code = 21
            case "d50": code = 23
            default: code = nil
            }
        } else if let n = value as? NSNumber {
            code = n.intValue
        }
        switch code {
        case 17: return 2850
        case 20: return 5500
        case 21: return 6500
        case 23: return 5000
        default: return nil
        }
    }
}
