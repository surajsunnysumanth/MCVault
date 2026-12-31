import Foundation
import Testing
@testable import MCRAWCore

/// Recordings kept twice: found by name, compared in full, and never called the same when they are not.
@Suite struct RawCopiesTests {
    let folder: URL
    init() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("copies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
    }
    private func be<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    private func box(_ type: String, _ body: Data) -> Data { be(UInt32(8 + body.count)) + Data(type.utf8) + body }
    private func link(_ path: String, _ size: Int) throws -> Data {
        try MCRAWLink.box(for: .init(rawPath: path, rawFileSizeBytes: Int64(size), frameCount: 48, fps: 24, width: 4096, height: 3072,
                                     cfa: "bggr", blackLevel: [0, 0, 0, 0], whiteLevel: 1023))
    }
    private func movie(_ raw: Data) throws -> Data {
        let front = box("ftyp", Data(count: 12))
        return try front + box("mdat", raw + Data(count: 100)) + link("/x/A.mcraw", raw.count)
            + box("uuid", Data("MCRAWRAWPAYLOAD1MCRAWP01".utf8) + be(UInt32(2)) + be(UInt64(front.count + 8)) + be(UInt64(raw.count)) + be(UInt64(7)))
    }
    @discardableResult private func put(_ name: String, _ d: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try d.write(to: url)
        return url
    }
    private func clean() { try? FileManager.default.removeItem(at: folder) }

    @Test func findsWhatIsStoredTwice() throws {
        defer { clean() }
        let raw = Data((0 ..< 5000).map { UInt8($0 % 251) })
        let a = try put("A.mcraw", raw)
        try put("A_MCRAW.mov", movie(raw)); try put("A_MCRAW_LINK.mov", link(a.path, 5000))
        let b = try put("sub/B.mcraw", raw)
        try put("sub/B_MCRAW.mov", movie(raw.dropLast())); try put("sub/C_MCRAW.mov", movie(raw)); try put("D.mcraw", raw)
        let all = RawCopies.survey(under: [folder]).sorted { ($0.movie!.path as NSString).lastPathComponent < ($1.movie!.path as NSString).lastPathComponent }
        #expect(all.map { ($0.movie!.path as NSString).lastPathComponent } == ["A_MCRAW.mov", "B_MCRAW.mov", "C_MCRAW.mov"])
        #expect(all.map(\.isPair) == [true, false, false] && all.map(\.differs) == [false, true, false], "C is the only copy")
        #expect(all[0].links.map(\.misfit) == [nil] && all[0].rawBytes == 5000)
        #expect(RawCopies.survey(raws: [b.path]).map(\.raw) == [b.path], "only what was asked for")
    }

    @Test func aLinkFitsOnlyItsOwnRecording() throws {
        defer { clean() }
        let a = try put("A.mcraw", Data(count: 50))
        func why(_ path: String, _ size: Int, name: String) throws -> RawCopies.Link.Misfit? {
            let url = try put(name, link(path, size)); defer { try? FileManager.default.removeItem(at: url) }
            return try #require(RawCopies.survey(under: [folder]).first).links[0].misfit
        }
        #expect(try why(a.path, 50, name: "A_MCRAW_LINK.mov") == nil)
        #expect(try why("/moved/A.mcraw", 50, name: "A_MCRAW_LINK.mov") == nil, "the RAW beside it is the one")
        #expect(try why(a.path, 90, name: "A_MCRAW_LINK.mov") == .different, "trimmed since")
        #expect(try why(folder.path + "/Z.mcraw", 90, name: "Z_MCRAW_LINK.mov") == .gone)
        #expect(try why(a.path, 50, name: "Z_MCRAW_LINK.mov") == nil, "it says where its RAW is")
        #expect(try why("/Volumes/not there \(UUID())/Z.mcraw", 90, name: "Z_MCRAW_LINK.mov") == nil, "its drive may come back")
    }

    @Test func oneByteApartIsNotACopy() throws {
        defer { clean() }
        var raw = Data(count: 20 << 20); raw[5] = 9
        let url = try put("A.mcraw", raw), mov = try put("A_MCRAW.mov", movie(raw))
        let found = try #require(MotionCamMovie.read(url: mov))
        var seen: [Int64] = []
        try RawCopies.compare(raw: url, movie: found) { seen.append($0); return true }
        #expect(seen == [0, 16 << 20, 20 << 20])
        #expect(throws: RawCopies.Failure.cancelled) { try RawCopies.compare(raw: url, movie: found) { _ in false } }
        #expect(throws: RawCopies.Failure.changed) {
            try RawCopies.compare(raw: url, movie: found) { done in
                if done == 20 << 20 { try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: url.path) }
                return true
            }
        }
        raw[raw.count - 1] = 1; try raw.write(to: url)
        #expect(throws: RawCopies.Failure.different) { try RawCopies.compare(raw: url, movie: found) }
        try Data(count: 100).write(to: url)
        #expect(throws: RawCopies.Failure.different) { try RawCopies.compare(raw: url, movie: found) }
    }
}
