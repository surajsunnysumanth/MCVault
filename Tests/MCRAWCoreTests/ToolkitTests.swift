import CryptoKit
import XCTest
@testable import MCRAWCore

final class ToolkitTests: XCTestCase {
    private var dir: URL!
    private var folder: URL { dir.appendingPathComponent("Tools") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// A zip served from disk, with one program in a folder of its own.
    private func archive(_ name: String, _ text: String, sha256: String? = nil) throws -> Toolkit.Download {
        let inside = dir.appendingPathComponent("src-\(name)/pack")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let program = inside.appendingPathComponent(name)
        try Data(text.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let zip = dir.appendingPathComponent("\(name).zip")
        Tool.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", dir.appendingPathComponent("src-\(name)").path, zip.path])
        let data = try Data(contentsOf: zip)
        return .init(url: zip.absoluteString, sha256: sha256 ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                     size: Int64(data.count), files: ["pack/\(name)"])
    }

    private func there() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    func testInstallsEveryProgramReadyToRunAndReplacesAnOlderOne() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: folder.appendingPathComponent("one"))
        try Toolkit.install([archive("one", "#!/bin/sh\necho hello"), archive("two", "x")], into: folder) { _ in }
        XCTAssertEqual(there(), ["one", "two"], "and no download is left behind")
        XCTAssertEqual(Tool.run(folder.appendingPathComponent("one").path, []), "hello\n")
    }

    func testAnUnexpectedFileIsRefusedAndNothingIsInstalled() throws {
        let good = try archive("one", "x"), bad = try archive("two", "y", sha256: String(repeating: "0", count: 64))
        XCTAssertThrowsError(try Toolkit.install([good, bad], into: folder) { _ in })
        XCTAssertEqual(there(), [])
    }

    func testAFailedDownloadSaysSoAndLeavesNothing() throws {
        let gone = Toolkit.Download(url: "file:///nowhere/at/all.zip", sha256: "", size: 1, files: ["a"])
        XCTAssertThrowsError(try Toolkit.install([gone], into: folder) { _ in }) { XCTAssertTrue("\($0)".contains("did not finish"), "\($0)") }
        XCTAssertEqual(there(), [])
    }

    func testAnInstallerIsCheckedKeptAndNotFetchedTwice() throws {
        let d = try archive("one", "x")
        let first = try Toolkit.installer(d, in: folder) { _ in }
        XCTAssertEqual(there(), ["one.zip"])
        try FileManager.default.removeItem(at: dir.appendingPathComponent("one.zip"))
        XCTAssertEqual(try Toolkit.installer(d, in: folder) { _ in }, first, "the copy already here is used")
        try Data("tampered".utf8).write(to: first)
        XCTAssertThrowsError(try Toolkit.installer(d, in: folder) { _ in }, "a changed copy is not")
    }

    func testAnUnexpectedInstallerIsRefused() throws {
        XCTAssertThrowsError(try Toolkit.installer(archive("one", "x", sha256: String(repeating: "0", count: 64)), in: folder) { _ in })
        XCTAssertEqual(there(), [])
    }

    func testEveryDownloadIsPinned() {
        for d in Toolkit.allCases.flatMap(\.downloads) {
            XCTAssertTrue(d.url.hasPrefix("https://") && !d.url.contains("latest"), d.url)
            XCTAssertEqual(d.sha256.count, 64)
        }
    }
}
