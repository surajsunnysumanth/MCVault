import Foundation
import XCTest
@testable import MCRAWCore

final class ExportLocationsTests: XCTestCase {
    private var home: URL!

    /// A sandbox `MCVAULT_HOME`, so the real export settings are never touched.
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-exports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("MCVAULT_HOME", home.path, 1)
    }

    override func tearDownWithError() throws {
        unsetenv("MCVAULT_HOME")
        try? FileManager.default.removeItem(at: home)
    }

    func testDefaultsToNextToTheClip() {
        XCTAssertTrue(ExportLocations.settingsURL.path.hasPrefix(home.path))
        let d = ExportLocations.directory(for: .dng, clipPath: "/Volumes/X/Shoot/a.mcraw")
        XCTAssertEqual(d.url.path, "/Volumes/X/Shoot")
        XCTAssertFalse(d.fellBack)
        XCTAssertEqual(GradedExport.outputURL(forClip: "/Volumes/X/Shoot/a.mcraw").path, "/Volumes/X/Shoot/a_graded.mov")
    }

    func testChosenFolderIsUsedPerKind() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        ExportLocations.setFolder(dir, for: .movie)
        ExportLocations.setFolder(nil, for: .dng)
        // Created on first use, on a volume that is there.
        XCTAssertEqual(GradedExport.outputURL(forClip: "/Volumes/X/Shoot/a.mcraw").deletingLastPathComponent().path,
                       dir.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(ExportLocations.directory(for: .dng, clipPath: "/Volumes/X/Shoot/a.mcraw").url.path, "/Volumes/X/Shoot")
    }

    func testUnavailableFolderFallsBackAndSaysSo() {
        ExportLocations.setFolder(URL(fileURLWithPath: "/Volumes/NoSuchDrive-\(UUID().uuidString)/Exports"), for: .dng)
        let d = ExportLocations.directory(for: .dng, clipPath: "/tmp/clip.mcraw")
        XCTAssertEqual(d.url.path, "/tmp")
        XCTAssertTrue(d.fellBack)
    }
}
