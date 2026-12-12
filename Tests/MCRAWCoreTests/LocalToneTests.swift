import Metal
import XCTest
@testable import MCRAWCore

/// The raw base's shoulder and the regional stage (Highlights, Shadows, Clarity) on CPU and GPU.
final class LocalToneTests: XCTestCase {
    /// Grey at `linear` through a grade, as display 0…255.
    private func display(_ linear: Double, _ g: Grade) -> Double {
        let v = AppleLog.fromLinear(linear)
        let o = GradePipeline(grade: g, colour: nil).evaluate(SIMD3(v, v, v))
        return StandardLook.apply([o.x, o.y, o.z])[1] * 255
    }

    func testNewGradesStartRawAndStoredOnesKeepStandard() throws {
        XCTAssertEqual(Grade().base, .raw)
        XCTAssertEqual(try Grade.decode(payload: #"{"exposure":0.5}"#).base, .standard)
        var g = Grade(); g.clarity = 30
        XCTAssertEqual(try Grade.decode(payload: try g.payload()), g)
    }

    func testRawBaseRollsOffWhatStandardClips() {
        let raw = Grade(), std = Grade.std
        // Below the knee the two are the same picture.
        for l in [0.01, 0.05, 0.18, 0.4] { XCTAssertEqual(display(l, raw), display(l, std), accuracy: 0.6, "\(l)") }
        // Standard clips from diffuse white up; raw keeps separating the stops the camera recorded.
        XCTAssertEqual(display(2, std), 255, accuracy: 0.5)
        XCTAssertEqual(display(8, std), 255, accuracy: 0.5)
        var last = 0.0
        for l in [0.8, 1, 2, 4, 8] {
            let d = display(l, raw)
            XCTAssertGreaterThan(d, last + 1, "\(l) linear")
            XCTAssertLessThan(d, 254.5)
            last = d
        }
        XCTAssertEqual(display(AppleLog.toLinear(1), raw), 255, accuracy: 0.5)
    }

    /// On a flat area the neighbourhood is the pixel, so the regional stage is the global curve.
    func testLocalStageOnAFlatAreaIsTheGlobalCurve() throws {
        var g = Grade(); g.highlights = -70; g.shadows = 55; g.exposure = 0.4
        let full = GradePipeline(grade: g, colour: nil)
        let after = GradePipeline(grade: g, colour: nil, stage: .afterLocal)
        let local = try XCTUnwrap(full.localTone(colour: nil))
        for l in [0.003, 0.02, 0.09, 0.18, 0.5, 1, 3, 8] {
            let v = AppleLog.fromLinear(l)
            let want = full.evaluate(SIMD3(v, v, v))
            let lin = local.apply(SIMD3(repeating: l), base: log2(l))
            let got = after.evaluate(SIMD3(AppleLog.fromLinear(lin.x), AppleLog.fromLinear(lin.y), AppleLog.fromLinear(lin.z)))
            let a = StandardLook.apply([want.x, want.y, want.z])[1] * 255
            let b = StandardLook.apply([got.x, got.y, got.z])[1] * 255
            XCTAssertEqual(a, b, accuracy: 0.75, "linear \(l)")
        }
    }

    func testNoLocalStageWithoutRegionalSliders() {
        var g = Grade.std; g.exposure = 1; g.contrast = 20
        XCTAssertNil(GradePipeline(grade: g, colour: nil).localTone(colour: nil))
        g.clarity = 10
        XCTAssertNotNil(GradePipeline(grade: g, colour: nil).localTone(colour: nil))
    }

    // MARK: GPU

    private func code(_ linear: Double) -> UInt16 {
        UInt16(min(4095, max(0, (AppleLog.fromLinear(linear) * 256 / 255 * 3504 + 256).rounded())))
    }

    /// A grey frame from per-pixel linear values, rendered through `grade` with or without its local stage.
    private func render(_ w: Int, _ h: Int, _ linear: (Int, Int) -> Double, grade: Grade, global: Bool = false) throws -> [UInt8] {
        let cube: CubeFile, local: LocalTone?
        if global { (cube, local) = (GradeCube.build(grade: grade, colour: nil, look: nil, size: 33), nil) }
        else { (cube, local) = GradeRender.make(grade: grade, colour: nil, look: nil, size: 33) }
        let r = try MetalFrameRenderer(sourceWidth: w, sourceHeight: h, outWidth: w, outHeight: h, rotation: 0,
                                       table: cube, analytic: false, local: local)
        let slot = try r.makeSlot()
        let words = slot.bytes.bindMemory(to: UInt16.self, capacity: w * h * 3)
        for y in 0 ..< h { for x in 0 ..< w { words[y * w + x] = code(linear(x, y)).littleEndian } }
        for i in w * h ..< w * h * 3 { words[i] = UInt16(2048).littleEndian }
        return [UInt8](BGRA.read(try r.render(slot).wait()))
    }

    private func green(_ px: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> Double { Double(px[(y * w + x) * 4 + 1]) }

    override func setUpWithError() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
    }

    func testGPULocalStageOnFlatFramesIsTheGlobalCurve() throws {
        var g = Grade(); g.highlights = -80; g.shadows = 60
        for l in [0.01, 0.06, 0.18, 0.7, 2.5] {
            let local = try render(64, 32, { _, _ in l }, grade: g)
            let global = try render(64, 32, { _, _ in l }, grade: g, global: true)
            XCTAssertEqual(green(local, 64, 32, 16), green(global, 64, 32, 16), accuracy: 2, "linear \(l)")
        }
    }

    func testClarityRaisesAndLowersTexture() throws {
        // Mid grey with a fine ±1/3-stop checker: texture inside one tone, as on a wall or a face.
        let w = 128, h = 64
        let tex = { (x: Int, y: Int) -> Double in 0.18 * pow(2, ((x / 2 + y / 2) % 2 == 0 ? 1 : -1) / 3.0) }
        func amplitude(_ clarity: Double) throws -> Double {
            var g = Grade(); g.clarity = clarity
            let px = try render(w, h, tex, grade: g)
            var s = 0.0
            for x in 40 ..< 88 { s += abs(green(px, w, x, 32) - green(px, w, x + 2, 32)) }
            return s / 48
        }
        let none = try amplitude(0), plus = try amplitude(100), minus = try amplitude(-100)
        XCTAssertGreaterThan(plus, none * 1.3)
        XCTAssertLessThan(minus, none * 0.8)
    }

    func testShadowsLiftWithoutAHaloAtAHardEdge() throws {
        // A dark wall (−4 stops) beside a bright window (+2 stops): Shadows +100 lifts the wall as much beside
        // the window as far from it, because across a hard edge the pixel's own brightness decides.
        let w = 256, h = 32
        var g = Grade(); g.shadows = 100
        let px = try render(w, h, { x, _ in x < 128 ? 0.18 / 16 : 0.18 * 4 }, grade: g)
        let far = green(px, w, 20, 16), near = green(px, w, 125, 16)
        let flat = try render(w, h, { _, _ in 0.18 / 16 }, grade: g)
        XCTAssertEqual(far, green(flat, w, 20, 16), accuracy: 3)
        XCTAssertEqual(near, far, accuracy: 6, "halo: the wall by the window lifted \(near) vs \(far)")
    }
}
