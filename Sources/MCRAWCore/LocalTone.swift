import Foundation
import simd

/// The regional half of a grade: Highlights, Shadows and Clarity, plus the clipped-highlight neutralising
/// that must run before them. It runs on the GPU ahead of the grade's table (`MetalFrameRenderer`).
///
/// Lightroom's Highlights and Shadows are not curves: they brighten or darken an area by how bright its
/// surroundings are, so the texture inside a sky or a shadow keeps its contrast. This does the same:
///
///     base     = log2 luminance, averaged in blocks and blurred (σ ≈ 2% of the frame): the neighbourhood
///     detail   = the pixel's log2 luminance − base
///     tone at  = base, falling back to the pixel itself across a hard edge (|detail| over ~1.5 stops), so a
///                dark wall beside a bright window is not lit by the window's glow (no halo)
///     gain     = stops(tone at) from `stops`, + Clarity × detail in the midtones
///     pixel    × 2^gain, then the table
///
/// `stops` is the global Highlights/Shadows curve expressed as a gain against brightness, so on a flat area,
/// where base and pixel agree, the result is exactly the global curve.
public struct LocalTone: Equatable, Sendable {
    /// Gain in stops and a midtone weight, sampled over log2 luminance from `low` to `high`.
    public let table: [SIMD2<Float>]
    public let low: Float
    public let high: Float
    /// −1…+1.
    public let clarity: Float
    /// 0…1, with the BT.2020 → camera matrix it weighs clipping in.
    public let neutralise: Float
    public let toCamera: simd_float3x3
    /// Weigh clipping by colour instead (`GradePipeline.clippedByColour`): a DirectLog movie.
    public var byColour = false

    public static let size = 256
    /// Log2 luminance never goes below this (pure black would otherwise read as an infinite edge).
    public static let log2Floor: Float = -14
    public static let low: Float = -14
    public static let high: Float = Float(log2(AppleLog.toLinear(1)))

    /// True when the stage would leave every pixel as it is.
    public var isIdentity: Bool {
        clarity == 0 && neutralise == 0 && table.allSatisfy { $0.x == 0 }
    }

    /// Clarity's strength per stop of detail, at full slider. The detail is clamped and faded across hard
    /// edges in the shader, as `edgeStops` describes.
    public static let clarityGain: Float = 1.0
    /// Detail beyond this many stops reads as an edge: the base gives way to the pixel there.
    public static let edgeStops: Float = 1.5

    /// The CPU twin of the shader's per-pixel step, for tests and diagnostics. `pixel` is scene linear
    /// BT.2020 (decoder values), `base` the neighbourhood's log2 luminance.
    public func apply(_ pixel: SIMD3<Double>, base: Double) -> SIMD3<Double> {
        var lin = pixel
        if neutralise > 0 {
            let c = toCamera.columns
            let m = simd_double3x3(SIMD3<Double>(c.0), SIMD3<Double>(c.1), SIMD3<Double>(c.2))
            let w = (byColour ? GradePipeline.clippedByColour(lin)
                     : GradePipeline.smoothstep(0.8, 1.0, (m * lin).max())) * Double(neutralise)
            let y = simd_dot(GradePipeline.luma, lin)
            lin += (SIMD3(repeating: y) - lin) * w
        }
        let p = max(log2(max(simd_dot(GradePipeline.luma, lin), 1e-9)), Double(Self.log2Floor))
        let d = p - base
        let e = Double(Self.edgeStops)
        let w = exp(-d * d / (2 * e * e))
        let at = p + (base - p) * w
        var stops = Double(sample(at).x)
        if clarity != 0 {
            let detail = min(2.5, max(-2.5, d)) * exp(-d * d / (2 * 4 * e * e))
            stops += Double(clarity * Self.clarityGain) * detail * Double(sample(base).y)
        }
        return lin * pow(2, stops)
    }

    func sample(_ l: Double) -> SIMD2<Float> {
        let t = (Float(l) - low) / (high - low) * Float(table.count - 1)
        let c = min(Float(table.count - 1), max(0, t))
        let i = min(table.count - 2, Int(c))
        let f = c - Float(i)
        return table[i] * (1 - f) + table[i + 1] * f
    }
}

extension GradePipeline {
    /// The local stage for this grade; nil when it would change nothing.
    /// `input` as in `init`: its ceiling is the table's upper end.
    public func localTone(colour: CameraColour?, input: DirectLogCST.Profile? = nil) -> LocalTone? {
        let h = grade.highlights / 100, s = grade.shadows / 100
        let neutral = neutralRequested
        guard h != 0 || s != 0 || grade.clarity != 0 || neutral > 0 else { return nil }
        let n = LocalTone.size
        let lo = Double(LocalTone.low), hi = input.map { log2($0.ceiling) } ?? Double(LocalTone.high)
        var table = [SIMD2<Float>](repeating: .zero, count: n)
        for i in 0 ..< n {
            let l = lo + (hi - lo) * Double(i) / Double(n - 1)
            // Exposure is folded in, so the curve sees the brightness the rest of the grade will show.
            let v = gain * pow(2, l)
            let x = Self.screen(v)
            let stops = (h == 0 && s == 0) ? 0 : log2(max(Self.linear(screen: Self.highlightsShadows(x, highlights: h, shadows: s)), 1e-12) / v)
            let mid = Self.bump(x, 0.0, 0.35, 1.0)
            table[i] = SIMD2(Float(min(6, max(-6, stops))), Float(mid))
        }
        let m = colour?.bt2020ToCamera ?? matrix_identity_double3x3
        let f = simd_float3x3(SIMD3<Float>(m.columns.0), SIMD3<Float>(m.columns.1), SIMD3<Float>(m.columns.2))
        return LocalTone(table: table, low: LocalTone.low, high: Float(hi),
                         clarity: Float(grade.clarity / 100), neutralise: Float(neutral), toCamera: f, byColour: neutraliseByColour)
    }
}

/// A grade as the renderers take it: the table, and the local stage that runs ahead of it.
public enum GradeRender {
    public static func make(grade: Grade, colour: CameraColour?, look: CubeFile?,
                            size: Int = GradeCube.finalSize, input: DirectLogCST.Profile? = nil) -> (cube: CubeFile, local: LocalTone?) {
        let pipeline = GradePipeline(grade: grade, colour: colour, stage: .afterLocal, input: input)
        let cube = GradeCube.build(grade: grade, colour: colour, look: look, size: size, stage: .afterLocal, input: input)
        return (cube, pipeline.localTone(colour: colour, input: input))
    }
}
