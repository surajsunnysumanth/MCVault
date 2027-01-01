import CoreVideo
import Foundation
import ImageIO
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

    func testNextToTheClip() {
        XCTAssertTrue(ExportLocations.settingsURL.path.hasPrefix(home.path))
        ExportLocations.setFolder(nil, for: .still)
        let d = ExportLocations.directory(for: .still, clipPath: "/Volumes/X/Shoot/a.mcraw")
        XCTAssertEqual(d.url.path, "/Volumes/X/Shoot/Stills")
        XCTAssertFalse(d.fellBack)
        XCTAssertEqual(GradedExport.outputURL(forClip: "/Volumes/X/Shoot/a.mcraw").path, "/Volumes/X/Shoot/a_graded.mov")
    }

    func testChosenFolderIsUsedPerKind() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        ExportLocations.setFolder(dir, for: .movie)
        ExportLocations.setFolder(nil, for: .still)
        // Created on first use, on a volume that is there.
        XCTAssertEqual(GradedExport.outputURL(forClip: "/Volumes/X/Shoot/a.mcraw").deletingLastPathComponent().path,
                       dir.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(ExportLocations.directory(for: .still, clipPath: "/Volumes/X/Shoot/a.mcraw").url.path, "/Volumes/X/Shoot/Stills")
    }

    func testUnavailableFolderFallsBackAndSaysSo() {
        ExportLocations.setFolder(URL(fileURLWithPath: "/Volumes/NoSuchDrive-\(UUID().uuidString)/Exports"), for: .still)
        let d = ExportLocations.directory(for: .still, clipPath: "/tmp/clip.mcraw")
        XCTAssertEqual(d.url.path, "/tmp/Stills")
        XCTAssertTrue(d.fellBack)
    }

    func testBesideTheClipUntilAPlaceIsChosen() {
        for kind in ExportLocations.Kind.allCases { XCTAssertNil(ExportLocations.folder(for: kind)) }
    }

    /// Each kind in its own folder, the same name on both, and nothing ever replaced.
    func testStillNames() throws {
        let dir = home.appendingPathComponent("Stills"), fm = FileManager.default
        ExportLocations.setFolder(dir, for: .still)
        func names(_ c: StillExport.Choice) -> [String] {
            StillExport.outputs(clipPath: home.path + "/shoot/a.mcraw", frame: 42, choice: c).values
                .map { String($0.path.dropFirst(dir.standardizedFileURL.path.count)) }.sorted()
        }
        XCTAssertEqual(names(.init()), ["/DNG/a_0042.dng", "/JPG/a_0042.jpg"])
        try fm.createDirectory(at: dir.appendingPathComponent("JPG"), withIntermediateDirectories: true)
        fm.createFile(atPath: dir.path + "/JPG/a_0042.jpg", contents: nil)
        XCTAssertEqual(names(.init()), ["/DNG/a_0042 2.dng", "/JPG/a_0042 2.jpg"])
        XCTAssertEqual(names(.init(picture: .png, dng: false)), ["/PNG/a_0042.png"])
        // Beside the clip, unless a place was chosen.
        ExportLocations.setFolder(nil, for: .still)
        let beside = StillExport.outputs(clipPath: home.path + "/a.mcraw", frame: 1, choice: .init())
        XCTAssertEqual(Set(beside.values.map(\.path)), [home.path + "/Stills/JPG/a_0001.jpg", home.path + "/Stills/DNG/a_0001.dng"])
    }

    func testAStillIsAlwaysSomething() {
        XCTAssertEqual(StillExport.Choice.stored(), .init(picture: .jpg, dng: true))
        StillExport.Choice(picture: nil, dng: true).store()
        XCTAssertEqual(StillExport.Choice.stored(), .init(picture: nil, dng: true))
        StillExport.Choice(picture: nil, dng: false).store()
        XCTAssertEqual(StillExport.Choice.stored(), .init())
    }

    /// 16-bit values come back out of a PNG exactly, and values outside the range do not wrap.
    func testPictureKeepsItsValues() throws {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 3, 2, kCVPixelFormatType_64RGBAHalf, nil, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let row = CVPixelBufferGetBytesPerRow(pb!), base = CVPixelBufferGetBaseAddress(pb!)!
        for (i, v) in [Float16(0), 0.5, 1, 1.7, -0.2, .nan].enumerated() {
            let at = base.advanced(by: i / 3 * row).assumingMemoryBound(to: Float16.self) + i % 3 * 4
            for c in 0 ..< 3 { at[c] = v }
            at[3] = 1
        }
        CVPixelBufferUnlockBaseAddress(pb!, [])
        let url = home.appendingPathComponent("p.png")
        try StillExport.write(XCTUnwrap(StillExport.image(pb!)), as: .png, to: url)
        let back = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(back.bitsPerComponent, 16)
        XCTAssertEqual(back.colorSpace?.name, CGColorSpace.sRGB)
        let data = try XCTUnwrap(back.dataProvider?.data as Data?), per = back.bitsPerPixel / 16
        let values = data.withUnsafeBytes { raw in (0 ..< 6).map { i in
            raw.loadUnaligned(fromByteOffset: i / 3 * back.bytesPerRow + i % 3 * per * 2, as: UInt16.self) } }
        let little = back.bitmapInfo.contains(.byteOrder16Little)
        XCTAssertEqual(values.map { little ? $0 : $0.byteSwapped }, [0, 32768, 65535, 65535, 0, 0])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path).filter { $0.contains("partial") }, [])
    }
}
