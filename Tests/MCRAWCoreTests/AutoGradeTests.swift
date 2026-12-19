import simd
import XCTest
@testable import MCRAWCore

/// Auto white balance, auto exposure and the grey picker, on scenes whose light is known.
final class AutoGradeTests: XCTestCase {
    /// How far from grey a pixel is, 0 = grey.
    private func cast(_ p: SIMD3<Double>) -> Double { p.max() / max(p.min(), 1e-9) - 1 }

    private func graded(_ p: SIMD3<Double>, _ w: AutoGrade.White, _ colour: CameraColour?, _ input: DirectLogCST.Profile?) -> SIMD3<Double> {
        var g = Grade(); g.base = .standard; g.neutraliseClipped = 0
        g.temperature = w.temperature; g.tint = w.tint
        return GradePipeline(grade: g, colour: colour, input: input).evaluate(linear: p)
    }

    /// What the decoder delivers for a grey under this light, when the camera balanced for another.
    private func grey(_ level: Double, under t: Double, _ tint: Double, _ c: CameraColour) -> SIMD3<Double> {
        let p = c.whiteBalance(temperature: t, tint: tint)!.inverse * SIMD3(repeating: 1)
        return p / p.max() * level
    }

    // MARK: picker

    func testPickedGreyComesOutGreyInRaw() throws {
        let c = ColourFixture.colour
        for (t, tint) in [(2800.0, 5.0), (4082, -15.8), (5600, 10), (7500, -20)] {
            let p = grey(0.3, under: t, tint, c)
            let w = try AutoGrade.white(grey: p, colour: c)
            XCTAssertEqual(w.temperature, t, accuracy: t * 0.01)
            XCTAssertEqual(w.tint, tint, accuracy: 1)
            XCTAssertLessThan(cast(graded(p, w, c, nil)), 0.005)
        }
    }

    func testPickedGreyComesOutGreyInLogMovies() throws {
        for input in [DirectLogCST.Profile.arriLogC3, .panasonicVLog, .appleLog] {
            for p in [SIMD3(0.35, 0.3, 0.2), SIMD3(0.2, 0.22, 0.3), SIMD3(0.3, 0.26, 0.28)] {
                let w = try AutoGrade.white(grey: p, colour: nil, input: input)
                XCTAssertLessThan(cast(graded(p, w, nil, input)), 0.01, "\(input) \(p)")
            }
        }
    }

    func testPickerSaysWhySpotsCannotBeUsed() {
        func reason(_ p: SIMD3<Double>, _ c: CameraColour?, _ i: DirectLogCST.Profile?) -> AutoGrade.Failure? {
            do { _ = try AutoGrade.white(grey: p, colour: c, input: i); return nil } catch { return error as? AutoGrade.Failure }
        }
        XCTAssertEqual(reason(SIMD3(repeating: 0.001), nil, .arriLogC3), .tooDark)
        XCTAssertEqual(reason(SIMD3(repeating: 1.2), ColourFixture.colour, nil), .clipped)
        XCTAssertEqual(reason(SIMD3(0.5, 0.02, 0.01), nil, .arriLogC3), .tooColourful)
    }

    // MARK: auto white balance

    /// Greys of many brightnesses on a lawn under a blue sky, all lit by one light.
    private func scene(_ c: CameraColour, under t: Double, _ tint: Double, greys: Double) -> FrameSample {
        let light = c.whiteBalance(temperature: t, tint: tint)!.inverse
        var rng = SystemRandomNumberGeneratorSeeded(7), px: [SIMD3<Double>] = []
        let surfaces = [SIMD3(0.06, 0.12, 0.03), SIMD3(0.10, 0.17, 0.05), SIMD3(0.22, 0.12, 0.07), SIMD3(0.35, 0.05, 0.04)]
        for i in 0 ..< 160 * 90 {
            let n = { 1 + (Double.random(in: 0 ... 1, using: &rng) - 0.5) * 0.06 }
            var p = Double(i % 100) < greys * 100 ? SIMD3(repeating: Double.random(in: 0.05 ... 0.6, using: &rng))
                : surfaces[i / 7 % 4] * Double.random(in: 0.5 ... 1.5, using: &rng)
            p = light * p
            px.append(SIMD3(max(1e-4, p.x * n()), max(1e-4, p.y * n()), max(1e-4, p.z * n())))
        }
        return FrameSample(width: 160, height: 90, pixels: px)
    }

    func testAutoFindsTheLightAmongStrongColours() throws {
        let c = ColourFixture.colour
        for t in [3200.0, 4082, 5500] {
            let w = try AutoGrade.white(of: scene(c, under: t, -5, greys: 0.25), colour: c)
            XCTAssertEqual(1e6 / w.temperature, 1e6 / t, accuracy: 12, "\(t) K came out \(w)")
            XCTAssertEqual(w.tint, -5, accuracy: 8)
        }
    }

    func testAutoLeavesAColourTestCardAlone() {
        let card = FrameSample(width: 100, height: 100, pixels: (0 ..< 10000).map { $0 % 2 == 0 ? SIMD3(0.5, 0.02, 0.02) : SIMD3(0.02, 0.5, 0.03) })
        XCTAssertThrowsError(try AutoGrade.white(of: card, colour: nil, input: .arriLogC3))
    }

    /// A blown sky, magenta where green clipped first, covers a third of the frame and must not set the balance.
    func testBlownSkyDoesNotVote() throws {
        var px = [SIMD3<Double>](repeating: SIMD3(0.10, 0.10, 0.10), count: 10000)
        for i in 0 ..< 3500 { px[i] = SIMD3(2.0, 1.5, 2.6) }
        let w = try AutoGrade.white(of: FrameSample(width: 100, height: 100, pixels: px), colour: nil, input: .arriLogC3)
        XCTAssertLessThan(cast(graded(SIMD3(repeating: 0.1), w, nil, .arriLogC3)), 0.01)
    }

    // MARK: auto exposure

    private func flat(_ v: Double) -> FrameSample { FrameSample(width: 40, height: 30, pixels: Array(repeating: SIMD3(repeating: v), count: 1200)) }

    func testExposureMovesTowardsNormalAndStops() throws {
        let c = ColourFixture.colour
        XCTAssertEqual(try AutoGrade.exposure(of: flat(0.18), grade: Grade(), colour: c), 0, accuracy: 0.051)
        let dark = try AutoGrade.exposure(of: flat(0.045), grade: Grade(), colour: c)
        XCTAssertTrue((0.8 ... 1.9).contains(dark), "two stops under comes part of the way: \(dark)")
        let bright = try AutoGrade.exposure(of: flat(0.6), grade: Grade(), colour: c)
        XCTAssertTrue((-1.2 ... -0.5).contains(bright), "\(bright)")
        XCTAssertThrowsError(try AutoGrade.exposure(of: flat(0.0001), grade: Grade(), colour: c))
    }

    func testExposureKeepsHighlightsAndIgnoresItsOwnSlider() throws {
        var px = [SIMD3<Double>](repeating: SIMD3(repeating: 0.02), count: 1200)
        for i in 0 ..< 60 { px[i] = SIMD3(repeating: 0.8) }
        let f = FrameSample(width: 40, height: 30, pixels: px)
        var g = Grade(); g.base = .standard
        let ev = try AutoGrade.exposure(of: f, grade: g, colour: nil, input: .arriLogC3)
        XCTAssertLessThanOrEqual(0.8 * pow(2, ev), 1.03)
        g.exposure = 2
        XCTAssertEqual(try AutoGrade.exposure(of: f, grade: g, colour: nil, input: .arriLogC3), ev, "pressing Auto twice changes nothing")
    }

    func testApplyingAutoKeepsTheOtherSliders() throws {
        var g = Grade(); g.contrast = 25; g.saturation = -10; g.exposure = 2; g.base = .standard
        let new = try AutoGrade.apply(to: g, frame: flat(0.18), colour: nil, input: .arriLogC3)
        XCTAssertTrue(new.balanced)
        XCTAssertEqual(new.grade.exposure, 0, accuracy: 0.051)
        var rest = new.grade; rest.exposure = 2; rest.temperature = nil; rest.tint = nil
        XCTAssertEqual(rest, g)
        // Nothing grey: the balance stays, the exposure still moves.
        let red = FrameSample(width: 40, height: 30, pixels: Array(repeating: SIMD3(0.06, 0.002, 0.001), count: 1200))
        let only = try AutoGrade.apply(to: g, frame: red, colour: nil, input: .arriLogC3)
        XCTAssertFalse(only.balanced); XCTAssertNil(only.grade.temperature)
    }

    // MARK: reading frames

    func testTapTurnsWithThePictureAndFindsFramesByNumber() throws {
        let w = 64, h = 32
        for (rotation, at) in [(0, (0.1, 0.1)), (90, (0.9, 0.1)), (180, (0.9, 0.9)), (270, (0.1, 0.9))] {
            // Grey, with one bright corner: top left as stored.
            var codes = [UInt16](repeating: 1000, count: w * h) + [UInt16](repeating: 2048, count: w * h * 2)
            for y in 0 ..< h / 4 { for x in 0 ..< w / 4 { codes[y * w + x] = 2500 } }
            let tap = FrameTap()
            codes.withUnsafeBytes { tap.take($0.baseAddress!, width: w, height: h, rotation: rotation, input: nil, frame: 12) }
            XCTAssertNil(tap.sample(frame: 11))
            let s = try XCTUnwrap(tap.sample(frame: 12))
            XCTAssertEqual(s.width, rotation % 180 == 0 ? w : h)
            let corner = try XCTUnwrap(s.average(at: at.0, at.1)), middle = try XCTUnwrap(s.average(at: 0.5, 0.5))
            XCTAssertEqual(middle.y, AppleLog.toLinear((1000 - 256) / 3504 * 255 / 256), accuracy: 1e-6)
            XCTAssertGreaterThan(corner.y, middle.y * 5, "rotation \(rotation)")
            XCTAssertLessThan(cast(corner), 1e-6)
        }
    }

    func testClicksLandOnThePictureFittedAndZoomed() {
        let frame = CGSize(width: 900, height: 500), mid = CGPoint(x: 0.5, y: 0.5)
        let fit = CGSize(width: 800, height: 500)
        XCTAssertEqual(PicturePoint.at(CGPoint(x: 50, y: 0), frame: frame, size: fit, focus: mid), CGPoint(x: 0, y: 0))
        XCTAssertNil(PicturePoint.at(CGPoint(x: 20, y: 100), frame: frame, size: fit, focus: mid), "the black beside it")
        let p = PicturePoint.at(CGPoint(x: 450, y: 250), frame: frame, size: CGSize(width: 4000, height: 2500), focus: CGPoint(x: 0.3, y: 0.7))!
        XCTAssertEqual(p.x, 0.3, accuracy: 1e-9); XCTAssertEqual(p.y, 0.7, accuracy: 1e-9)
    }
}

/// Repeatable noise.
private struct SystemRandomNumberGeneratorSeeded: RandomNumberGenerator {
    var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) }
}
