import simd
import XCTest
@testable import MCRAWCore

/// Develop on DirectLog: the grade works on the file's own log, with nothing lost to an Apple Log step, and
/// gives the same picture as the same scene recorded raw.
final class DirectLogGradeTests: XCTestCase {
    typealias Profile = DirectLogCST.Profile

    private func clip(_ path: String, size: Int64 = 1000) -> Clip {
        Clip(path: path, volume: "X", fileSize: size, mtime: 0, containerVersion: 0, numFrames: 48, width: 320,
             height: 180, hasAudio: true, hasGyro: false, hasAccel: false, present: true, indexedAt: 0)
    }

    private func movie(_ name: String, size: Int64 = 1000, stock: Bool = false) -> Clip {
        var c = clip("/x/" + name, size: size)
        c.kind = .movie
        if stock { c.origin = .stockCamera }
        return c
    }

    // MARK: which clips, and what their grade is stored under

    func testWhichClipsDevelop() {
        XCTAssertEqual(movie("261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov").logProfile, .arriLogC3)
        XCTAssertEqual(movie("260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov").logProfile, .panasonicVLog)
        XCTAssertEqual(movie("260627_045609_VIDEO_23mm_AppleLog_BT2020.mov").logProfile, .appleLog)
        XCTAssertEqual(movie("260627_045609_VIDEO_23mm_Apple Log.mov").logProfile, .appleLog)
        XCTAssertNil(movie("260627_045609_VIDEO_23mm_Apple Log 2.mov").logProfile, "another gamut")
        XCTAssertNil(movie("260627_045609_VIDEO_23mm_SLog3.mov").logProfile, "does not say which gamut")
        XCTAssertNil(movie("260627_045609_VIDEO_23mm_BT709_BT709.mov").logProfile)
        XCTAssertNil(movie("261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov", stock: true).logProfile)
        var raw = clip("/x/a.mcraw"); raw.fingerprint = "abc"
        XCTAssertTrue(raw.canDevelop)
        XCTAssertEqual(raw.gradeKey, "abc", "raw grades stay where they are")
    }

    func testMoviesNeverShareAGradeButCopiesDo() throws {
        let a = movie("261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov")
        let b = movie("261129_172313_VIDEO_117mm_LogC3_ARRI-WG3.mov")
        var copy = a; copy.path = "/Volumes/Backup/Trip/261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov"
        XCTAssertNotEqual(a.gradeKey, b.gradeKey)
        XCTAssertNotEqual(a.gradeKey, movie("261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov", size: 999).gradeKey)
        XCTAssertEqual(a.gradeKey, copy.gradeKey)
        XCTAssertEqual(movie("IMG_1.mov", stock: true).gradeKey, "")
        XCTAssertEqual(a.fingerprint, "", "the duplicates view still ignores movies")
    }

    // MARK: fidelity

    func testEncodingRoundTripsOverItsWholeRange() {
        for p in Profile.allCases {
            for v in stride(from: 0.1, through: 1.0, by: 0.05) {
                let s = SIMD3(v, min(1, v * 1.1), v * 0.9)
                let back = p.encoded(p.sceneLinear(s))
                for i in 0 ..< 3 { XCTAssertEqual(back[i], s[i], accuracy: 1e-4, "\(p) at \(v)") }
            }
            let grey = p.sceneLinear(SIMD3(repeating: p.curve.fromLinear(0.18)))
            XCTAssertEqual(grey.min(), 0.18, accuracy: 2e-3)
            XCTAssertEqual(grey.max(), 0.18, accuracy: 2e-3)
        }
        XCTAssertGreaterThan(Profile.arriLogC3.ceiling, 50)
        XCTAssertGreaterThan(Profile.panasonicVLog.ceiling, 40)
        XCTAssertEqual(Profile.appleLog.ceiling, AppleLog.toLinear(1), accuracy: 1e-9)
    }

    /// Two highlights past Apple Log's ceiling: the route through Apple Log makes them one value, this one
    /// keeps them apart when Exposure brings them down.
    func testHighlightsAboveAppleLogSurvive() {
        var g = Grade(); g.exposure = -4; g.highlights = -100
        for p in [Profile.arriLogC3, .panasonicVLog] {
            let cube = GradeCube.build(grade: g, colour: nil, look: nil, size: 65, input: p)
            let lo = p.curve.fromLinear(14), hi = p.curve.fromLinear(40)
            let a = cube.sample(lo, lo, lo), b = cube.sample(hi, hi, hi)
            XCTAssertGreaterThan(b[1] - a[1], 0.05, "\(p)")
            XCTAssertEqual(min(1, AppleLog.fromLinear(14)), min(1, AppleLog.fromLinear(40)), "Apple Log has no room")
        }
    }

    /// The same scene light graded the same way is the same picture, whichever log carried it.
    func testGradesMatchRawForTheSameLight() {
        var g = Grade(); g.base = .standard
        g.exposure = -0.4; g.contrast = 20; g.highlights = -30; g.shadows = 25; g.saturation = 10
        let raw = GradePipeline(grade: g, colour: nil)
        for p in Profile.allCases {
            let pipeline = GradePipeline(grade: g, colour: nil, input: p)
            for lin in [SIMD3(0.18, 0.18, 0.18), SIMD3(0.5, 0.3, 0.2), SIMD3(0.02, 0.05, 0.09), SIMD3(4, 3.5, 3)] {
                let a = raw.evaluate(linear: lin)
                let b = pipeline.evaluate(linear: p.sceneLinear(p.encoded(lin)))
                for i in 0 ..< 3 { XCTAssertEqual(a[i], b[i], accuracy: max(1e-4, a[i] * 0.003), "\(p)") }
            }
        }
    }

    /// A blown area turned magenta goes grey; ordinary bright colours and everything below white stay.
    func testClippedColourIsNeutralised() {
        var off = Grade(); off.neutraliseClipped = 0
        let on = GradePipeline(grade: Grade(), colour: nil, input: .arriLogC3)
        let plain = GradePipeline(grade: off, colour: nil, input: .arriLogC3)
        let blown = on.evaluate(linear: SIMD3(2.2, 1.2, 2.0))
        XCTAssertEqual(blown.max() - blown.min(), 0, accuracy: 1e-6)
        for lin in [SIMD3(0.5, 0.2, 0.5), SIMD3(3, 2, 1), SIMD3(1, 1.6, 3), SIMD3(2, 3, 1), SIMD3(5, 5, 5)] {
            XCTAssertEqual(simd_length(on.evaluate(linear: lin) - plain.evaluate(linear: lin)), 0, accuracy: 1e-9, "\(lin)")
        }
    }

    // MARK: the GPU

    /// Flat G, B, R frames through the renderer against the maths, with and without the regional stage.
    func testRendererMatchesTheMaths() throws {
        var regional = Grade(); regional.highlights = -60; regional.shadows = 50; regional.clarity = 30
        var plain = Grade(); plain.exposure = -1
        for p in Profile.allCases {
            for g in [Grade(), plain, regional] {
                let (cube, local) = GradeRender.make(grade: g, colour: nil, look: nil, input: p)
                let r = try MetalFrameRenderer(sourceWidth: 64, sourceHeight: 32, outWidth: 64, outHeight: 32, rotation: 0,
                                               table: cube, analytic: false, local: local, input: p)
                let exact = GradePipeline(grade: g, colour: nil, stage: .afterLocal, input: p)
                for lin in [SIMD3(0.18, 0.18, 0.18), SIMD3(0.6, 0.35, 0.25), SIMD3(0.03, 0.04, 0.08), SIMD3(6, 5, 4.5),
                            SIMD3(2.2, 1.2, 2.0)] {
                    let v = p.encoded(lin)
                    let slot = try r.makeSlot()
                    let words = slot.bytes.bindMemory(to: UInt16.self, capacity: 64 * 32 * 3)
                    for (plane, c) in [v.y, v.z, v.x].enumerated() {
                        for i in 0 ..< 64 * 32 { words[plane * 64 * 32 + i] = UInt16((c * MovieDecode.whiteCode).rounded()) }
                    }
                    let px = BGRA.read(try r.render(slot).wait())
                    let at = (16 * 64 + 32) * 4
                    // The regional stage reads brightness as luminance; on a flat frame the pixel is its own area.
                    let base = log2(simd_dot(GradePipeline.luma, lin))
                    let out = exact.evaluate(linear: local.map { $0.apply(lin, base: base) } ?? lin)
                    let want = StandardLook.display(linear: [out.x, out.y, out.z])
                    for c in 0 ..< 3 {
                        XCTAssertEqual(Double(px[at + 2 - c]), min(1, max(0, want[c])) * 255, accuracy: 2.5,
                                       "\(p) \(g.exposure)/\(g.highlights) at \(lin), channel \(c)")
                    }
                }
            }
        }
    }

    // MARK: real files

    /// A movie whose frame `n` is grey level `n`, so a seek that lands a frame off shows.
    private func countingMovie(in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("261129_172301_VIDEO_23mm_LogC3_ARRI-WG3.mov")
        _ = Tool.run(Tool.locate("ffmpeg"), ["-y", "-v", "error",
            "-f", "lavfi", "-i", "color=black:s=320x180:r=24000/1001:d=3,format=yuv422p10le,geq=lum='64+N*16':cb=512:cr=512",
            "-f", "lavfi", "-i", "sine=440:r=48000:d=2", "-c:v", "prores_ks", "-profile:v", "3",
            "-c:a", "pcm_s24le", "-frames:v", "48", url.path], timeout: 60)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "ffmpeg is not installed")
        return url
    }

    private func scratch() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("dlgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func level(_ n: Int, _ g: Grade) -> Double {
        let v = Double(n * 16) / 876
        let out = GradePipeline(grade: g, colour: nil, input: .arriLogC3)
            .evaluate(linear: Profile.arriLogC3.sceneLinear(SIMD3(repeating: v)))
        return StandardLook.display(linear: [out.x, out.y, out.z])[1] * 255
    }

    func testPlayerFramesSeekAndSound() throws {
        let dir = try scratch(), url = try countingMovie(in: dir)
        let g = Grade()
        let cubeURL = dir.appendingPathComponent("g.cube")
        try GradeRender.make(grade: g, colour: nil, look: nil, input: .arriLogC3).cube.text()
            .write(to: cubeURL, atomically: true, encoding: .utf8)
        let look = ResolvedLook(source: .user(id: "g", cube: cubeURL), name: "Grade")
        for start in [0, 17, 40] {
            let src = LiveFrameSource()
            let ended = expectation(description: "end"), heard = expectation(description: "sound")
            var greens: [Double] = []
            src.onPixelBuffer = { pb in let d = BGRA.read(pb); greens.append(Double(d[(90 * 320 + 160) * 4 + 1])) }
            src.onEnd = { ended.fulfill() }
            src.onAudio = { XCTAssertEqual($0.duration, 2, accuracy: 0.1); heard.fulfill() }
            try src.start(path: url.path, width: 320, height: 180, fps: 24000 / 1001, rotationDegrees: 0, maxWidth: 0,
                          frameCount: 48, look: look, startFrame: start, input: .arriLogC3)
            wait(for: [ended, heard], timeout: 20)
            src.stop()
            XCTAssertEqual(greens.count, 48 - start)
            for (i, v) in greens.enumerated() { XCTAssertEqual(v, level(start + i, g), accuracy: 2.5, "start \(start), frame \(i)") }
        }
    }

    /// Rows indexed before frame counts were read from the file can name frames it does not have.
    func testSeekingPastTheEndEndsQuietly() throws {
        let url = try countingMovie(in: try scratch())
        let src = LiveFrameSource(); src.wantsMovieSound = false
        let ended = expectation(description: "end")
        src.onEnd = { ended.fulfill() }
        src.onError = { XCTFail($0) }
        try src.start(path: url.path, width: 320, height: 180, fps: 24000 / 1001, rotationDegrees: 0, maxWidth: 0,
                      frameCount: 60, look: .standard, startFrame: 55, input: .arriLogC3)
        wait(for: [ended], timeout: 10)
        src.stop()
    }

    /// Standard and Log are Apple Log tables: asked for on a movie, they become its own conversion.
    func testAppleLogLooksNeverReachAMovie() throws {
        let dir = try scratch(), url = try countingMovie(in: dir)
        for look in [ResolvedLook.standard, .log] {
            let src = LiveFrameSource(); src.wantsMovieSound = false
            try src.start(path: url.path, width: 320, height: 180, fps: 24, rotationDegrees: 0, maxWidth: 0,
                          frameCount: 1, look: look, input: .arriLogC3)
            XCTAssertEqual(src.look, ResolvedLook.directLog(.arriLogC3))
            src.stop()
        }
    }

    func testExportKeepsFramesSoundAndTurn() throws {
        let dir = try scratch(), url = try countingMovie(in: dir)
        let g = Grade()
        let render = GradeRender.make(grade: g, colour: nil, look: nil, input: .arriLogC3)
        let out = dir.appendingPathComponent("out.mov")
        let r = try GradedExport.run(.init(path: url.path, width: 320, height: 180, fps: 24000 / 1001, frameCount: 48,
                                           rotation: 90, cube: render.cube, local: render.local, preset: .edit,
                                           output: out, input: .arriLogC3))
        XCTAssertEqual(r.frames, 48)
        XCTAssertTrue(r.hasAudio)
        XCTAssertEqual([r.width, r.height], [180, 320])
        let facts = try DirectLog.probe(url: out)
        XCTAssertEqual(facts.frames, 48)
        XCTAssertEqual(facts.audioRate, 48000)
        XCTAssertEqual(facts.durationS ?? 0, 2, accuracy: 0.05)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), [url.lastPathComponent, "out.mov"].sorted())
    }
}
