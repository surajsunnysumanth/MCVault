import Metal
import XCTest
@testable import MCRAWCore

final class FilmTests: XCTestCase {
    private let portra = Film(category: "Still Film", stock: "Kodak Portra 400", print: "Kodak Professional Portra Endura")
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-film-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Any existing file will do as the plug-in: the pretend helper never opens it.
        setenv("MCVAULT_FILM_PLUGIN", folder.path, 1)
    }

    override func tearDown() {
        FilmEngine.preview.close()
        FilmEngine.helperOverride = nil
        unsetenv("MCVAULT_FILM_PLUGIN")
        FilmPlugin.set(.installed)
        try? FileManager.default.removeItem(at: folder)
    }

    /// A stand-in for the helper: says hello, takes the memory, then does `onFrame` when asked for a picture.
    private func helper(onFrame: String) throws {
        let url = folder.appendingPathComponent("helper")
        try """
        #!/bin/bash
        echo "ready 9.9"
        while read -r verb w h time n; do
          case $verb in
            map) echo ok;;
            list) echo '{"stocks":{"Still Film":["Kodak Portra 400"]},"prints":{"Still Film":["Kodak Professional Portra Endura"]},"formats":["35mm"]}';;
            frame) for ((i = 0; i < n; i++)); do read -r x; done; \(onFrame);;
          esac
        done
        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        FilmEngine.helperOverride = url
    }

    private func draw(_ e: FilmEngine) throws -> Int { try e.frame(width: 4, height: 2, time: 0, film: portra, fill: { _ in }, take: { $0.length }) }

    // MARK: the grade

    func testAFilmIsStoredWithTheGradeAndComesBack() throws {
        var g = Grade()
        g.film = portra
        g.finish = .film
        g.film?.halation = true
        g.film?.halationAmount = 9
        XCTAssertFalse(g.isDefault)
        let back = try Grade.decode(payload: g.clamped().payload())
        XCTAssertEqual(back.film?.stock, "Kodak Portra 400")
        XCTAssertEqual(back.film?.halationAmount, 4)
        XCTAssertEqual(back, g.clamped())
    }

    func testGradesWithoutAFilmReadAndWriteAsBefore() throws {
        XCTAssertFalse(try Grade().payload().contains("film"))
        XCTAssertNil(try Grade.decode(payload: #"{"version":2,"exposure":1}"#).film)
        // Something a later build wrote there must not cost the clip its grade.
        let odd = try Grade.decode(payload: #"{"version":2,"exposure":1,"film":{"roll":3}}"#)
        XCTAssertNil(odd.film)
        XCTAssertEqual(odd.exposure, 1)
    }

    func testAnotherStockKeepsTheSettingsAndOnlyChangesAPrintThatWouldNotFit() {
        var f = portra
        f.print = "Kodak Ektacolor Edge"; f.grain = true; f.push = 1
        let sibling = f.changed(to: Film(category: "Still Film", stock: "Kodak Gold 200", print: "Kodak Professional Portra Endura"))
        XCTAssertEqual(sibling.print, "Kodak Ektacolor Edge")
        XCTAssertTrue(sibling.grain)
        let slide = f.changed(to: Film(category: FilmCatalogue.slides, stock: "Fujifilm Velvia 100", print: nil))
        XCTAssertNil(slide.print)
        XCTAssertEqual(slide.push, 1)
    }

    func testSettingsComeInTheOrderThePlugInNeeds() throws {
        let s = portra.settings
        func at(_ p: String) throws -> Int { try XCTUnwrap(s.firstIndex { $0.hasPrefix(p + "=") }, p) }
        XCTAssertLessThan(try at("filmCategory"), try at("film"))
        XCTAssertLessThan(try at("printCategory"), try at("paper"))
        XCTAssertTrue(s.contains("process=0"))
        let slide = Film(category: FilmCatalogue.slides, stock: "Fujifilm Velvia 100", print: nil).settings
        XCTAssertTrue(slide.contains("process=1"))
        XCTAssertFalse(slide.contains { $0.hasPrefix("paper") })
    }

    func testTheCatalogueSaysWhatAnInstalledVersionLacks() throws {
        let c = FilmCatalogue(version: "1", stocks: ["Still Film": ["Kodak Portra 400"], "B&W Still Film": ["Ilford FP 4"]],
                              prints: ["Still Film": ["Kodak Ektacolor Edge", "Kodak Professional Portra Endura"]], formats: ["35mm"])
        XCTAssertNil(c.missing(from: portra))
        XCTAssertEqual(c.films(on: .still).first?.print, "Kodak Professional Portra Endura")
        XCTAssertEqual(c.films(on: .blackAndWhite).map(\.stock), ["Ilford FP 4"])
        var f = portra
        f.stock = "Kodak Aerochrome"
        XCTAssertEqual(c.missing(from: f), "Kodak Aerochrome")
    }

    // MARK: the light a film gets

    func testAnUntouchedGradeGivesTheFilmTheClipAsRecorded() throws {
        var g = Grade()
        g.film = portra
        g.finish = .film
        let pass = try XCTUnwrap(GradeRender.film(grade: g, colour: nil, size: 17))
        for v in [0.1, 0.35, 0.6, 0.9] {
            let out = pass.table.sample(v, v, v)
            XCTAssertEqual(out[1], v * 256 / 255, accuracy: 0.004)
        }
        g.exposure = 1
        let up = try XCTUnwrap(GradeRender.film(grade: g, colour: nil, size: 33)).table.sample(0.5, 0.5, 0.5)
        XCTAssertEqual(up[1], AppleLog.fromLinear(AppleLog.toLinear(0.5 * 256 / 255) * 2), accuracy: 0.004)
    }

    // MARK: a plug-in that misbehaves

    func testAPictureGoesThereAndBack() throws {
        try helper(onFrame: "echo ok")
        let e = FilmEngine()
        defer { e.close() }
        XCTAssertGreaterThanOrEqual(try draw(e), 4 * 2 * 16)
        XCTAssertEqual(try e.catalogue().version, "9.9")
    }

    func testACrashIsAnErrorAndTheNextPictureStartsAfresh() throws {
        try helper(onFrame: "kill -SEGV $$")
        let e = FilmEngine()
        defer { e.close() }
        XCTAssertThrowsError(try draw(e)) { XCTAssertEqual($0 as? FilmPlugin.Problem, .stopped("it closed by itself")) }
        XCTAssertNil(e.processID)
        try helper(onFrame: "echo ok")
        XCTAssertNoThrow(try draw(e))
    }

    func testOnScreenACrashStopsThePlugInUntilSomebodyAsks() throws {
        try helper(onFrame: "exit 3")
        FilmPlugin.set(.installed)
        XCTAssertThrowsError(try draw(.preview))
        XCTAssertEqual(FilmPlugin.status, .stopped("it closed by itself"))
        try helper(onFrame: "echo ok")
        XCTAssertThrowsError(try draw(.preview))
        XCTAssertNil(FilmEngine.preview.processID, "it must not be started again by itself")
        XCTAssertNotNil(FilmPlugin.check().catalogue)
        XCTAssertNoThrow(try draw(.preview))
        FilmEngine.preview.close()
    }

    func testAHungPlugInIsGivenUpOn() throws {
        try helper(onFrame: "sleep 60")
        let was = FilmEngine.patience
        FilmEngine.patience = 1
        defer { FilmEngine.patience = was }
        let t = Date()
        XCTAssertThrowsError(try draw(FilmEngine()))
        XCTAssertLessThan(Date().timeIntervalSince(t), 5)
    }

    func testAStockThisVersionLacksDoesNotStopThePlugIn() throws {
        try helper(onFrame: "echo 'error this version has no “Kodak Portra 400”'")
        FilmPlugin.set(.installed)
        XCTAssertThrowsError(try draw(.preview)) { XCTAssertEqual($0 as? FilmPlugin.Problem, .lacks("“Kodak Portra 400”")) }
        XCTAssertEqual(FilmPlugin.status, .installed)
        FilmEngine.preview.close()
    }

    func testAMissingPlugInIsSaidToBeMissing() throws {
        setenv("MCVAULT_FILM_PLUGIN", folder.appendingPathComponent("gone").path, 1)
        XCTAssertEqual(FilmPlugin.check(), .missing)
        XCTAssertThrowsError(try draw(.preview)) { XCTAssertEqual($0 as? FilmPlugin.Problem, .missing) }
    }

    // MARK: the renderer

    /// Grey frames through a film that crashes: the preview shows the standard picture, an export reports it.
    func testAnOldPlugInCountsAsMissingAndIsNamed() throws {
        func install(_ version: String) throws {
            let contents = folder.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        try helper(onFrame: "echo ok")
        try install("0.5.0")
        XCTAssertEqual(FilmPlugin.check(), .missing)
        XCTAssertEqual(FilmPlugin.outdated, "0.5.0")
        XCTAssertTrue(FilmPlugin.Problem.missing.localizedDescription.contains("0.5.0 is too old"))
        for version in ["0.6", "0.6.0", "0.10.0", "1.0"] {
            try install(version)
            XCTAssertNil(FilmPlugin.outdated, version)
            XCTAssertNotNil(FilmPlugin.check().catalogue, version)
        }
    }

    func testThePreviewCarriesOnWithoutTheFilmAndAnExportDoesNot() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil)
        try helper(onFrame: "exit 1")
        var g = Grade()
        g.film = portra
        g.finish = .film
        let (cube, local) = GradeRender.make(grade: g, colour: nil, look: nil, size: 17)
        func renderer(_ film: FilmPass?) throws -> MetalFrameRenderer {
            let r = try MetalFrameRenderer(sourceWidth: 64, sourceHeight: 48, outWidth: 64, outHeight: 48, rotation: 0, table: cube,
                                           analytic: false, local: local, film: film)
            r.filmEngine = FilmEngine()
            return r
        }
        func frame(_ r: MetalFrameRenderer) throws -> Data {
            let slot = try r.makeSlot()
            let p = slot.bytes.assumingMemoryBound(to: UInt16.self), n = 64 * 48
            for i in 0 ..< n { p[i] = 1800; p[n + i] = 2048; p[2 * n + i] = 2048 }
            return BGRA.read(try r.render(slot).wait())
        }
        let film = GradeRender.film(grade: g, colour: nil, size: 17)
        XCTAssertEqual(try frame(renderer(film)), try frame(renderer(nil)))
        let export = try renderer(film)
        export.filmIsRequired = true
        XCTAssertThrowsError(try frame(export)) { XCTAssertEqual($0 as? FilmPlugin.Problem, .stopped("it closed by itself")) }
    }
}
