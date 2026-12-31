import Foundation
import Testing
@testable import MCRAWCore

/// A small made-up recording: 10 frames 40 ms apart, 20 ms sound blocks, a gyro and an accelerometer block for each frame.
@Suite("Trimming a RAW") struct MCRAWTrimTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString)")
    var source: URL { folder.appendingPathComponent("a.mcraw") }
    var copy: URL { folder.appendingPathComponent("b.mcraw") }

    static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func item(_ type: UInt32, _ body: Data) -> Data { le(type) + le(UInt32(body.count)) + body }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// Returns the sound's samples. `extra` goes in before the frame table.
    @discardableResult func write(extra: Data = Data()) throws -> [Int16] {
        let ms: Int64 = 1_000_000, t0: Int64 = 5_000 * ms
        var d = Data("MOTION ".utf8) + [3]
        d += Self.item(3, Data(#"{"extraData":{"audioSampleRate":48000,"audioChannels":1}}"#.utf8))
        var table = Data(), sounds = Data(), gyro = Data(), accel = Data(), samples: [Int16] = []
        for n in 0 ..< 10 {
            let time = t0 + Int64(n) * 40 * ms
            table += Self.le(Int64(d.count)) + Self.le(time)
            d += Self.item(2, Data(repeating: UInt8(n), count: 1000 + n)) + Self.item(3, Data("{\"n\":\(n)}".utf8))
            for (type, isGyro) in [(UInt32(9), true), (13, false)] {
                let row = Self.le(Int64(d.count)) + Self.le(time)
                if isGyro { gyro += row } else { accel += row }
                d += Self.item(type, Self.le(Int32(1)) + Self.le(Int32(1)) + Self.le(time) + Data(count: 16))
            }
            for half in 0 ..< 2 {
                let block = (0 ..< 960).map { Int16(samples.count + $0) }
                samples += block
                sounds += Self.le(Int64(d.count)) + Self.le(Int64(0))
                d += Self.item(5, block.reduce(into: Data()) { $0 += Self.le($1) })
                d += Self.item(6, Self.le(time + Int64(half) * 20 * ms + 7 * ms))
            }
        }
        d += Self.item(4, Self.le(Int64(20)) + Self.le(t0 + 7 * ms) + sounds)
        d += Self.item(8, Self.le(Int32(1)) + Self.le(Int32(10)) + gyro)
        d += Self.item(12, Self.le(Int32(1)) + Self.le(Int32(10)) + accel)
        d += extra
        let at = Int64(d.count)
        d += table + Self.item(0, Self.le(MCRAWContainer.indexMagic) + Self.le(Int32(10)) + Self.le(at))
        try d.write(to: source)
        return samples
    }

    @Test func keepsTheFramesAndTheirSound() throws {
        let samples = try write(), before = try Data(contentsOf: source)
        defer { try? FileManager.default.removeItem(at: folder) }
        let r = try MCRAWTrim.trim(source, to: copy, frames: 3 ... 5)
        #expect(r.frames == 3 && r.bytes < r.originalBytes && r.originalBytes == before.count)
        #expect(try Data(contentsOf: source) == before, "the recording is untouched")
        let box = try MCRAWContainer.parse(url: copy), d = try Data(contentsOf: copy)
        #expect(box.offsets.map(\.timestampNs) == [5_120_000_000, 5_160_000_000, 5_200_000_000])
        for (n, o) in box.offsets.enumerated() {
            let at = Int(o.offset)
            #expect(d[at ..< at + 1011 + n] == Self.item(2, Data(repeating: UInt8(3 + n), count: 1003 + n)))
        }
        let f = try MCRAWTrim.Source(copy, box), (_, blocks) = try MCRAWTrim.walk(f, box)
        let sound = blocks.filter { $0.type == 5 }.reduce(into: Data()) { $0 += d[Int($1.body) ..< Int($1.body + $1.size)] }
        #expect(sound == samples[5760 ..< 11520].reduce(into: Data()) { $0 += Self.le($1) })
        let time = blocks.first { $0.type == 6 }!
        #expect(d[Int(time.body) ..< Int(time.body) + 8] == Self.le(Int64(5_127_000_000)), "sound keeps its distance from the picture")
        for (index, kind) in [(UInt32(8), UInt32(9)), (12, 13)] {
            let b = blocks.first { $0.type == index }!, kept = blocks.filter { $0.type == kind }
            #expect(kept.count == 7, "the part and 100 ms either side")
            let at = Int(b.body) + 8
            #expect(d[at ..< at + 8] == Self.le(kept[0].at))
        }
    }

    @Test func aCutOfACutIsTheSame() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let once = folder.appendingPathComponent("once.mcraw"), middle = folder.appendingPathComponent("middle.mcraw")
        _ = try MCRAWTrim.trim(source, to: middle, frames: 1 ... 8)
        _ = try MCRAWTrim.trim(middle, to: copy, frames: 3 ... 4)
        _ = try MCRAWTrim.trim(source, to: once, frames: 4 ... 5)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: once))
    }

    @Test func refusesWhatItCannotCopyWhole() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(extra: Self.item(21, Data(count: 8)))
        #expect(throws: MCRAWTrim.Failure.unknownBlock(21)) { try MCRAWTrim.trim(source, to: copy, frames: 1 ... 2) }
        try write()
        #expect(throws: MCRAWTrim.Failure.range) { try MCRAWTrim.trim(source, to: copy, frames: 5 ... 10) }
        #expect(throws: MCRAWTrim.Failure.exists) { try MCRAWTrim.trim(source, to: source, frames: 1 ... 2) }
        #expect(throws: MCRAWTrim.Failure.cancelled) { try MCRAWTrim.trim(source, to: copy, frames: 1 ... 2) { _ in false } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["a.mcraw"], "nothing is left behind")
    }

    @Test func saysHowLargeTheCopyWillBe() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let survey = try MCRAWTrim.survey(source)
        #expect(survey.frameBytes.count == 10 && survey.frameBytes[3] == 8 + 1003 + 8 + 7)
        #expect(survey.bytes(0 ... 9) == survey.fileBytes)
        let real = try MCRAWTrim.trim(source, to: copy, frames: 3 ... 5).bytes
        #expect(abs(survey.bytes(3 ... 5) - real) < real / 10)
        try write(extra: Self.item(21, Data(count: 8)))
        #expect(throws: MCRAWTrim.Failure.unknownBlock(21)) { try MCRAWTrim.survey(source) }
    }

    @Test func neverTakesANameInUse() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = MCRAWTrim.destination(for: source)
        #expect(one.lastPathComponent == "a_trim.mcraw")
        try Data().write(to: one)
        let two = MCRAWTrim.destination(for: source)
        #expect(two.lastPathComponent == "a_trim_2.mcraw")
        #expect(MCRAWTrim.destination(for: source, taken: [two.path]).lastPathComponent == "a_trim_3.mcraw")
    }

    @Test func whatWasSetOnTheRecordingGoesAlong() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let catalog = try Catalog(url: folder.appendingPathComponent("c.db"))
        let id = try catalog.upsert(Scanner.indexOne(url: source)), clip = try #require(try catalog.clip(id: id))
        let set = ClipAnnotations(rating: 4, flag: 1, label: "red", tags: "cable", notes: "keep", rotation: 90, rotationOverride: 90)
        try catalog.setAnnotations(set, clipId: id)
        var grade = Grade(); grade.exposure = 0.5
        try catalog.setGrade(grade, fingerprint: clip.gradeKey)
        _ = try MCRAWTrim.trim(source, to: copy, frames: 2 ... 8)
        let new = try #require(try catalog.clip(id: catalog.addCopy(copy, of: clip, marks: ClipMarks(first: 1, last: 5))))
        #expect(new.id != id && new.fingerprint != clip.fingerprint && new.numFrames == 7)
        #expect(try catalog.annotations(clipId: new.id) == set)
        #expect(try catalog.grade(fingerprint: new.gradeKey) == grade)
        #expect(try catalog.clipMarks() == [new.marksKey: ClipMarks(first: 1, last: 5)], "the recording had none")
    }

    /// The recording inside a MotionCam MOV, with other bytes on both sides of it.
    private func movie(named name: String = "a_MCRAW.mov") throws -> URL {
        func be<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        func box(_ type: String, _ body: Data) -> Data { be(UInt32(8 + body.count)) + Data(type.utf8) + body }
        let raw = try Data(contentsOf: source), front = box("ftyp", Data(count: 12)) + box("free", Data(repeating: 9, count: 77))
        let link = try MCRAWLink.box(for: .init(rawPath: "/x/a.mcraw", rawFileSizeBytes: Int64(raw.count), frameCount: 10, fps: 25,
                                                width: 64, height: 48, cfa: "bggr", blackLevel: [0, 0, 0, 0], whiteLevel: 1023))
        let place = be(UInt32(2)) + be(UInt64(front.count + 8)) + be(UInt64(raw.count)) + be(UInt64(7))
        let url = folder.appendingPathComponent(name)
        try (front + box("mdat", raw + Data(count: 300)) + link + box("uuid", Data("MCRAWRAWPAYLOAD1MCRAWP01".utf8) + place)).write(to: url)
        return url
    }

    @Test func aRawInsideAMovieTrimsToTheSameFile() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mov = try movie(), before = try Data(contentsOf: mov), other = folder.appendingPathComponent("c.mcraw")
        #expect(try MCRAWTrim.trim(mov, to: copy, frames: 3 ... 5) == MCRAWTrim.trim(source, to: other, frames: 3 ... 5))
        #expect(try Data(contentsOf: copy) == Data(contentsOf: other))
        #expect(try Data(contentsOf: mov) == before, "the MOV is untouched")
        #expect(try MCRAWTrim.survey(mov) == MCRAWTrim.survey(source))
        #expect(MCRAWTrim.destination(for: mov).lastPathComponent == "a_trim.mcraw")
    }

    @Test func aRawInsideAMovieIsARawClip() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mov = try movie(), clip = try Scanner.indexOne(url: mov).clip, raw = try Scanner.indexOne(url: source).clip
        #expect(clip.kind == .mcraw && clip.format == .mcrawMovie && raw.format == .mcraw)
        #expect(clip.hasRawFrames && clip.canDevelop && clip.gradeKey == raw.gradeKey && clip.marksKey == raw.marksKey)
        #expect(clip.numFrames == 10 && clip.codec == nil)
        let own = MotionCamMovie.companions(ofRaw: [mov.path])[mov.path]
        #expect(own?.path == mov.path && own?.kind == .container, "it can go to Resolve as it is")
        let sent = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil, useCurrentProject: true, rotations: [:],
                                            ofx: [clip.id: #require(own)])
        #expect(sent.items.first?.route == .ofxMovie && sent.items.first?.path == mov.path)
        #expect(throws: ResolveSend.Err.self, "as DNG frames it needs a mount, like any RAW") {
            try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil, useCurrentProject: true, rotations: [:], rawMountPoints: { [] })
        }
    }

    @Test func rowsFromWhenAMovieWasOnlyAMovieBecomeRaw() throws {
        try write()
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = folder.appendingPathComponent("c.db")
        var old = try Scanner.indexOne(url: movie())
        old.clip.kind = .movie; old.clip.codec = "h264"
        let id = try Catalog(url: db).upsert(old)
        let now = try #require(try Catalog(url: db).clip(id: id))
        #expect(now.format == .mcrawMovie && now.kind == .mcraw && now.codec == nil)
    }
}
