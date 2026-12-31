import XCTest
@testable import MCRAWCore

/// The engine is asked once whether it can begin at any frame, and a replaced engine is asked again.
final class StartFrameTests: XCTestCase {
    private func engine(_ help: String, at url: URL, count: URL, made: Date) throws {
        try "#!/bin/sh\necho x >> '\(count.path)'\necho '\(help)'\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755, .modificationDate: made], ofItemAtPath: url.path)
    }

    func testAsksTheEngineOnceAndAgainWhenItIsReplaced() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("start-frame-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("engine"), count = dir.appendingPathComponent("count")
        try engine("pipe FILE.mcraw", at: tool, count: count, made: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertFalse(Engine.startsAnywhere(tool))
        XCTAssertFalse(Engine.startsAnywhere(tool))
        XCTAssertEqual(try String(contentsOf: count, encoding: .utf8), "x\n")
        try engine("pipe --start-frame N FILE.mcraw", at: tool, count: count, made: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertTrue(Engine.startsAnywhere(tool))
        XCTAssertFalse(Engine.startsAnywhere(dir.appendingPathComponent("absent")))
    }
}
