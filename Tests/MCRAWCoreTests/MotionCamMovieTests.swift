import XCTest
@testable import MCRAWCore

/// MotionCam's own MOVs: found, told apart, and never read half-written.
final class MotionCamMovieTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcmovie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func be<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    private func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private func box(_ type: String, _ body: Data) -> Data { be(UInt32(8 + body.count)) + Data(type.utf8) + body }

    /// A recording stopped at its start: a whole container with no frames.
    private var raw: Data {
        var d = Data("MOTION ".utf8) + Data([3])
        d += le(UInt32(3)) + le(UInt32(2)) + Data("{}".utf8)
        let index = Int64(d.count + 24)
        return d + le(UInt32(0)) + le(UInt32(16)) + le(Int32(bitPattern: 0x8A90_5612)) + le(Int32(0)) + le(index)
    }

    private func link() throws -> Data {
        try MCRAWLink.box(for: .init(rawPath: "/x/VIDEO.mcraw", rawFileSizeBytes: 10, frameCount: 48, fps: 24,
                                     width: 4096, height: 3072, cfa: "bggr", blackLevel: [0, 0, 0, 0], whiteLevel: 1023))
    }

    private func container(_ raw: Data) throws -> Data {
        let front = box("ftyp", Data(count: 12))
        let start = front.count + 8
        let trailer = Data("MCRAWRAWPAYLOAD1".utf8) + Data("MCRAWP01".utf8) + be(UInt32(2))
            + be(UInt64(start)) + be(UInt64(raw.count)) + be(UInt64(7))
        return front + box("mdat", raw + Data(count: 100)) + box("moov", Data(count: 40)) + (try link())
            + box("uuid", trailer)
    }

    @discardableResult private func put(_ name: String, _ data: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testNames() {
        XCTAssertEqual(MotionCamMovie.rawStem(filename: "A_MCRAW.mov"), "A")
        XCTAssertEqual(MotionCamMovie.rawStem(filename: "A_MCRAW_LINK.MOV"), "A")
        XCTAssertEqual(MotionCamMovie.rawStem(filename: "A_MCRAW_BRIDGE.mov"), "A")
        XCTAssertNil(MotionCamMovie.rawStem(filename: "A.mov"))
        XCTAssertNil(MotionCamMovie.rawStem(filename: "_MCRAW.mov"))
    }

    func testAContainerSaysWhereItsRawIs() throws {
        let url = try put("A_MCRAW.mov", try container(raw))
        let movie = try XCTUnwrap(MotionCamMovie.read(url: url))
        XCTAssertEqual(movie.kind, .container)
        XCTAssertEqual(movie.frameCount, 48)
        let range = try XCTUnwrap(movie.payload)
        XCTAssertEqual(try Data(contentsOf: url)[Int(range.lowerBound) ..< Int(range.upperBound)], raw)
    }

    func testAFileStillBeingWrittenIsNotRead() throws {
        let whole = try container(raw)
        for cut in [1, 30, 68, 69, 200] {
            XCTAssertNil(MotionCamMovie.read(url: try put("A_MCRAW.mov", whole.dropLast(cut))), "\(cut) bytes short")
        }
        XCTAssertNil(MotionCamMovie.read(url: try put("B_MCRAW.mov", Data())))
    }

    func testAPayloadOutsideTheFileIsRefused() throws {
        var bad = try container(raw)
        bad[bad.count - 16] = 0xFF        // the top byte of the length
        XCTAssertNil(MotionCamMovie.read(url: try put("A_MCRAW.mov", bad)))
    }

    func testCompanionsPreferTheContainerAndKeepToTheirFolder() throws {
        let link = box("ftyp", Data(count: 12)) + (try self.link())
        for name in ["A.mcraw", "B.mcraw", "C.mcraw"] { try put(name, raw) }
        try put("A_MCRAW_LINK.mov", link)
        try put("A_MCRAW.mov", try container(raw))
        try put("B_MCRAW_LINK.mov", link)
        try put("C_MCRAW.mov", Data(count: 64))     // unfinished
        let found = MotionCamMovie.companions(ofRaw: ["A", "B", "C"].map { folder.path + "/\($0).mcraw" }
                                              + ["/nowhere/B.mcraw"])
        XCTAssertEqual(found[folder.path + "/A.mcraw"]?.kind, .container)
        XCTAssertEqual(found[folder.path + "/B.mcraw"]?.kind, .link)
        XCTAssertEqual(found.count, 2)
    }

    func testOnlyAContainerWithoutItsRawIsAClipOfItsOwn() throws {
        try put("A.mcraw", raw)
        try put("A_MCRAW.mov", try container(raw))
        try put("B_MCRAW.mov", try container(raw))
        try put("C_MCRAW_LINK.mov", box("ftyp", Data(count: 12)) + (try link()))
        XCTAssertEqual(Set(Scanner.discover(roots: [folder]).map(\.lastPathComponent)), ["A.mcraw", "B_MCRAW.mov"])
    }

    func testTheRawInsideReadsAsTheOriginalDoes() throws {
        let original = try put("A.mcraw", raw)
        let movie = try put("B_MCRAW.mov", try container(raw))
        let payload = try XCTUnwrap(MotionCamMovie.read(url: movie)?.payload)
        let fh = try FileHandle(forReadingFrom: movie)
        defer { try? fh.close() }
        let inside = try MCRAWContainer.parse(handle: fh, size: payload.upperBound - payload.lowerBound,
                                              base: payload.lowerBound)
        XCTAssertEqual(inside.fingerprint, try MCRAWContainer.parse(url: original).fingerprint)
        XCTAssertEqual(inside.containerVersion, 3)
    }

    func testAPairedClipIsSentAsItsMovieAndNeedsNoMount() throws {
        let url = try put("A_MCRAW.mov", try container(raw))
        let original = try put("A.mcraw", raw)
        var clip = Clip(path: original.path, volume: "V", fileSize: 1, mtime: 0, shotAt: nil, containerVersion: 3,
                        numFrames: 48, durationS: 2, fps: 24, width: 4096, height: 3072, iso: nil, lensMM: nil,
                        aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil,
                        deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil, hasAudio: true,
                        audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false, gpsLat: nil, gpsLon: nil,
                        gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
        clip.id = 5
        let movie = try XCTUnwrap(MotionCamMovie.read(url: url))
        let m = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil, useCurrentProject: true,
                                         rotations: [5: 90], ofx: [5: movie])
        XCTAssertEqual(m.items.first?.route, .ofxMovie)
        XCTAssertEqual(m.items.first?.path, url.path)
        XCTAssertEqual(m.items.first?.end, 47)
        XCTAssertEqual(m.items.first?.rotation, 0, "the plug-in turns the picture; turning it again lays it on its side")
        XCTAssertEqual(m.items.first?.ofxPage, .color)
        let fusion = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil, useCurrentProject: true,
                                              ofx: [5: movie], ofxPage: .fusion)
        let json = String(decoding: try JSONEncoder().encode(fusion), as: UTF8.self)
        XCTAssertTrue(json.contains(#""ofxPage":"fusion""#), "the script reads this key")
        XCTAssertTrue(json.contains(#""rawPixels":12582912"#))
        XCTAssertFalse(json.contains("output"), "the plug-in's own picture unless asked")

        // White balance and exposure go on either page. A film needs Fusion, and makes the finished picture itself.
        func sent(_ edit: (inout Grade) -> Void) throws -> ResolveSend.Item {
            var g = Grade()
            edit(&g)
            let develop = try XCTUnwrap(ResolveSend.Develop(g, asShot: nil))
            return try XCTUnwrap(ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil, useCurrentProject: true,
                                                      ofx: [5: movie], develop: [5: develop], output: .davinciIntermediate).items.first)
        }
        let exposed = try sent { $0.exposure = 1.25 }
        XCTAssertEqual(exposed.ofxPage, .color)
        XCTAssertEqual(exposed.output, .davinciIntermediate)
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(exposed), as: UTF8.self).contains(#""output":"davinciIntermediate""#))
        let filmed = try sent { $0.film = Film(category: "Still Film", stock: "Kodak Portra 400", print: "Kodak Professional Portra Endura"); $0.finish = .film }
        XCTAssertEqual(filmed.ofxPage, .fusion)
        XCTAssertNil(filmed.output)
    }

    func testPluginProgressLine() {
        let step = ResolveSend.step(fromLine: "plug-in 3/12")
        XCTAssertEqual(step?.done, 3)
        XCTAssertEqual(step?.total, 12)
    }

    func testTheBundledGradeHoldsNoPaths() throws {
        let drx = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/resolve/mcraw_ofx.drx")
        let text = try String(contentsOf: drx, encoding: .utf8)
        XCTAssertFalse(text.contains("/Users/") || text.contains("/Volumes/"))
        XCTAssertFalse(text.contains(Data("/Volumes/".utf8).map { String(format: "%02x", $0) }.joined()))
    }
}
