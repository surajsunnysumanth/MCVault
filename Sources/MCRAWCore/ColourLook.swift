import Foundation

/// The one look the app ships: DaVinci Resolve's Color Space Transform exactly as the approved still was
/// graded —
///
///     input  Rec.2020 / Apple Log      output  Rec.709 / Rec.709-A
///     tone mapping none, forward OOTF on, white point adaptation on (D65 -> D65, a no-op)
///
/// per pixel, from the decoder's Apple Log R'G'B':
///
///     Apple Log -> scene linear -> BT.2020 to Rec.709 primaries -> BT.709 OETF -> BT.1886 (2.4) display
///     light (the forward OOTF) -> 1/1.961 encode (Rec.709-A, Apple's display gamma)
///
/// Measured with `mcindex lookcheck` on the reference clip's frame 42 against the Resolve export, through
/// the real playback chain. No white balance, exposure or saturation stage exists anywhere: the CST has
/// none, and every extra stage tried before moved the picture away from the still.
public enum StandardLook {
    /// BT.2020 primaries -> Rec.709 primaries, linear light, both D65.
    static let bt2020To709: [[Double]] = [
        [1.660491, -0.587641, -0.072850],
        [-0.124550, 1.132900, -0.008349],
        [-0.018151, -0.100579, 1.118730],
    ]

    /// BT.1886 reference display EOTF exponent; applied after the OETF it is Resolve's forward OOTF.
    static let displayGamma = 2.4
    /// Rec.709-A: Resolve encodes for the 1.961 gamma that ColorSync assumes on a Mac display.
    static let appleGamma = 1.961

    /// Apple Log R'G'B' (0...1) -> display-encoded Rec.709-A R'G'B' (0...1).
    ///
    /// `recovery` > 0 rolls highlights off (`HighlightRecovery`) on the linear values, before the OETF's
    /// clip at 1.0. At 0 the shoulder is not evaluated at all, so the approved transform is untouched.
    public static func apply(_ log: [Double], recovery: Double = 0) -> [Double] {
        display(linear: log.map(AppleLog.toLinear), recovery: recovery)
    }

    /// The same transform from scene-linear BT.2020, for a source that never was Apple Log (DirectLog).
    public static func display(linear lin: [Double], recovery: Double = 0) -> [Double] {
        bt2020To709.map { row in
            var v = max(0, row[0] * lin[0] + row[1] * lin[1] + row[2] * lin[2])
            if recovery > 0 { v = HighlightRecovery.shoulder(v, recovery: recovery) }
            return pow(pow(AppleLog.oetf(v), displayGamma), 1 / appleGamma)
        }
    }

    /// Scene-linear Rec.709 for one decoder R'G'B' triple, before any display clip: what the CST's OETF
    /// then clips at 1.0. For measuring how much of a frame sits past display white.
    public static func linear709(_ log: [Double]) -> [Double] {
        let lin = log.map(AppleLog.toLinear)
        return bt2020To709.map { row in max(0, row[0] * lin[0] + row[1] * lin[1] + row[2] * lin[2]) }
    }
}

/// Highlight recovery: a shoulder on scene-linear Rec.709 values, ahead of the display encode.
///
/// The CST has no tone mapping, so every linear value at or above 1.0 (Apple Log ~0.695, about 3.6 stops
/// short of the top of the log curve) encodes to the same display white. The shoulder keeps values up to
/// the knee as they are and compresses everything above it into [knee, 1) with a Reinhard curve, which
/// meets the identity with matching slope at the knee and only approaches 1.0 asymptotically, so detail
/// above display white stays distinguishable instead of becoming one flat patch.
///
/// `recovery` 0...1 slides the knee from 1.0 (the hard clip, i.e. today's transform) down to `fullKnee`.
public enum HighlightRecovery {
    /// Linear value where the shoulder starts at full recovery. 0.5 is display level ~166/255 through the
    /// standard look: the top third of the display range carries what used to be clipped.
    public static let fullKnee = 0.5

    public static func knee(recovery: Double) -> Double {
        1 - (1 - fullKnee) * min(1, max(0, recovery))
    }

    /// Linear in, linear out. `recovery` <= 0 returns `x` unchanged: the encode after it clips as before.
    public static func shoulder(_ x: Double, recovery: Double) -> Double {
        guard recovery > 0 else { return x }
        let k = knee(recovery: recovery)
        guard x > k else { return x }
        let t = (x - k) / (1 - k)
        return k + (1 - k) * t / (1 + t)
    }

    /// Cube variants are cached per step, so the slider is quantised to this for the ffmpeg path.
    public static let step = 0.05

    public static func quantised(_ recovery: Double) -> Double {
        (min(1, max(0, recovery)) / step).rounded() * step
    }
}

/// Reproduces the still pipeline's rendering — the look the grid thumbnails use — from the decoder's own
/// Apple Log RGB. The LOG button in the preview pane plays through this, so pressing Play does not change
/// the image's colour relative to the still that was showing a moment earlier.
///
/// Degree-2 polynomial over `[r,g,b,r²,g²,b²,rg,gb,br,1]`, fitted on four clips against their own
/// thumbnails so it is not carrying one clip's white balance: pooled rmse 0.0273.
public enum StillLook {
    static let coefficients: [[Double]] = [
        [0.35274341, -0.29896276, -0.07352502, 1.55602680, -2.06714246, -0.68365128, 1.99063979, 2.76953783, -1.61217795, -0.04798355],
        [-0.00128319, 0.13315208, -0.13235645, 1.24168800, 1.81842575, 0.49048986, -1.17886741, -0.05460083, -0.37684748, -0.03548413],
        [0.13161283, -0.13093276, -0.02461617, 1.22822369, 0.03345956, 0.94472160, 0.04577640, 2.18674559, -2.48830229, -0.05130203],
    ]

    public static func apply(_ rgb: [Double]) -> [Double] {
        let r = rgb[0], g = rgb[1], b = rgb[2]
        let f = [r, g, b, r * r, g * g, b * b, r * g, g * b, b * r, 1.0]
        return coefficients.map { row in
            min(1, max(0, zip(row, f).reduce(0) { $0 + $1.0 * $1.1 }))
        }
    }
}

public enum ColourLUT {
    public static let size = 33

    /// Bumped whenever `StandardLook` changes: `standardURL()` trusts an existing file, so a new
    /// transform must get a new name or a stale cube keeps playing.
    static let fileName = "standard-v3.cube"

    public static func directory() -> URL {
        URL(fileURLWithPath: NSString(string: "~/.mcvault/luts").expandingTildeInPath)
    }

    /// The still-render cube used by the LOG setting.
    static let stillFileName = "still-v1.cube"

    public static func stillURL() -> URL? {
        let file = directory().appendingPathComponent(stillFileName)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        try? FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
        var text = "TITLE \"mcvault still: decoder RGB -> the still pipeline's rendering\"\n"
        text += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        let n = Double(size - 1)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    let out = StillLook.apply([Double(r) / n, Double(g) / n, Double(b) / n])
                    text += String(format: "%.6f %.6f %.6f\n", out[0], out[1], out[2])
                }
            }
        }
        guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        return file
    }

    /// DirectLog cubes, one per camera profile. The version is part of the name because `directLogURL`
    /// trusts an existing file: a change to the maths must not keep playing the old transform.
    static let directLogVersion = "v1"

    public static func directLogURL(_ profile: DirectLogCST.Profile) -> URL? {
        let file = directory()
            .appendingPathComponent("directlog-\(profile.rawValue)-\(directLogVersion).cube")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        try? FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
        guard (try? directLogCube(profile).write(to: file, atomically: true, encoding: .utf8)) != nil else {
            return nil
        }
        return file
    }

    /// LUT body for a DirectLog profile, exposed so the transform can be tested without a file on disk.
    public static func directLogCube(_ profile: DirectLogCST.Profile) -> String {
        var text = "TITLE \"mcvault: \(profile.displayName)\"\n"
        text += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        let n = Double(size - 1)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    let out = DirectLogCST.develop([Double(r) / n, Double(g) / n, Double(b) / n], profile: profile)
                    text += String(format: "%.6f %.6f %.6f\n", out[0], out[1], out[2])
                }
            }
        }
        return text
    }

    /// The cube the playback chain applies, generated once and cached.
    ///
    /// `recovery` > 0 (quantised to `HighlightRecovery.step`) selects a variant with the shoulder baked in,
    /// for the ffmpeg path; 0 is always the original file. The domain stays 0...1: swscale's rgb48 output
    /// has already clipped anything above 1.0 before lut3d sees it, so a wider DOMAIN_MAX would only thin
    /// out the table. Log 0...1 still spans linear 0...~12, i.e. the 3.6 stops the CST throws away.
    public static func standardURL(recovery: Double = 0) -> URL? {
        let q = HighlightRecovery.quantised(recovery)
        let name = q > 0 ? fileName.replacingOccurrences(of: ".cube", with: "-hr\(Int((q * 100).rounded())).cube")
                         : fileName
        let file = directory().appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        try? FileManager.default.createDirectory(at: directory(), withIntermediateDirectories: true)
        guard (try? cube(recovery: q).write(to: file, atomically: true, encoding: .utf8)) != nil else { return nil }
        return file
    }

    /// LUT body, exposed so the maths can be tested without touching the filesystem. Red varies fastest,
    /// as the .cube format requires.
    public static func cube(recovery: Double = 0) -> String {
        var text = "TITLE \"mcvault standard: Resolve CST Rec.2020/Apple Log -> Rec.709/Rec.709-A, forward OOTF\"\n"
        if recovery > 0 { text += String(format: "# highlight recovery %.2f\n", recovery) }
        text += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        let n = Double(size - 1)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    let out = StandardLook.apply([Double(r) / n, Double(g) / n, Double(b) / n], recovery: recovery)
                    text += String(format: "%.6f %.6f %.6f\n", out[0], out[1], out[2])
                }
            }
        }
        return text
    }
}
