import XCTest
@testable import MCRAWCore

/// The link box is read by someone else's plug-in, so its bytes are pinned to the documented layout.
final class MCRAWLinkTests: XCTestCase {
    private let sample = MCRAWLink.Metadata(rawPath: "/Volumes/Studio/RAW/VIDEO_001.mcraw", rawFileSizeBytes: 123_456_789,
                                            frameCount: 1264, fps: 29.97002997, width: 4080, height: 3072,
                                            cfa: "bggr", blackLevel: [1024, 1024, 1024, 1024], whiteLevel: 16383)

    func testBoxLayoutIsTheDocumentedOne() throws {
        let box = try MCRAWLink.box(for: sample)
        func u32(_ at: Int) -> UInt32 { box[at ..< at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        func u64(_ at: Int) -> UInt64 { box[at ..< at + 8].reduce(0) { $0 << 8 | UInt64($1) } }
        XCTAssertEqual(u32(0), 1, "the 64-bit size form")
        XCTAssertEqual(String(decoding: box[4 ..< 8], as: UTF8.self), "uuid")
        XCTAssertEqual(u64(8), UInt64(box.count))
        XCTAssertEqual(String(decoding: box[16 ..< 32], as: UTF8.self), "MCRAW-LINK-META1")
        XCTAssertEqual(String(decoding: box[32 ..< 40], as: UTF8.self), "MCRAWL01")
        XCTAssertEqual(u32(40), 1)
        XCTAssertEqual(u64(44), UInt64(box.count - 52))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: box[52...]) as? [String: Any])
        XCTAssertEqual(json["format"] as? String, "MCRAW-LINK")
        XCTAssertEqual(json["rawFileName"] as? String, "VIDEO_001.mcraw")
        XCTAssertEqual(json["cfa"] as? String, "BGGR")
        XCTAssertEqual(json["frameCount"] as? Int, 1264)
        XCTAssertEqual(json["durationSeconds"] as? Double ?? 0, 42.175, accuracy: 0.001)
        XCTAssertNil(json["clipId"], "no identity is invented")
    }

    func testFoundAmongOtherTopLevelBoxes() throws {
        var movie = Data()
        func plainBox(_ type: String, _ body: Int) {
            var size = UInt32(8 + body).bigEndian
            movie.append(Data(bytes: &size, count: 4))
            movie.append(Data(type.utf8))
            movie.append(Data(count: body))
        }
        plainBox("ftyp", 12)
        plainBox("mdat", 300)
        plainBox("moov", 40)
        movie.append(try MCRAWLink.box(for: sample))
        XCTAssertEqual(MCRAWLink.read(movie), sample)
    }

    func testAMovieWithoutTheBoxHasNoLink() {
        var size = UInt32(16).bigEndian
        var movie = Data(bytes: &size, count: 4)
        movie.append(Data("ftyp".utf8))
        movie.append(Data(count: 8))
        XCTAssertNil(MCRAWLink.read(movie))
    }

    func testAWrongMagicIsRefused() throws {
        var box = try MCRAWLink.box(for: sample)
        box[32] = UInt8(ascii: "X")
        XCTAssertNil(MCRAWLink.read(box))
    }

    func testAppendedToAFileReadsBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        var size = UInt32(16).bigEndian
        var movie = Data(bytes: &size, count: 4)
        movie.append(Data("ftyp".utf8))
        movie.append(Data(count: 8))
        try movie.write(to: url)
        try MCRAWLink.append(sample, to: url)
        XCTAssertEqual(MCRAWLink.read(url: url), sample)
    }
}
