import Foundation
import simd
import Testing
@testable import MCRAWCore

@Suite("In and out points")
struct ClipMarksTests {
    @Test func aPointThatNoLongerFitsGivesWay() {
        let m = ClipMarks().markingIn(20, of: 125).markingOut(60, of: 125)
        #expect(m == ClipMarks(first: 20, last: 60))
        #expect(m.range(of: 125) == 20 ... 60)
        #expect(m.markingIn(80, of: 125) == ClipMarks(first: 80), "in after out drops out")
        #expect(m.markingIn(60, of: 125) == ClipMarks(first: 60), "a part is at least two frames")
        #expect(m.markingOut(5, of: 125) == ClipMarks(last: 5))
    }

    @Test func theClipsOwnEndsMarkNothing() {
        #expect(ClipMarks().markingIn(0, of: 125).isEmpty)
        #expect(ClipMarks().markingOut(124, of: 125).isEmpty)
        #expect(ClipMarks().range(of: 125) == nil)
        #expect(ClipMarks(first: 20).range(of: 125) == 20 ... 124)
        #expect(ClipMarks(last: 20).range(of: 125) == 0 ... 20)
        #expect(ClipMarks(first: 20, last: 900).range(of: 125) == 20 ... 124, "marks from a longer copy")
        #expect(ClipMarks(first: 300, last: 900).range(of: 125) == nil)
        #expect(ClipMarks(first: 1).range(of: 1) == nil)
        #expect(ClipMarks(first: 1).range(of: 0) == nil)
    }

    @Test func marksAreKeptByRecording() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("c.db")
        let c = try Catalog(url: url)
        #expect(try c.clipMarks().isEmpty)
        try c.setClipMarks(ClipMarks(first: 3, last: 9), fingerprint: "a")
        try c.setClipMarks(ClipMarks(last: 7), fingerprint: "b")
        try c.setClipMarks(ClipMarks(first: 4, last: 9), fingerprint: "a")
        #expect(try Catalog(url: url).clipMarks() == ["a": ClipMarks(first: 4, last: 9), "b": ClipMarks(last: 7)])
        try c.setClipMarks(ClipMarks(), fingerprint: "a")
        try c.setClipMarks(nil, fingerprint: "b")
        #expect(try c.clipMarks().isEmpty)
        #expect(throws: Catalog.GradeError.self) { try c.setClipMarks(ClipMarks(first: 1), fingerprint: "") }
    }

    @Test func theSoundOfAPartStartsAndEndsWithItsFrames() {
        // One channel, 48 samples a frame at 1000 fps: sample n holds n / 48.
        let all = PCMAudio(sampleRate: 48000, channels: 1, bitsPerSample: 16,
                           samples: Data((0 ..< 48 * 100).flatMap { n -> [UInt8] in [UInt8(n / 48), 0] }))
        let part = all.part(10 ... 19, fps: 1000)
        #expect(part.frameCount == 480)
        #expect(part.samples.first == 10 && part.samples[part.samples.count - 2] == 19)
        #expect(all.part(95 ... 200, fps: 1000).frameCount == 5 * 48, "sound that ends before the picture")
        #expect(all.part(150 ... 200, fps: 1000).frameCount == 0)
    }

    @Test func settingsForResolve() throws {
        var g = Grade()
        #expect(ResolveSend.Develop(g, asShot: nil) == nil)
        let shot = CameraColour.White(xy: SIMD2(0.3457, 0.3585), temperature: 4800, tint: 3, cameraToBT2020: matrix_identity_double3x3)
        g.temperature = 5600
        #expect(try #require(ResolveSend.Develop(g, asShot: shot)).tint == 3, "the half left alone is as shot")
        let blind = try #require(ResolveSend.Develop(g, asShot: nil))
        #expect(blind.temperature == nil && blind.leftOut != nil, "without a profile a temperature is only a shift")
        #expect(ResolveSend.Develop(g, whiteBalance: false, asShot: shot) == nil)
        g.exposure = 0.5; g.film = Film(category: "Positive/Slide Film", stock: "Velvia", print: nil)
        #expect(ResolveSend.Develop(g, asShot: shot)?.film == nil, "a film only remembered does not go")
        g.finish = .film
        #expect(ResolveSend.Develop(g, asShot: shot)?.film?.contains("process=1") == true)
        #expect(ResolveSend.Develop(g, film: false, whiteBalance: false, asShot: nil)?.exposure == 0.5)
        #expect(ResolveSend.Develop.stays(g) == nil)
        g.contrast = 10
        #expect(ResolveSend.Develop.stays(g) == "contrast")
        #expect(ResolveSend.Develop.stays(g, film: "Velvia") == "Velvia and contrast")
        g.shadows = 5; g.clarity = 5
        #expect(ResolveSend.Develop.stays(g) == "contrast and 2 more")
    }

    @Test func aTrimKeepsTheImportWhole() {
        var item = ResolveSend.Item(name: "x", route: .dngSequence, pattern: "p", path: nil, start: 5, end: 104, audio: nil,
                                    zoomX: 1, zoomY: 1, fps: "24", rotation: 0)
        #expect(item.usedFrames == 100)
        item.trim(to: 10 ... 29)
        #expect(item.start == 5 && item.end == 104 && item.usedFrames == 20 && item.trimStart == 10)
        var whole = item; whole.trimStart = nil; whole.trimEnd = nil
        whole.trim(to: 0 ... 99)
        #expect(whole.trimStart == nil, "all of it is not a part")
        whole.trim(to: 50 ... 200)
        #expect(whole.trimStart == nil, "marks from a longer copy")
    }
}
