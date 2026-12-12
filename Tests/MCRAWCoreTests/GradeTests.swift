import XCTest
import simd
@testable import MCRAWCore

/// The reference clip's (260101_142703) colour metadata, as the container stores it.
enum ColourFixture {
    static let metadata: [String: Any] = [
        "colorIlluminant1": "d65",
        "colorIlluminant2": "standarda",
        "colorMatrix1": [1.2265625, -0.484375, -0.21875, -0.328125, 1.3125, 0, -0.0390625, 0.21875, 0.5234375],
        "colorMatrix2": [2.046875, -1.21875, -0.5, -0.4609375, 1.4921875, 0.0390625, -0.0078125, 0.09375, 0.9375],
        "calibrationMatrix1": [0.9765625, 0, 0, 0, 1, 0, 0, 0, 0.984375],
        "calibrationMatrix2": [1, 0, 0, 0, 1, 0, 0, 0, 1],
        "forwardMatrix1": [0.4296875, 0.3125, 0.21875, 0.109375, 0.8359375, 0.0546875, -0.015625, -0.234375, 1.0703125],
        "forwardMatrix2": [0.4296875, 0.3125, 0.21875, 0.109375, 0.8359375, 0.0546875, -0.015625, -0.234375, 1.0703125],
    ]
    static let neutral = [0.5693359375, 1.0, 0.650390625]
    static var colour: CameraColour { CameraColour(metadata: metadata, asShotNeutral: neutral)! }
}

final class CameraColourTests: XCTestCase {
    func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tol: Double, file: StaticString = #filePath, line: UInt = #line) {
        for i in 0 ..< 3 { XCTAssertEqual(a[i], b[i], accuracy: tol, file: file, line: line) }
    }

    func testAsShotWhiteRendersNeutral() {
        let c = ColourFixture.colour
        // The decoder's matrix takes the camera's white to equal BT.2020 R = G = B (Y = 1).
        assertClose(c.asShot.cameraToBT2020 * c.asShotNeutral, SIMD3(1, 1, 1), 1e-9)
        // Pinned from the port; the demo clips solve to plausible indoor whites (3400–4700 K).
        XCTAssertEqual(c.asShot.temperature, 4082, accuracy: 1)
        XCTAssertEqual(c.asShot.tint, -15.8, accuracy: 0.1)
    }

    func testTemperatureTintRoundTrip() {
        for t in stride(from: 2000.0, through: 12000, by: 500) {
            for tint in stride(from: -60.0, through: 60, by: 30) {
                let back = CameraColour.temperatureTint(CameraColour.xy(temperature: t, tint: tint))!
                XCTAssertEqual(back.temperature, t, accuracy: t * 1e-4)
                XCTAssertEqual(back.tint, tint, accuracy: 0.05)
            }
        }
    }

    func testAsShotWhiteBalanceIsIdentity() {
        let c = ColourFixture.colour
        let m = c.whiteBalance(temperature: c.asShot.temperature, tint: c.asShot.tint)!
        for i in 0 ..< 3 { for j in 0 ..< 3 { XCTAssertEqual(m[j][i], i == j ? 1 : 0, accuracy: 1e-6) } }
    }

    func testWhiteBalanceNeutralisesThatLight() {
        // A grey card lit at 3000 K, as the decoder rendered it with the as-shot white, comes out grey once
        // the white is set to 3000 K: the raw re-develop property the Bradford shift only approximated.
        let c = ColourFixture.colour
        for (t, tint) in [(3000.0, 0.0), (5500, 10), (7500, -20)] {
            let grey = c.neutral(temperature: t, tint: tint)!
            let decoded = c.asShot.cameraToBT2020 * grey
            let fixed = c.whiteBalance(temperature: t, tint: tint)! * decoded
            assertClose(fixed / fixed.y, SIMD3(1, 1, 1), 1e-6)
        }
    }

    func testLowerKelvinIsBluer() {
        // Lightroom's sense: declaring warmer light than as shot cools the picture.
        let c = ColourFixture.colour
        let grey = SIMD3<Double>(0.18, 0.18, 0.18)
        let cooler = c.whiteBalance(temperature: c.asShot.temperature - 800, tint: c.asShot.tint)! * grey
        let warmer = c.whiteBalance(temperature: c.asShot.temperature + 800, tint: c.asShot.tint)! * grey
        XCTAssertGreaterThan(cooler.z / cooler.x, 1.05)
        XCTAssertLessThan(warmer.z / warmer.x, 0.95)
    }

    func testColorMatrixOnlyProfileSolves() {
        var m = ColourFixture.metadata
        m["forwardMatrix1"] = nil; m["forwardMatrix2"] = nil
        let c = CameraColour(metadata: m, asShotNeutral: ColourFixture.neutral)!
        XCTAssertTrue(c.isColorMatrixOnly)
        // Neutral, but at the camera's own white luminance: this path adapts without normalising Y.
        let white = c.asShot.cameraToBT2020 * c.asShotNeutral
        assertClose(white / white.y, SIMD3(1, 1, 1), 1e-6)   // the white solve stops at 1e-7 in xy
    }

    func testRefusesWhatTheDecoderRefuses() {
        var oneForward = ColourFixture.metadata
        oneForward["forwardMatrix2"] = nil
        XCTAssertNil(CameraColour(metadata: oneForward, asShotNeutral: ColourFixture.neutral))
        var sameLight = ColourFixture.metadata
        sameLight["colorIlluminant2"] = "d65"
        XCTAssertNil(CameraColour(metadata: sameLight, asShotNeutral: ColourFixture.neutral))
        XCTAssertNil(CameraColour(metadata: ColourFixture.metadata, asShotNeutral: [0.5, 0, 0.6]))
        XCTAssertNil(CameraColour(metadata: ColourFixture.metadata, asShotNeutral: [0.5, 1]))
        XCTAssertNil(CameraColour(metadata: [:], asShotNeutral: ColourFixture.neutral))
    }

    func testReadsNestedAndNumericForms() {
        var m = ColourFixture.metadata
        m["colorIlluminant1"] = 21
        m["colorIlluminant2"] = 17
        m["forwardMatrix1"] = [[0.4296875, 0.3125, 0.21875], [0.109375, 0.8359375, 0.0546875], [-0.015625, -0.234375, 1.0703125]]
        let c = CameraColour(metadata: m, asShotNeutral: ColourFixture.neutral)!
        XCTAssertEqual(c, ColourFixture.colour)
    }
}

final class GradeTests: XCTestCase {
    static func log(_ linear: Double) -> Double { AppleLog.fromLinear(linear) }

    // MARK: identity

    func testDefaultGradeIsTheStandardCube() throws {
        let standard = try CubeFile.parse(ColourLUT.cube())
        for colour in [nil, ColourFixture.colour] {
            let graded = GradeCube.build(grade: Grade.std, colour: colour, look: nil, size: ColourLUT.size)
            XCTAssertEqual(graded.size, standard.size)
            var worst: Float = 0
            for i in 0 ..< graded.values.count where i % 4 != 3 {
                worst = max(worst, abs(graded.values[i] - standard.values[i]))
            }
            // The plan asks for ≤ 1/255; the only difference is the standard file's six decimals.
            XCTAssertLessThan(worst, 1e-5)
        }
    }

    func testDefaultPipelineIsIdentity() {
        XCTAssertTrue(GradePipeline(grade: Grade.std, colour: ColourFixture.colour).isIdentity)
        XCTAssertTrue(GradePipeline(grade: Grade.std, colour: nil).isIdentity)
        var asShot = Grade.std
        let c = ColourFixture.colour
        asShot.temperature = c.asShot.temperature; asShot.tint = c.asShot.tint
        XCTAssertTrue(GradePipeline(grade: asShot, colour: c).isIdentity)
    }

    func testLogRoundTrip() {
        for v in stride(from: 0.0, through: 1.0, by: 0.01) {
            XCTAssertEqual(AppleLog.fromLinear(AppleLog.toLinear(v)), v, accuracy: 1e-9)
        }
    }

    // MARK: each slider

    func lightness(_ grade: Grade, _ linear: Double, colour: CameraColour? = nil) -> Double {
        let v = Self.log(linear)
        let out = GradePipeline(grade: grade, colour: colour).evaluate(SIMD3(v, v, v))
        return AppleLog.toLinear(out.y)
    }

    func testExposureIsStops() {
        var g = Grade.std
        for ev in [-2.0, -1, 1, 2] {
            g.exposure = ev
            XCTAssertEqual(lightness(g, 0.18), 0.18 * pow(2, ev), accuracy: 1e-6)
        }
    }

    func testExposureIsMonotonic() {
        var last = -Double.infinity
        for ev in stride(from: -4.0, through: 4, by: 0.25) {
            var g = Grade.std; g.exposure = ev
            let y = lightness(g, 0.05)
            XCTAssertGreaterThan(y, last)
            last = y
        }
    }

    func testContrastPivotsOnGrey() {
        var g = Grade.std; g.contrast = 60
        XCTAssertEqual(lightness(g, 0.18), 0.18, accuracy: 1e-9)
        XCTAssertGreaterThan(lightness(g, 0.72), 0.72)
        XCTAssertLessThan(lightness(g, 0.045), 0.045)
        g.contrast = -60
        XCTAssertLessThan(lightness(g, 0.72), 0.72)
        XCTAssertGreaterThan(lightness(g, 0.045), 0.045)
    }

    func testHighlightsAndShadowsMoveTheirEnds() {
        var g = Grade.std; g.highlights = -80
        XCTAssertLessThan(lightness(g, 2.0), 2.0)
        XCTAssertEqual(lightness(g, 0.05), 0.05, accuracy: 1e-9)
        g = Grade.std; g.shadows = 80
        XCTAssertGreaterThan(lightness(g, 0.01), 0.01)
        XCTAssertEqual(lightness(g, 1.0), 1.0, accuracy: 1e-9)
    }

    func testToneCurveNeverFolds() {
        for c in [-100.0, 0, 100] {
            for h in [-100.0, 0, 100] {
                for s in [-100.0, 0, 100] {
                    var g = Grade.std; g.contrast = c; g.highlights = h; g.shadows = s
                    let p = GradePipeline(grade: g, colour: nil)
                    var last = -Double.infinity
                    for x in stride(from: 0.0, through: 4, by: 0.002) {
                        let y = p.tone(x)
                        XCTAssertGreaterThanOrEqual(y, last - 1e-12, "c \(c) h \(h) s \(s) at \(x)")
                        last = y
                    }
                }
            }
        }
    }

    func testCubeIsMonotonicInEachSlider() {
        // Through the whole table (output transform included), a grey ramp stays ordered at every extreme.
        for (keyPath, values) in [(\Grade.exposure, [-4.0, 4]), (\Grade.contrast, [-100.0, 100]),
                                  (\Grade.highlights, [-100.0, 100]), (\Grade.shadows, [-100.0, 100])] {
            for v in values {
                var g = Grade.std; g[keyPath: keyPath] = v
                let cube = GradeCube.build(grade: g, colour: ColourFixture.colour, look: nil, size: 17)
                var last = -1.0
                for i in 0 ..< 17 {
                    let y = cube.sample(Double(i) / 16, Double(i) / 16, Double(i) / 16)[1]
                    XCTAssertGreaterThanOrEqual(y, last - 1e-6, "\(keyPath) = \(v), node \(i)")
                    last = y
                }
            }
        }
    }

    func testTemperatureWithoutAProfileUsesAGenericShift() {
        var g = Grade.std; g.temperature = 5000
        let v = Self.log(0.18)
        let out = GradePipeline(grade: g, colour: nil).evaluate(SIMD3(v, v, v))
        XCTAssertGreaterThan(out.z, out.x)   // warmer light declared → bluer picture
        g.temperature = 6500
        XCTAssertTrue(GradePipeline(grade: g, colour: nil).isIdentity)
    }

    // MARK: clipped highlights

    /// The decoder's purple plateau where the raw clipped on all three channels (S2b, clip 165027).
    static let plateau = SIMD3<Double>(3.17, 1.66, 4.54)

    func saturation(_ log: SIMD3<Double>) -> Double {
        let lin = SIMD3(AppleLog.toLinear(log.x), AppleLog.toLinear(log.y), AppleLog.toLinear(log.z))
        return (lin.max() - lin.min()) / lin.max()
    }

    func testNeutralisingTakesTheColourOutOfClippedAreasWhenPulled() {
        let c = ColourFixture.colour
        // The plateau sits past the camera's clip point through this profile too.
        XCTAssertGreaterThan((c.bt2020ToCamera * Self.plateau).max(), 1)
        let input = SIMD3(Self.log(Self.plateau.x), Self.log(Self.plateau.y), Self.log(Self.plateau.z))
        var g = Grade.std; g.exposure = -1.5
        let pulled = GradePipeline(grade: g, colour: c).evaluate(input)
        g.neutraliseClipped = 0
        let raw = GradePipeline(grade: g, colour: c).evaluate(input)
        XCTAssertLessThan(saturation(pulled), 0.05)
        XCTAssertGreaterThan(saturation(raw), 0.5)
    }

    func testNeutralisingLeavesUnclippedColourAlone() {
        let c = ColourFixture.colour
        let skin = SIMD3<Double>(0.30, 0.18, 0.12)
        let input = SIMD3(Self.log(skin.x), Self.log(skin.y), Self.log(skin.z))
        var g = Grade.std; g.exposure = -1.5
        let a = GradePipeline(grade: g, colour: c).evaluate(input)
        g.neutraliseClipped = 0
        let b = GradePipeline(grade: g, colour: c).evaluate(input)
        for i in 0 ..< 3 { XCTAssertEqual(a[i], b[i], accuracy: 1e-12) }
    }

    func testNeutralisingRampsInWithThePull() {
        let c = ColourFixture.colour
        let input = SIMD3(Self.log(Self.plateau.x), Self.log(Self.plateau.y), Self.log(Self.plateau.z))
        var last = Double.infinity
        for ev in [0.0, -0.1, -0.25, -0.4, -0.5, -1] {
            var g = Grade.std; g.exposure = ev
            let s = saturation(GradePipeline(grade: g, colour: c).evaluate(input))
            XCTAssertLessThanOrEqual(s, last + 1e-12)
            last = s
        }
        var brighter = Grade.std; brighter.exposure = 1
        XCTAssertEqual(GradePipeline(grade: brighter, colour: c).neutralStrength, 0)
    }

    // MARK: looks

    /// A stand-in derived look: a mild warm, crushed curve, already in 0…1.
    static let look = CubeFile.make(size: 33) { r, g, b in [min(1, r * 0.9 + 0.05), g * 0.85, b * 0.7 + 0.02] }

    func testFullStrengthLookIsTheDerivedCube() {
        var g = Grade.std; g.lookID = "x"; g.lookStrength = 1
        let built = GradeCube.build(grade: g, colour: nil, look: Self.look, size: 33)
        for i in 0 ..< built.values.count where i % 4 != 3 {
            XCTAssertEqual(built.values[i], Self.look.values[i], accuracy: 1e-6)
        }
    }

    func testLookStrengthMixesWithStandard() throws {
        let standard = GradeCube.build(grade: Grade.std, colour: nil, look: nil, size: 33)
        var g = Grade.std; g.lookID = "x"; g.lookStrength = 0
        let none = GradeCube.build(grade: g, colour: nil, look: Self.look, size: 33)
        XCTAssertEqual(none.values, standard.values)
        g.lookStrength = 0.5
        let half = GradeCube.build(grade: g, colour: nil, look: Self.look, size: 33)
        for i in stride(from: 0, to: half.values.count, by: 97) where i % 4 != 3 {
            XCTAssertEqual(half.values[i], (standard.values[i] + Self.look.values[i]) / 2, accuracy: 1e-6)
        }
    }

    func testGradeRunsBeforeTheLook() {
        // The look sees graded Apple Log: one stop down, then the look, equals the look sampled at -1 EV.
        var g = Grade.std; g.lookID = "x"; g.exposure = -1
        let built = GradeCube.build(grade: g, colour: nil, look: Self.look, size: 33)
        let v = 0.6
        let down = Self.log(AppleLog.toLinear(v) / 2)
        let want = Self.look.sample(down, down, down)
        let got = built.sample(v, v, v)
        for i in 0 ..< 3 { XCTAssertEqual(got[i], want[i], accuracy: 2e-3) }
    }

    // MARK: storage

    func testPayloadRoundTripAndDefaults() throws {
        var g = Grade.std; g.exposure = 0.7; g.temperature = 5200; g.lookID = "abc"; g.lookStrength = 0.6
        XCTAssertEqual(try Grade.decode(payload: try g.payload()), g)
        XCTAssertEqual(try g.payload(), try g.payload())
        // Keys missing from an older or newer payload take their defaults.
        let sparse = try Grade.decode(payload: #"{"exposure":-1}"#)
        XCTAssertEqual(sparse.exposure, -1)
        XCTAssertEqual(sparse.neutraliseClipped, 1)
        XCTAssertEqual(sparse.lookStrength, 1)
        XCTAssertNil(sparse.temperature)
    }

    func testClamping() {
        var g = Grade.std; g.exposure = 9; g.contrast = -400; g.temperature = 900; g.lookStrength = 2; g.shadows = .nan
        let c = g.clamped()
        XCTAssertEqual(c.exposure, 4); XCTAssertEqual(c.contrast, -100); XCTAssertEqual(c.temperature, 2000)
        XCTAssertEqual(c.lookStrength, 1); XCTAssertEqual(c.shadows, 0)
    }

    func testCatalogStoresGradesByRecording() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grades-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))

        XCTAssertNil(try cat.grade(fingerprint: "a"))
        var g = Grade.std; g.exposure = -0.5; g.highlights = -40
        try cat.setGrade(g, fingerprint: "a")
        var h = Grade.std; h.temperature = 3200
        try cat.setGrade(h, fingerprint: "b")
        XCTAssertEqual(try cat.grade(fingerprint: "a"), g)
        XCTAssertEqual(try cat.grades(fingerprints: ["a", "b", "c", ""]), ["a": g, "b": h])

        // Stored clamped; a reset (default or nil) removes the row.
        var wild = Grade.std; wild.exposure = 12
        try cat.setGrade(wild, fingerprint: "a")
        XCTAssertEqual(try cat.grade(fingerprint: "a")?.exposure, 4)
        try cat.setGrade(Grade(), fingerprint: "a")
        XCTAssertNil(try cat.grade(fingerprint: "a"))
        try cat.setGrade(nil, fingerprint: "b")
        XCTAssertNil(try cat.grade(fingerprint: "b"))

        XCTAssertThrowsError(try cat.setGrade(g, fingerprint: "")) { error in
            XCTAssertEqual(error as? Catalog.GradeError, .noFingerprint)
        }

        // Survives reopening.
        try cat.setGrade(g, fingerprint: "z")
        let again = try Catalog(url: dir.appendingPathComponent("t.db"))
        XCTAssertEqual(try again.grade(fingerprint: "z"), g)
    }

    func testBuildTimes() {
        // Not asserted (debug builds vary); printed for the record against S1's release numbers.
        for size in [GradeCube.draftSize, GradeCube.finalSize] {
            var g = Grade.std; g.exposure = -0.5; g.contrast = 20
            let t0 = Date()
            _ = GradeCube.build(grade: g, colour: ColourFixture.colour, look: nil, size: size)
            print(String(format: "grade cube %d³: %.1f ms", size, Date().timeIntervalSince(t0) * 1000))
        }
    }
}

final class GradeColourTests: XCTestCase {
    func run(_ g: Grade, _ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let log = SIMD3(AppleLog.fromLinear(rgb.x), AppleLog.fromLinear(rgb.y), AppleLog.fromLinear(rgb.z))
        let out = GradePipeline(grade: g, colour: nil).evaluate(log)
        return SIMD3(AppleLog.toLinear(out.x), AppleLog.toLinear(out.y), AppleLog.toLinear(out.z))
    }

    func chroma(_ v: SIMD3<Double>) -> Double { (v.max() - v.min()) / v.max() }

    func testSaturationLeavesGreyAndScalesColour() {
        let grey = SIMD3<Double>(0.18, 0.18, 0.18), skin = SIMD3<Double>(0.30, 0.18, 0.12)
        for s in [-100.0, -40, 40, 100] {
            var g = Grade.std; g.saturation = s
            let out = run(g, grey)
            for i in 0 ..< 3 { XCTAssertEqual(out[i], 0.18, accuracy: 1e-9) }
            XCTAssertEqual(s > 0, chroma(run(g, skin)) > chroma(skin))
        }
        var mono = Grade.std; mono.saturation = -100
        XCTAssertLessThan(chroma(run(mono, skin)), 1e-9)
    }

    func testVibranceFavoursMutedColours() {
        var g = Grade.std; g.vibrance = 80
        let muted = SIMD3<Double>(0.20, 0.18, 0.16), vivid = SIMD3<Double>(0.40, 0.08, 0.04)
        let gainMuted = chroma(run(g, muted)) / chroma(muted)
        let gainVivid = chroma(run(g, vivid)) / chroma(vivid)
        XCTAssertGreaterThan(gainMuted, gainVivid)
        XCTAssertGreaterThan(gainVivid, 1 - 1e-9)
    }

    func testWhitesAndBlacksWorkAtTheEnds() {
        func y(_ g: Grade, _ v: Double) -> Double { run(g, SIMD3(repeating: v)).y }
        var g = Grade.std; g.whites = -100
        XCTAssertLessThan(y(g, 4.0), 4.0)
        XCTAssertEqual(y(g, 0.18), 0.18, accuracy: 1e-9)
        g = Grade.std; g.blacks = 100
        XCTAssertGreaterThan(y(g, 0.002), 0.002)
        XCTAssertEqual(y(g, 0.18), 0.18, accuracy: 1e-9)
    }

    func testFullToneCurveNeverFolds() {
        let extremes = [-100.0, 100]
        for c in extremes { for h in extremes { for s in extremes { for w in extremes { for b in extremes {
            var g = Grade.std; g.contrast = c; g.highlights = h; g.shadows = s; g.whites = w; g.blacks = b
            let p = GradePipeline(grade: g, colour: nil)
            var last = -Double.infinity
            for x in stride(from: 0.0, through: 4, by: 0.002) {
                let v = p.tone(x)
                XCTAssertGreaterThanOrEqual(v, last - 1e-12, "c\(c) h\(h) s\(s) w\(w) b\(b) at \(x)")
                last = v
            }
        } } } } }
    }

    func testOldPayloadsReadNewFieldsAsZero() throws {
        let g = try Grade.decode(payload: #"{"exposure":0.5,"contrast":10}"#)
        XCTAssertEqual(g.saturation, 0); XCTAssertEqual(g.vibrance, 0); XCTAssertEqual(g.whites, 0); XCTAssertEqual(g.blacks, 0)
    }
}

final class DNGGradeTests: XCTestCase {
    /// A little-endian DNG-shaped TIFF: the fixture's colour tags, an as-shot neutral and a 4-byte strip.
    static func makeDNG() -> Data {
        var entries: [(tag: UInt16, type: UInt16, count: UInt32, payload: [UInt8])] = []
        func le32(_ v: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) } }
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        func srat(_ v: [Double]) -> [UInt8] { v.flatMap { le32(UInt32(bitPattern: Int32(($0 * 1e6).rounded()))) + le32(1_000_000) } }
        func rat(_ v: [Double]) -> [UInt8] { v.flatMap { le32(UInt32(($0 * 1e6).rounded())) + le32(1_000_000) } }
        let m = ColourFixture.metadata
        func nums(_ k: String) -> [Double] { (m[k] as! [Double]) }
        entries.append((256, 4, 1, le32(2)))
        entries.append((257, 4, 1, le32(2)))
        entries.append((273, 4, 1, []))            // strip offset, filled below
        entries.append((50721, 10, 9, srat(nums("colorMatrix1"))))
        entries.append((50722, 10, 9, srat(nums("colorMatrix2"))))
        entries.append((50728, 5, 3, rat(ColourFixture.neutral)))
        entries.append((50778, 3, 1, le16(21)))
        entries.append((50779, 3, 1, le16(17)))
        entries.append((50964, 10, 9, srat(nums("forwardMatrix1"))))
        entries.append((50965, 10, 9, srat(nums("forwardMatrix2"))))
        var out: [UInt8] = [0x49, 0x49, 42, 0] + le32(8)
        let ifdSize = 2 + entries.count * 12 + 4
        var values: [UInt8] = []
        var fields: [[UInt8]] = []
        let valuesStart = 8 + ifdSize
        let strip: [UInt8] = [11, 22, 33, 44]
        for e in entries {
            if e.tag == 273 { fields.append([]); continue }
            if e.payload.count <= 4 { fields.append(e.payload + Array(repeating: 0, count: 4 - e.payload.count)) }
            else { fields.append(le32(UInt32(valuesStart + values.count))); values += e.payload }
        }
        let stripOffset = UInt32(valuesStart + values.count)
        out += le16(UInt16(entries.count))
        for (e, f) in zip(entries, fields) {
            out += le16(e.tag) + le16(e.type) + le32(e.count) + (e.tag == 273 ? le32(stripOffset) : f)
        }
        out += le32(0) + values + strip
        return Data(out)
    }

    func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("dnggrade-\(UUID().uuidString).dng")
    }

    func testBakesWhiteBalanceExposureAndTone() throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Self.makeDNG()
        try original.write(to: url)

        var g = Grade(); g.temperature = 5600; g.tint = 10; g.exposure = 0.7; g.contrast = 25; g.saturation = -30
        let summary = try DNGGrade.apply(g, to: url)
        XCTAssertEqual(summary.temperature, 5600)
        XCTAssertTrue(summary.xmp)

        let after = try Data(contentsOf: url)
        let tiff = try DNGGrade.TIFF(after)
        // A raw developer reading the new neutral with the file's matrices solves the white that was set.
        let colour = DNGGrade.colour(from: tiff)!
        XCTAssertEqual(colour.asShot.temperature, 5600, accuracy: 2)
        XCTAssertEqual(colour.asShot.tint, 10, accuracy: 0.2)
        XCTAssertEqual(tiff.srationals(50730)!.first!, 0.7, accuracy: 1e-6)
        let xmp = String(decoding: tiff.bytes(700)!, as: UTF8.self)
        XCTAssertTrue(xmp.contains(#"crs:Contrast2012="+25""#))
        XCTAssertTrue(xmp.contains(#"crs:Saturation="-30""#))
        XCTAssertTrue(xmp.contains(#"crs:Highlights2012="0""#))
        // The image data and every other tag are where they were.
        XCTAssertEqual(after.prefix(original.count).dropFirst(8), original.dropFirst(8))
        XCTAssertEqual(tiff.bytes(50721), try DNGGrade.TIFF(original).bytes(50721))
        XCTAssertEqual(tiff.entries.map(\.tag), tiff.entries.map(\.tag).sorted())

        // Baking twice adds to the baseline rather than replacing it.
        var more = Grade(); more.exposure = 0.3
        try DNGGrade.apply(more, to: url)
        XCTAssertEqual(try DNGGrade.TIFF(Data(contentsOf: url)).srationals(50730)!.first!, 1.0, accuracy: 1e-6)
    }

    func testDefaultGradeLeavesTheFileAlone() throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.makeDNG().write(to: url)
        XCTAssertTrue(try DNGGrade.apply(Grade(), to: url).isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), Self.makeDNG())
    }

    func testRefusesNonTIFF() {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        try? Data("hello world".utf8).write(to: url)
        var g = Grade(); g.exposure = 1
        XCTAssertThrowsError(try DNGGrade.apply(g, to: url))
    }
}

/// The tone controls act where a viewer sees them: each one is measured on screen values (0…255) through
/// the standard look, at the zone it is named for and away from it.
final class ToneZoneTests: XCTestCase {
    func screen(_ stops: Double, _ edit: (inout Grade) -> Void) -> Double {
        var g = Grade.std; edit(&g)
        let v = AppleLog.fromLinear(0.18 * pow(2, stops))
        let o = GradePipeline(grade: g, colour: nil).evaluate(SIMD3(v, v, v))
        return StandardLook.apply([o.x, o.y, o.z])[1] * 255
    }

    func testShadowsMoveTheLowerTonesNotTheEnds() {
        let base = screen(-2) { _ in }                       // screen ≈ 30
        XCTAssertGreaterThan(screen(-2) { $0.shadows = 100 }, base + 20)
        XCTAssertLessThan(screen(-2) { $0.shadows = -100 }, base - 10)
        XCTAssertEqual(screen(2.47) { $0.shadows = 100 }, 255, accuracy: 0.5)
        XCTAssertEqual(screen(-12) { $0.shadows = 100 }, screen(-12) { _ in }, accuracy: 1)
    }

    func testHighlightsRecoverWhatTheLookClips() {
        // 2 to 5 stops over grey is all 255 in the standard look; Highlights −100 separates it again.
        let recovered = [2.47, 3, 4, 5].map { s in screen(s) { $0.highlights = -100 } }
        XCTAssertEqual(recovered, recovered.sorted())
        XCTAssertLessThan(recovered.last!, 250)
        XCTAssertGreaterThan(recovered.last! - recovered.first!, 30)
        // Grey and the lower tones stay where they were.
        XCTAssertEqual(screen(0) { $0.highlights = -100 }, screen(0) { _ in }, accuracy: 0.5)
        XCTAssertEqual(screen(-2) { $0.highlights = -100 }, screen(-2) { _ in }, accuracy: 0.5)
        XCTAssertGreaterThan(screen(1.5) { $0.highlights = 100 }, screen(1.5) { _ in } + 15)
    }

    func testWhitesAndBlacksMoveTheirPoints() {
        XCTAssertLessThan(screen(2.47) { $0.whites = -100 }, 235)
        XCTAssertGreaterThan(screen(1.5) { $0.whites = 100 }, screen(1.5) { _ in } + 5)
        XCTAssertGreaterThan(screen(-12) { $0.blacks = 100 }, 8)
        XCTAssertLessThan(screen(-3) { $0.blacks = -100 }, screen(-3) { _ in } - 4)
        XCTAssertEqual(screen(0) { $0.blacks = -100 }, screen(0) { _ in }, accuracy: 0.5)
    }

    func testContrastIsAnSHoldingTheEnds() {
        XCTAssertEqual(screen(0) { $0.contrast = 100 }, screen(0) { _ in }, accuracy: 0.5)
        XCTAssertGreaterThan(screen(1.5) { $0.contrast = 100 }, screen(1.5) { _ in } + 10)
        XCTAssertLessThan(screen(-2) { $0.contrast = 100 }, screen(-2) { _ in } - 4)
        XCTAssertEqual(screen(-12) { $0.contrast = 100 }, 0, accuracy: 1)
        XCTAssertGreaterThan(screen(2.47) { $0.contrast = -100 }, 250)
    }
}

final class GradePasteTests: XCTestCase {
    func testPasteKeepsTheTargetsWhiteBalanceUnlessAsked() {
        var source = Grade(); source.exposure = 0.5; source.contrast = 20; source.temperature = 3200; source.tint = 10
        var target = Grade(); target.temperature = 5600; target.shadows = 40
        let kept = source.pasted(onto: target, whiteBalance: false)
        XCTAssertEqual(kept.temperature, 5600)
        XCTAssertNil(kept.tint)
        XCTAssertEqual(kept.exposure, 0.5)
        XCTAssertEqual(kept.shadows, 0, "everything but white balance comes from the copy")
        let all = source.pasted(onto: target, whiteBalance: true)
        XCTAssertEqual(all, source)
    }

    func testPastingAsShotOntoAnAsShotClipStaysDefault() {
        XCTAssertTrue(Grade().pasted(onto: Grade(), whiteBalance: false).isDefault)
    }

    func testPasteAndUndoThroughTheCatalogue() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("paste-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let catalog = try Catalog(url: dir.appendingPathComponent("c.db"))
        var a = Grade(); a.highlights = -60; a.temperature = 4000
        var b = Grade(); b.temperature = 6000
        try catalog.setGrade(b, fingerprint: "b")
        // Paste a onto b and onto an ungraded c, remembering what was there.
        var undo: [(String, Grade?)] = []
        for fp in ["b", "c"] {
            let old = try catalog.grade(fingerprint: fp)
            try catalog.setGrade(a.pasted(onto: old ?? Grade(), whiteBalance: false), fingerprint: fp)
            undo.append((fp, old))
        }
        XCTAssertEqual(try catalog.grade(fingerprint: "b")?.highlights, -60)
        XCTAssertEqual(try catalog.grade(fingerprint: "b")?.temperature, 6000)
        XCTAssertNil(try catalog.grade(fingerprint: "c")?.temperature)
        for (fp, old) in undo { try catalog.setGrade(old, fingerprint: fp) }
        XCTAssertEqual(try catalog.grade(fingerprint: "b"), b)
        XCTAssertNil(try catalog.grade(fingerprint: "c"))
    }
}

final class ExportPartsTests: XCTestCase {
    func testCleanWAVRoundTrips() throws {
        let pcm = PCMAudio(sampleRate: 48000, channels: 2, bitsPerSample: 16, samples: Data((0 ..< 4000).map { UInt8($0 & 0xff) }))
        let back = try PCMAudio.parseWAV(pcm.wavData())
        XCTAssertEqual(back.samples, pcm.samples)
        XCTAssertEqual(back.sampleRate, 48000)
        XCTAssertEqual(back.channels, 2)
    }

    func testOutputSizeRotatesAndFitsTheLongSide() {
        XCTAssertTrue(GradedExport.outputSize(width: 4080, height: 3060, rotation: 0, size: .original) == (4080, 3060))
        XCTAssertTrue(GradedExport.outputSize(width: 4080, height: 3060, rotation: 90, size: .original) == (3060, 4080))
        XCTAssertTrue(GradedExport.outputSize(width: 4080, height: 3060, rotation: 0, size: .hd) == (1920, 1440))
        XCTAssertTrue(GradedExport.outputSize(width: 4080, height: 3060, rotation: 270, size: .uhd) == (2880, 3840))
        XCTAssertTrue(GradedExport.outputSize(width: 1920, height: 1080, rotation: 0, size: .uhd) == (1920, 1080))
    }

    func testOutputNameNeverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clip = dir.appendingPathComponent("A_clip.mcraw").path
        XCTAssertEqual(GradedExport.outputURL(forClip: clip).lastPathComponent, "A_clip_graded.mov")
        FileManager.default.createFile(atPath: dir.appendingPathComponent("A_clip_graded.mov").path, contents: Data())
        XCTAssertEqual(GradedExport.outputURL(forClip: clip).lastPathComponent, "A_clip_graded 2.mov")
    }
}

extension Grade {
    /// The pointwise maths on the standard base: what these tests were written against, and what a grade
    /// stored before the raw base still renders as.
    static var std: Grade { var g = Grade(); g.base = .standard; return g }
}
