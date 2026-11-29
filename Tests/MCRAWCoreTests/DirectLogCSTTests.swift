import XCTest
@testable import MCRAWCore

/// Pins the DirectLog colour space transform: the curves against their published anchors, and the gamut
/// matrices against the one property a wrong matrix always breaks (white) plus a second derivation route.
///
/// The last test is the end-to-end one: the cube is applied by the real `ffmpeg` and compared, pixel by
/// pixel, with `DirectLogCST.develop` here. A cube that is right on paper and wrong in the file has happened
/// in this repo before.
final class DirectLogCSTTests: XCTestCase {

    // MARK: curves

    /// The anchors the handoff names, both published: 18 % grey in the encoded curve.
    func testPublishedMidGreyAnchors() {
        XCTAssertEqual(DirectLogCST.LogCurve.logC3.fromLinear(0.18), 0.391, accuracy: 0.001)
        XCTAssertEqual(DirectLogCST.LogCurve.vLog.fromLinear(0.18), 0.423, accuracy: 0.001)
    }

    func testCurvesRoundTrip() {
        for curve in [DirectLogCST.LogCurve.logC3, .vLog] {
            for x in stride(from: 0.0, through: 1.0, by: 0.01) where x > 0.0001 {
                XCTAssertEqual(curve.toLinear(curve.fromLinear(x)), x, accuracy: 0.0015,
                               "\(curve) at \(x)")
            }
        }
        for v in stride(from: 0.0, through: 0.9, by: 0.05) {
            XCTAssertEqual(DirectLogCST.LogCurve.logC3.fromLinear(DirectLogCST.LogCurve.logC3.toLinear(v)),
                           v, accuracy: 1e-5)
            XCTAssertEqual(DirectLogCST.LogCurve.vLog.fromLinear(DirectLogCST.LogCurve.vLog.toLinear(v)),
                           v, accuracy: 1e-5)
        }
    }

    func testLogC3IsMonotonicAndItsToeIsLinear() {
        var previous = -1.0
        for x in stride(from: 0.0, through: 1.0, by: 0.005) {
            let v = DirectLogCST.LogCurve.logC3.fromLinear(x)
            XCTAssertGreaterThan(v, previous)
            previous = v
        }
        // Below the cut the curve is e·x + f: 1 % linear is exactly that.
        let cut = 0.010591, e = 5.367655, f = 0.092809
        XCTAssertEqual(DirectLogCST.LogCurve.logC3.fromLinear(0.005), e * 0.005 + f, accuracy: 1e-9)
        XCTAssertEqual(DirectLogCST.LogCurve.logC3.fromLinear(cut), e * cut + f, accuracy: 1e-6)
    }

    // MARK: OETF

    func testRec709OETF() {
        // BT.709-6: linear below 0.018 is 4.5·L, above it 1.099·L^0.45 − 0.099. The two branches do not meet
        // at the knee (0.081 against 0.08124) — that discontinuity is in the standard, not in this code.
        XCTAssertEqual(DirectLogCST.rec709OETF(0), 0)
        XCTAssertEqual(DirectLogCST.rec709OETF(0.018 - 1e-9), 0.081, accuracy: 1e-6)
        XCTAssertEqual(DirectLogCST.rec709OETF(0.018), 0.08124, accuracy: 1e-4)
        XCTAssertEqual(DirectLogCST.rec709OETF(0.18), 0.409, accuracy: 0.001)
        XCTAssertEqual(DirectLogCST.rec709OETF(1), 1, accuracy: 1e-6)
        XCTAssertEqual(DirectLogCST.rec709OETF(-1), 0)
        XCTAssertEqual(DirectLogCST.rec709OETF(4), 1, "values past display white clip, they do not wrap")
    }

    // MARK: gamuts

    /// The derivation must reproduce the published Rec.709 → XYZ matrix (BT.709-6, D65). If this drifts, every
    /// gamut matrix below is wrong in the same way.
    func testDerivationReproducesPublishedRec709Matrix() {
        let m = DirectLogCST.xyz(.rec709)
        let published = [[0.4124564, 0.3575761, 0.1804375],
                         [0.2126729, 0.7151522, 0.0721750],
                         [0.0193339, 0.1191920, 0.9503041]]
        for i in 0 ..< 3 {
            for j in 0 ..< 3 {
                XCTAssertEqual(m[i][j], published[i][j], accuracy: 1e-3, "row \(i) column \(j)")
            }
        }
    }

    /// White is the white point: a neutral in one gamut is a neutral in the other. Any matrix that fails this
    /// tints every grey in the picture.
    func testWhiteStaysWhite() {
        for (from, to) in [(DirectLogCST.Gamut.arriWideGamut3, DirectLogCST.Gamut.rec709),
                           (.vGamut, .rec709), (.rec709, .arriWideGamut3), (.rec709, .vGamut)] {
            let m = DirectLogCST.matrix(from: from, to: to)
            for row in m {
                XCTAssertEqual(row.reduce(0, +), 1, accuracy: 1e-6, "\(from) -> \(to)")
            }
        }
    }

    func testRoundTripIsTheIdentity() {
        for gamut in [DirectLogCST.Gamut.arriWideGamut3, .vGamut] {
            let there = DirectLogCST.matrix(from: .rec709, to: gamut)
            let back = DirectLogCST.matrix(from: gamut, to: .rec709)
            let product = DirectLogCST.multiply(back, there)
            for i in 0 ..< 3 {
                for j in 0 ..< 3 {
                    XCTAssertEqual(product[i][j], i == j ? 1 : 0, accuracy: 1e-9)
                }
            }
        }
    }

    /// An independent check of the derivation: Panasonic publish V-Gamut → BT.709 as
    /// `1.806576 -0.695698 -0.110878 / …`. If the primaries, the white point and the matrix algebra are all
    /// right, the first row has to come back.
    func testPanasonicPublishesTheSameFirstRow() {
        let m = DirectLogCST.matrix(from: .vGamut, to: .rec709)
        XCTAssertEqual(m[0][0], 1.806576, accuracy: 2e-5)
        XCTAssertEqual(m[0][1], -0.695698, accuracy: 2e-5)
        XCTAssertEqual(m[0][2], -0.110878, accuracy: 2e-5)
    }

    /// ARRI Wide Gamut 3 is wider than Rec.709, so its primaries land outside 0…1 in Rec.709 coordinates. If a
    /// matrix mapped ARRI red to something inside the box, it would be a different gamut.
    func testWideGamutPrimariesLandOutsideRec709() {
        let m = DirectLogCST.matrix(from: .arriWideGamut3, to: .rec709)
        let red = DirectLogCST.apply(m, [1, 0, 0])
        XCTAssertGreaterThan(red[0], 1.3, "ARRI red must be further out than Rec.709's")
        XCTAssertLessThan(red[1], 0, "and needs negative green to be expressed in Rec.709")
        let green = DirectLogCST.apply(m, [0, 1, 0])
        XCTAssertGreaterThan(green[1], 1.1)
    }

    // MARK: the look

    func testNeutralMidGreyIsDevelopedNeutrally() {
        // 18 % grey, encoded in each curve, comes back as a neutral at the OETF's 0.409.
        for curve in [DirectLogCST.LogCurve.logC3, .vLog] {
            let v = curve.fromLinear(0.18)
            let profile: DirectLogCST.Profile = curve == .logC3 ? .arriLogC3 : .panasonicVLog
            let out = DirectLogCST.develop([v, v, v], profile: profile)
            XCTAssertEqual(out[0], 0.409, accuracy: 0.002)
            XCTAssertEqual(out[0], out[1], accuracy: 1e-9)
            XCTAssertEqual(out[1], out[2], accuracy: 1e-9)
        }
    }

    func testBlackIsBlack() {
        for profile in DirectLogCST.Profile.allCases {
            let out = DirectLogCST.develop([0, 0, 0], profile: profile)
            for c in out { XCTAssertEqual(c, 0, accuracy: 1e-9) }
        }
    }

    /// The transform is a transform: a saturated colour stays saturated, and the curve is monotonic in
    /// luminance, which is what tells a wrong gamut (a hue shift) from a wrong curve (a level shift).
    func testDevelopedRampIsMonotonic() {
        for profile in DirectLogCST.Profile.allCases {
            var previous = -1.0
            for i in 0 ... 32 {
                let v = Double(i) / 32
                let lum = DirectLogCST.develop([v, v, v], profile: profile).reduce(0, +) / 3
                XCTAssertGreaterThanOrEqual(lum, previous - 1e-9, "\(profile) at \(v)")
                previous = lum
            }
        }
    }

    // MARK: profiles from the file name

    func testProfilesComeFromThePlatformMetadata() {
        XCTAssertEqual(DirectLogCST.profile(colorSpace: "ARRI Wide Gamut 3", transfer: "ARRI Log C3"),
                       .arriLogC3)
        // MotionCam on Android writes the transfer only: the camera's own gamut is the assumption.
        XCTAssertEqual(DirectLogCST.profile(colorSpace: nil, transfer: "ARRI Log C3"), .arriLogC3)
        XCTAssertEqual(DirectLogCST.profile(colorSpace: "Panasonic V-Gamut", transfer: "Panasonic V-Log"),
                       .panasonicVLog)
        // A log transfer paired with a gamut this app has no maths for is left alone rather than guessed at.
        XCTAssertNil(DirectLogCST.profile(colorSpace: "Sony S-Gamut3", transfer: "ARRI Log C3"))
        XCTAssertNil(DirectLogCST.profile(colorSpace: nil, transfer: "BT.709"))
        XCTAssertNil(DirectLogCST.profile(colorSpace: "ARRI Wide Gamut 3", transfer: nil))
    }

    /// The HEVC sample: its stream claims `bt2020` primaries, which matched no profile, so that clip sat flat
    /// while the other three developed. The name says what the camera did; the name wins.
    func testTheNameBeatsTheContainerTags() {
        let names = ["261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov",   // HEVC, stream says bt2020
                     "261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov",   // CineForm, bayer
                     "261129_172313_VIDEO_117mm_LogC3_ARRI-WG3.mov",   // ProRes
                     "261129_172323_VIDEO_117mm_LogC3_ARRI-WG3.mov"]   // APV
        for name in names {
            XCTAssertEqual(DirectLogCST.profile(filename: name, colorSpace: "bt2020",
                                                transfer: "ARRI Log C3"), .arriLogC3, name)
        }
        // And with nothing useful in the columns at all, the name still answers.
        XCTAssertEqual(DirectLogCST.profile(filename: names[0], colorSpace: nil, transfer: nil), .arriLogC3)
        // A name that says nothing falls back to the catalogue, so a clip indexed before the name was parsed
        // still develops.
        XCTAssertEqual(DirectLogCST.profile(filename: "IMG_0001.mov", colorSpace: "Panasonic V-Gamut",
                                            transfer: "Panasonic V-Log"), .panasonicVLog)
        XCTAssertNil(DirectLogCST.profile(filename: "IMG_0001.mov", colorSpace: nil, transfer: nil))
    }

    /// MotionCam writes `ARRI-WG3`, with a hyphen: the gamut table has to read that spelling too, or every
    /// chip in the app says the transfer and never the gamut.
    func testHyphenatedGamutNamesAreRead() {
        let recording = DirectLog.recognise(filename: "261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov")
        XCTAssertEqual(recording?.colorSpace, "ARRI Wide Gamut 3")
        XCTAssertEqual(recording?.transfer, "ARRI Log C3")
        XCTAssertEqual(recording?.badge, "AWG3 · Log C3")
    }

    // MARK: cube

    func testCubeCarriesTheTransform() {
        let lines = ColourLUT.directLogCube(.arriLogC3).split(separator: "\n")
        let n = ColourLUT.size
        XCTAssertTrue(lines.contains("LUT_3D_SIZE \(n)"))
        let body = lines.filter { $0.first?.isNumber == true }
        XCTAssertEqual(body.count, n * n * n)
        // Red varies fastest: the last entry of the middle grey ramp must be the developed mid grey.
        let mid = n / 2
        let index = mid + mid * n + mid * n * n
        let entry = body[index].split(separator: " ").compactMap { Double($0) }
        let want = DirectLogCST.develop([Double(mid) / Double(n - 1), Double(mid) / Double(n - 1),
                                         Double(mid) / Double(n - 1)], profile: .arriLogC3)
        for c in 0 ..< 3 { XCTAssertEqual(entry[c], want[c], accuracy: 1e-5) }
    }

    // MARK: end to end

    /// The real thing: `ffmpeg` decodes a sample clip, applies the generated cube, and the pixels that come
    /// back are compared with `develop` here. This is the test that would have caught a cube written in the
    /// wrong channel order, applied before the range conversion, or with the transform inverted.
    ///
    /// Skipped on a machine without the sample footage (it lives in the owner's scratch directory).
    func testFFmpegAppliesTheSameTransform() throws {
        let sample = URL(fileURLWithPath: NSString(string:
            "~/.hermes/cache/scratch/dl-samples/261129_172313_VIDEO_117mm_LogC3_ARRI-WG3.mov")
            .expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("no sample footage at \(sample.path)")
        }
        let cube = try XCTUnwrap(ColourLUT.directLogURL(.arriLogC3), "could not write the cube")

        func frame(_ filter: String) throws -> Data {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
            process.arguments = ["-v", "error", "-ss", "2", "-i", sample.path, "-frames:v", "1",
                                 "-vf", filter, "-pix_fmt", "rgb24", "-f", "rawvideo", "-"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            return data
        }
        let width = 64, height = 36
        let log = try frame("scale=\(width):\(height)")
        let developed = try frame("scale=\(width):\(height),lut3d=\(cube.path)")
        XCTAssertEqual(log.count, width * height * 3)
        XCTAssertEqual(developed.count, log.count)

        var errors: [Int] = []
        for i in stride(from: 0, to: log.count, by: 3) {
            let rgb = (0 ..< 3).map { Double(log[i + $0]) / 255 }
            let want = DirectLogCST.develop(rgb, profile: .arriLogC3)
            for c in 0 ..< 3 {
                errors.append(abs(Int((want[c] * 255).rounded()) - Int(developed[i + c])))
            }
        }
        let sorted = errors.sorted()
        let mean = Double(errors.reduce(0, +)) / Double(errors.count)
        // A 33³ cube is a piecewise interpolation of a non-linear curve: a level or two is the format, not
        // an error. Ten is not — that is a different transform.
        XCTAssertLessThan(mean, 2, "mean difference from the maths")
        XCTAssertLessThanOrEqual(sorted[sorted.count * 99 / 100], 6, "99th percentile")
        XCTAssertLessThanOrEqual(sorted.last ?? 0, 12, "worst pixel")
    }
}
