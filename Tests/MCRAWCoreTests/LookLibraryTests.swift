import Metal
import XCTest
@testable import MCRAWCore

/// Looks v1: the `.cube` parser, the library on disk, the input-space guesser, the derived preview cube and
/// the fallback. Every cube here is synthetic and generated in the test; no commercial LUT is ever read.
final class CubeFileTests: XCTestCase {
    private func identity(_ n: Int, header: String = "", sep: String = " ", eol: String = "\n") -> String {
        var text = header + "LUT_3D_SIZE \(n)" + eol
        let d = Double(n - 1)
        for b in 0 ..< n { for g in 0 ..< n { for r in 0 ..< n {
            text += [Double(r) / d, Double(g) / d, Double(b) / d].map { String(format: "%.6f", $0) }
                .joined(separator: sep) + eol
        } } }
        return text
    }

    func testReadsTitleCommentsDomainAndIdentity() throws {
        let cube = try CubeFile.parse("# made by a test\nTITLE \"Synthetic Identity\"\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
                                      + identity(3))
        XCTAssertEqual(cube.title, "Synthetic Identity")
        XCTAssertEqual(cube.size, 3)
        XCTAssertEqual(cube.entryCount, 27)
        XCTAssertEqual(cube.outOfRange, 0)
        // Red fastest: entry 1 is r = 0.5, g = b = 0.
        XCTAssertEqual(Array(cube.values[4 ..< 8]), [0.5, 0, 0, 0])
    }

    func testTabsCRLFBOMAndScientificNotation() throws {
        let body = identity(2, sep: "\t", eol: "\r\n").replacingOccurrences(of: "0.000000", with: "0e-05")
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(("TITLE \"crlf\"\r\n  \t" + body).utf8))
        let cube = try CubeFile.parse(data)
        XCTAssertEqual(cube.size, 2)
        XCTAssertEqual(cube.title, "crlf")
        XCTAssertEqual(cube.values[0], 0, accuracy: 1e-4)
        XCTAssertEqual(cube.values[4], 1)
    }

    func testSizeBounds() {
        XCTAssertThrowsError(try CubeFile.parse("LUT_3D_SIZE 1\n0 0 0\n")) {
            XCTAssertEqual($0 as? CubeFile.Problem, .sizeOutOfRange(1))
        }
        XCTAssertThrowsError(try CubeFile.parse("LUT_3D_SIZE 130\n")) {
            XCTAssertEqual($0 as? CubeFile.Problem, .sizeOutOfRange(130))
        }
        XCTAssertNoThrow(try CubeFile.parse(identity(2)))
    }

    func testRejectsWithSentences() {
        func problem(_ text: String) -> CubeFile.Problem? {
            do { _ = try CubeFile.parse(text); return nil } catch { return error as? CubeFile.Problem }
        }
        XCTAssertEqual(problem("LUT_1D_SIZE 1024\n" + identity(2)), .shaper1D)
        XCTAssertEqual(problem("LUT_3D_INPUT_RANGE 0 1\n" + identity(2)), .inputRange)
        XCTAssertEqual(problem("DOMAIN_MAX 2 2 2\n" + identity(2)), .domain("DOMAIN_MAX 2 2 2"))
        XCTAssertEqual(problem("DOMAIN_MIN -0.1 0 0\n" + identity(2)), .domain("DOMAIN_MIN -0.1 0 0"))
        XCTAssertEqual(problem("LUT_IN_VIDEO_RANGE\n" + identity(2)), .videoRange)
        XCTAssertEqual(problem("LUT_3D_SIZE 2\n0 0 0\n"), .count(expected: 8, found: 1))
        XCTAssertEqual(problem(identity(2) + "1 1 1\n"), .count(expected: 8, found: 9))
        XCTAssertEqual(problem("LUT_3D_SIZE 2\n0 0\n"), .badEntry(line: 2))
        XCTAssertEqual(problem("LUT_3D_SIZE 2\n0 0 0 0\n"), .badEntry(line: 2))
        XCTAssertEqual(problem("LUT_3D_SIZE 2\nnan 0 0\n"), .nonFinite(line: 2))
        XCTAssertEqual(problem("LUT_3D_SIZE 2\n0 inf 0\n"), .nonFinite(line: 2))
        XCTAssertEqual(problem("0 0 0\nLUT_3D_SIZE 2\n"), .dataBeforeSize(line: 1))
        XCTAssertEqual(problem("TITLE \"x\"\n"), .noSize)
        XCTAssertEqual(problem("FOO 1\n" + identity(2)), .unknownKeyword("FOO", line: 1))
        // Every problem reads as a sentence for the import review.
        XCTAssertTrue(CubeFile.Problem.shaper1D.description.contains("1D"))
        XCTAssertTrue(CubeFile.Problem.count(expected: 35937, found: 12).description.contains("35,937"))
    }

    func testOutOfRangeOutputsAreKeptAndCounted() throws {
        let cube = try CubeFile.parse("LUT_3D_SIZE 2\n" + String(repeating: "1.2 -0.1 0.5\n", count: 8))
        XCTAssertEqual(cube.outOfRange, 16)
        XCTAssertEqual(cube.values[0], 1.2, accuracy: 1e-6)
        XCTAssertTrue(cube.text(clamp: true).contains("1.000000 0.000000 0.500000"))
    }

    func testWriterRoundTripsAndTheOldParserStillAgrees() throws {
        let made = CubeFile.make(size: 5, title: "Synthetic Warm") { r, g, b in [r * 0.9 + 0.05, g, b * 0.8] }
        let text = made.text()
        let back = try CubeFile.parse(text)
        XCTAssertEqual(back.size, 5)
        XCTAssertEqual(back.title, "Synthetic Warm")
        for (a, b) in zip(made.values, back.values) { XCTAssertEqual(a, b, accuracy: 1e-6) }
        let legacy = try MetalFrameRenderer.parseCube(text)
        XCTAssertEqual(legacy.size, 5)
        XCTAssertEqual(legacy.values, back.values)
    }

    func testTetrahedralSampleIsExactOnAnIdentity() throws {
        let cube = try CubeFile.parse(identity(5))
        for rgb in [[0.1, 0.7, 0.3], [0.95, 0.05, 0.5], [0.33, 0.33, 0.33]] {
            let out = cube.sample(rgb[0], rgb[1], rgb[2])
            for c in 0 ..< 3 { XCTAssertEqual(out[c], rgb[c], accuracy: 1e-6) }
        }
    }

    func testParsesA65CubeQuickly() throws {
        let text = CubeFile.make(size: 65) { r, g, b in [r, g, b] }.text()
        let start = Date()
        let cube = try CubeFile.parse(text)
        XCTAssertEqual(cube.entryCount, 65 * 65 * 65)
        // The old String-splitting parser took seconds here in debug; this is the reason the cache exists
        // at all, not a benchmark. Generous so a loaded CI machine does not flake.
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testTableCacheReturnsTheSameTableWithoutRereading() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-cache-\(UUID()).cube")
        defer { try? FileManager.default.removeItem(at: url) }
        try identity(3).write(to: url, atomically: true, encoding: .utf8)
        let first = try LookTableCache.table(for: url)
        // Overwrite the file: a cached path keeps answering with what it parsed (paths never change meaning).
        try identity(2).write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(try LookTableCache.table(for: url).size, first.size)
        LookTableCache.evict(url)
        XCTAssertEqual(try LookTableCache.table(for: url).size, 2)
        LookTableCache.evict(url)
    }
}

final class LookLibraryTests: XCTestCase {
    private var root: URL!
    private var sources: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-looks-\(UUID())")
        root = base.appendingPathComponent("looks")
        sources = base.appendingPathComponent("sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    }

    /// A synthetic cube file under `sources/<folder>/<name>.cube`.
    @discardableResult
    private func write(_ name: String, folder: String = "Synthetic Prints", size: Int = 3,
                       tint: Double = 1) throws -> URL {
        let dir = sources.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name).cube")
        let cube = CubeFile.make(size: size, title: "Generated by a test") { r, g, b in [r * tint, g, b] }
        try cube.text().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testImportCopiesHashesAndRecords() throws {
        let src = try write("APPLE LOG Warm Print", tint: 0.9)
        let library = LookLibrary(root: root)
        let outcomes = library.importFiles([src], now: Date(timeIntervalSince1970: 1_800_000_000))
        guard case .added(let look) = outcomes.first?.kind else { return XCTFail("\(outcomes)") }

        let bytes = try Data(contentsOf: src)
        XCTAssertEqual(look.id, LookLibrary.sha256(bytes))
        XCTAssertEqual(look.id.count, 64)
        XCTAssertEqual(look.name, "APPLE LOG Warm Print")
        XCTAssertEqual(look.shortName, "Warm Print")
        XCTAssertEqual(look.family, "Synthetic Prints")
        XCTAssertEqual(look.inputSpace, .appleLog)
        XCTAssertEqual(look.inputSpaceGuess, "apple log")
        XCTAssertEqual(look.outputEncoding, .rec709Gamma24)
        XCTAssertEqual(look.size, 3)
        XCTAssertEqual(look.title, "Generated by a test")
        XCTAssertEqual(look.bytes, Int64(bytes.count))
        XCTAssertEqual(look.sourcePath, src.standardizedFileURL.path)
        XCTAssertNil(look.resolveRelativePath)

        // The copy is byte-exact and hash-named; the original is untouched.
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("\(look.id).cube")), bytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))

        // The manifest round-trips through a fresh instance.
        let reread = LookLibrary(root: root)
        XCTAssertEqual(reread.looks, [look])
        let json = try String(contentsOf: root.appendingPathComponent("looks.json"), encoding: .utf8)
        XCTAssertTrue(json.contains("\"importedAt\""))
        XCTAssertTrue(json.contains(look.id))
    }

    func testDedupesByContentAndSuffixesSameNames() throws {
        let a = try write("Night", folder: "Apple Log A", tint: 0.8)
        let library = LookLibrary(root: root)
        library.importFiles([a])
        // Same bytes under another name: already in Looks.
        let copy = sources.appendingPathComponent("copy.cube")
        try FileManager.default.copyItem(at: a, to: copy)
        let again = library.importFiles([copy])
        guard case .duplicate(let existing) = again.first?.kind else { return XCTFail("\(again)") }
        XCTAssertEqual(existing.name, "Night")
        // Same name, different bytes: kept, with a suffix.
        let b = try write("Night", folder: "Apple Log B", tint: 0.7)
        guard case .added(let second) = library.importFiles([b]).first?.kind else { return XCTFail() }
        XCTAssertEqual(second.name, "Night 2")
        XCTAssertEqual(library.looks.count, 2)
    }

    func testFolderImportRejectsBadFilesWithReasons() throws {
        try write("Apple Log Good", folder: "Mixed")
        let mixed = sources.appendingPathComponent("Mixed")
        try "LUT_1D_SIZE 4\n0 0 0\n".write(to: mixed.appendingPathComponent("shaper.cube"), atomically: true, encoding: .utf8)
        try "LUT_3D_SIZE 2\n0 0 0\n".write(to: mixed.appendingPathComponent("short.cube"), atomically: true, encoding: .utf8)
        try "not a lut".write(to: mixed.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        let library = LookLibrary(root: root)
        let outcomes = library.importFiles([mixed])
        XCTAssertEqual(outcomes.count, 3, "only .cube files are picked up from a folder")
        let reasons = outcomes.compactMap { o -> String? in if case .rejected(let r) = o.kind { return r } else { return nil } }
        XCTAssertEqual(Set(reasons), ["1D shaper not supported", "wrong number of entries"])
        XCTAssertEqual(library.looks.map(\.name), ["Apple Log Good"])
        // A picked file that is not a cube says so.
        let txt = library.importFiles([mixed.appendingPathComponent("readme.txt")])
        XCTAssertEqual(txt.first?.kind, .rejected("not a .cube file"))
    }

    func testNonAppleLogIsStoredButNotSelectable() throws {
        let src = try write("Alexa 250D Print", folder: "OSM - ARRI LogC3")
        let library = LookLibrary(root: root)
        guard case .notAppleLog(let look) = library.importFiles([src]).first?.kind else { return XCTFail() }
        XCTAssertEqual(look.inputSpace, .arriLogC3)
        XCTAssertFalse(look.isSelectable)
        XCTAssertEqual(look.disabledReason?.hasPrefix("Built for ARRI LogC3"), true)
        let resolved = ResolvedLook.resolve(.user(look.id), library: library)
        XCTAssertEqual(resolved.source, .standard)
        XCTAssertNotNil(resolved.notice)
        // The person's word overrides the guess.
        try library.setInputSpace(id: look.id, .appleLog)
        XCTAssertTrue(library.look(id: look.id)!.isSelectable)
        XCTAssertNil(library.look(id: look.id)!.inputSpaceGuess)
        if case .user = ResolvedLook.resolve(.user(look.id), library: library).source {} else { XCTFail() }
    }

    func testRemoveDeletesCopyAndDerivedOnlyAndCanBeUndone() throws {
        let src = try write("Apple Log Cool", tint: 0.6)
        let library = LookLibrary(root: root)
        library.importFiles([src])
        let look = try XCTUnwrap(library.looks.first)
        let derived = try library.preparedCube(for: look)
        try library.setOutput(id: look.id, .asIs)
        let derivedAsIs = try library.preparedCube(for: library.look(id: look.id)!)
        XCTAssertNotEqual(derived, derivedAsIs)
        let unrelated = root.appendingPathComponent("derived/someone-else.cube")
        try "x".write(to: unrelated, atomically: true, encoding: .utf8)

        let removed = try XCTUnwrap(try library.remove(id: look.id))
        XCTAssertTrue(library.looks.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.cubeURL(for: look).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: derived.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: derivedAsIs.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path), "only this look's derived cubes go")
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "the original is never touched")
        XCTAssertTrue(LookLibrary(root: root).looks.isEmpty, "the manifest was rewritten")

        try library.restore(removed)
        XCTAssertEqual(library.looks.map(\.id), [look.id])
        XCTAssertTrue(library.isPresent(library.looks[0]))
    }

    func testRenameAndUnreadableManifestIsKeptAside() throws {
        let library = LookLibrary(root: root)
        library.importFiles([try write("Apple Log Dusk")])
        let id = library.looks[0].id
        try library.rename(id: id, to: "  Dusk  ")
        XCTAssertEqual(LookLibrary(root: root).looks.first?.name, "Dusk")
        try "{ not json".write(to: library.manifestURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(LookLibrary(root: root).looks.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("looks.json.unreadable").path))
    }

    func testDerivedCubeBakesTheGamma24ToRec709AReencode() throws {
        let identity = CubeFile.make(size: 5) { r, g, b in [r, g, b] }
        let exponent = StandardLook.displayGamma / StandardLook.appleGamma   // 2.4 / 1.961
        let g24 = try CubeFile.parse(LookLibrary.derivedCube(identity, encoding: .rec709Gamma24, name: "Synthetic"))
        let pass = try CubeFile.parse(LookLibrary.derivedCube(identity, encoding: .rec709A, name: "Synthetic"))
        let asIs = try CubeFile.parse(LookLibrary.derivedCube(identity, encoding: .asIs, name: "Synthetic"))
        for i in 0 ..< identity.values.count where i % 4 != 3 {
            let x = Double(identity.values[i])
            XCTAssertEqual(Double(g24.values[i]), pow(x, exponent), accuracy: 2e-6, "node \(i / 4)")
            XCTAssertEqual(pass.values[i], identity.values[i], accuracy: 1e-6)
            XCTAssertEqual(asIs.values[i], identity.values[i], accuracy: 1e-6)
        }
        // Mid grey through a print-like 2.4 output (~0.45) lands near the standard look's own grey.
        XCTAssertEqual(pow(0.453, exponent), 0.379, accuracy: 0.002)
        XCTAssertEqual(g24.title, "mcvault look: Synthetic")
        // Clamped nodes: both renderers read exactly these.
        let wild = CubeFile(size: 2, values: [Float](repeating: 1.4, count: 32))
        XCTAssertTrue(LookLibrary.derivedCube(wild, encoding: .rec709Gamma24, name: "w").contains("1.000000 1.000000 1.000000"))
    }

    func testPreparedCubeIsNamedByHashVariantAndVersion() throws {
        let library = LookLibrary(root: root)
        library.importFiles([try write("Apple Log Teal")])
        let look = library.looks[0]
        let url = try library.preparedCube(for: look)
        XCTAssertEqual(url.lastPathComponent, "\(look.id)-g24a-v1.cube")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "derived")
        XCTAssertEqual(try LookTableCache.table(for: url).size, 3)
        // A derived file that no longer parses is rebuilt, not played.
        LookTableCache.evict(url)
        try "garbage".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(try library.preparedCube(for: look), url)
        XCTAssertEqual(try CubeFile.load(url).size, 3)
    }

    func testMissingOrChangedLookFallsBackToStandardWithANotice() throws {
        let library = LookLibrary(root: root)
        library.importFiles([try write("Apple Log Gone"), try write("Apple Log Edited", tint: 0.5)])
        let gone = library.looks[0], edited = library.looks[1]

        try FileManager.default.removeItem(at: library.cubeURL(for: gone))
        XCTAssertFalse(library.isPresent(gone))
        let r1 = ResolvedLook.resolve(.user(gone.id), library: library)
        XCTAssertEqual(r1.source, .standard)
        XCTAssertEqual(r1.notice?.contains("missing"), true, r1.notice ?? "")
        XCTAssertTrue(r1.analytic)
        XCTAssertNotNil(r1.cubeURL(), "the fallback is a real frame, never a blank one")

        try "LUT_3D_SIZE 2\n".write(to: library.cubeURL(for: edited), atomically: true, encoding: .utf8)
        let r2 = ResolvedLook.resolve(.user(edited.id), library: library)
        XCTAssertEqual(r2.source, .standard)
        XCTAssertEqual(r2.notice?.contains("changed"), true, r2.notice ?? "")

        let r3 = ResolvedLook.resolve(.user(String(repeating: "0", count: 64)), library: library)
        XCTAssertEqual(r3.source, .standard)
        XCTAssertNotNil(r3.notice)
        XCTAssertNil(ResolvedLook.resolve(.standard, library: library).notice)
    }

    func testPreviewLookStorageAndBuiltIns() {
        for look in [PreviewLook.standard, .log, .user("abc123")] {
            XCTAssertEqual(PreviewLook(storageValue: look.storageValue), look)
        }
        XCTAssertNil(PreviewLook(storageValue: "user:"))
        XCTAssertNil(PreviewLook(storageValue: "rec709"))
        XCTAssertEqual(ResolvedLook.standard.cubeURL(), ColourLUT.standardURL())
        XCTAssertEqual(ResolvedLook.log.cubeURL(), ColourLUT.stillURL(), "LOG keeps playing the still cube")
        XCTAssertFalse(ResolvedLook.log.analytic)
    }

    func testFilterChainUsesTheLookCubeEscaped() {
        let url = URL(fileURLWithPath: "/tmp/a dir/x:y,z'[1].cube")
        let look = ResolvedLook(source: .user(id: "abc", cube: url), name: "Synthetic")
        let chain = LiveFrameSource.filterChain(rotation: 0, width: 8, height: 8, look: look, recovery: 0.5)
        XCTAssertTrue(chain.hasSuffix(",format=rgb48le,lut3d=/tmp/a dir/x\\\\:y\\,z\\\\\\'\\[1\\].cube,format=bgra"), chain)
        // A user look never takes the standard cube's highlight variant.
        XCTAssertFalse(chain.contains("hr"))
        // The built-ins are unchanged by the new overloads.
        XCTAssertEqual(LiveFrameSource.filterChain(rotation: 90, width: 720, height: 960, look: .standard),
                       LiveFrameSource.filterChain(rotation: 90, width: 720, height: 960))
        XCTAssertEqual(LiveFrameSource.filterChain(rotation: 0, width: 8, height: 8, look: .log),
                       LiveFrameSource.filterChain(rotation: 0, width: 8, height: 8, log: true))
        XCTAssertEqual(LiveFrameSource.filtergraphEscaped("/Users/x/.mcvault/looks/derived/ab-g24a-v1.cube"),
                       "/Users/x/.mcvault/looks/derived/ab-g24a-v1.cube")
    }

    func testSwatchPushesRampAndHuesThroughTheCube() {
        let identity = CubeFile.make(size: 9) { r, g, b in [r, g, b] }
        let sw = LookSwatch.colours(identity)
        XCTAssertEqual(sw.ramp.count, 11)
        XCTAssertEqual(sw.hues.count, 6)
        // Through an identity the ramp is the Apple Log encoding itself: black at 0.15, grey near 0.488.
        XCTAssertEqual(sw.ramp[0][1], AppleLog.fromLinear(0), accuracy: 0.01)
        XCTAssertEqual(AppleLog.fromLinear(0.18), 0.488, accuracy: 0.002)
        XCTAssertEqual(AppleLog.toLinear(AppleLog.fromLinear(0.18)), 0.18, accuracy: 1e-9)
        XCTAssertGreaterThan(sw.hues[0][0], sw.hues[0][1], "the red patch is red")
    }
}

final class LogSpaceGuessTests: XCTestCase {
    /// The CinePrint35 OSM folder names as strings only (no file is read), plus the traps.
    func testGuessesFromFileFolderAndTitle() {
        let cases: [([String], LogSpace)] = [
            (["APPLE LOG 250D OSM", "OSM - Apple Log"], .appleLog),
            (["Warm", "OSM - Apple Log"], .appleLog),
            (["AppleLog_Film"], .appleLog),
            (["ALEXA 250D OSM", "OSM - ARRI LogC3"], .arriLogC3),
            (["Alexa 250D -1 STOP OSM", "OSM - ARRI LogC3"], .arriLogC3),
            (["ALEXA 35 500T", "OSM - ARRI LogC4"], .unknown),
            (["LogC4 Print"], .unknown),
            (["SONY 250D OSM", "OSM - Sony S-Log3"], .sLog3),
            (["S-LOG3 Print"], .sLog3),
            (["VLOG 250D OSM", "OSM - Panasonic V-Log"], .vLog),
            (["CANON 250D OSM", "OSM - Canon Log 2"], .canonLog2),
            (["FUJI 250D OSM", "OSM - Fujifilm F-Log2"], .fLog2),
            (["RED 250D OSM", "OSM - RED IPP2 (Log3G10)"], .redLog3G10),
            (["BMD 250D OSM", "OSM - Blackmagic Gen5"], .bmdFilmGen5),
            (["Reduced Contrast", "Looks"], .unknown),
            (["Teal Orange", "Downloads", "Generated by Resolve"], .unknown),
        ]
        for (texts, want) in cases {
            XCTAssertEqual(LogSpace.guess(texts).space, want, "\(texts)")
        }
        XCTAssertEqual(LogSpace.guess(["APPLE LOG 250D"]).token, "apple log")
        XCTAssertNil(LogSpace.guess(["Teal"]).token)
    }
}

/// One derived cube, both renderers: a synthetic 12-bit frame through ffmpeg's real chain (lut3d reading the
/// derived file from a folder whose name needs filtergraph escaping) and through the Metal shader with the
/// same table must agree to 1/255, the bar the standard look already meets.
final class LookParityTests: XCTestCase {
    func testDerivedLookCubeMatchesAcrossFFmpegAndMetal() throws {
        let ffmpeg = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.isExecutableFile(atPath: ffmpeg) else { throw XCTSkip("no ffmpeg") }
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mcv parity, a:b [\(UUID().uuidString.prefix(6))]")
        defer { try? FileManager.default.removeItem(at: base) }
        let sources = base.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        // A synthetic print-ish monitoring LUT: the standard look with a warm tint and lift, written for 2.4.
        let cube = CubeFile.make(size: 33, title: "Synthetic parity look") { r, g, b in
            StandardLook.apply([r, g, b]).enumerated().map { i, v in
                pow(min(1, 0.04 + 0.96 * v * [1.03, 0.98, 0.88][i]), 1.961 / 2.4)
            }
        }
        let src = sources.appendingPathComponent("Apple Log Parity.cube")
        try cube.text().write(to: src, atomically: true, encoding: .utf8)
        let library = LookLibrary(root: base.appendingPathComponent("looks"))
        library.importFiles([src])
        let look = ResolvedLook.resolve(.user(try XCTUnwrap(library.looks.first).id), library: library)
        guard case .user(_, let derived) = look.source else { return XCTFail("\(look)") }

        // 64x4 (aligned rows: the zero-copy texture path), a sweep of luma and chroma.
        let w = 64, h = 4, n = w * h
        let y = (0 ..< n).map { UInt16(256 + ($0 * 37) % 3504) }
        let cb = (0 ..< n).map { UInt16(1400 + ($0 * 53) % 1300) }
        let cr = (0 ..< n).map { UInt16(1400 + ($0 * 71) % 1300) }
        var input = Data(capacity: n * 6)
        for v in y + cb + cr { withUnsafeBytes(of: v.littleEndian) { input.append(contentsOf: $0) } }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-hide_banner", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "yuv444p12le",
                       "-s", "\(w)x\(h)", "-i", "pipe:0",
                       "-vf", LiveFrameSource.filterChain(rotation: 0, width: w, height: h, look: look),
                       "-f", "rawvideo", "-pix_fmt", "bgra", "pipe:1"]
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = stderr
        try p.run()
        stdin.fileHandleForWriting.write(input)
        try stdin.fileHandleForWriting.close()
        let cpu = [UInt8](stdout.fileHandleForReading.readDataToEndOfFile())
        p.waitUntilExit()
        let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(p.terminationStatus, 0, err)
        XCTAssertEqual(cpu.count, n * 4, err)

        let r = try MetalFrameRenderer(sourceWidth: w, sourceHeight: h, outWidth: w, outHeight: h, rotation: 0,
                                       table: try LookTableCache.table(for: derived), analytic: false)
        let slot = try r.makeSlot()
        input.withUnsafeBytes { memcpy(slot.bytes, $0.baseAddress!, n * 6) }
        let gpu = [UInt8](BGRA.read(try r.render(slot).wait()))

        var maxDiff = 0
        for i in 0 ..< n * 4 where i % 4 != 3 { maxDiff = max(maxDiff, abs(Int(cpu[i]) - Int(gpu[i]))) }
        XCTAssertLessThanOrEqual(maxDiff, 1, "ffmpeg and Metal disagree through the same derived cube")
        // And the look really is applied: it differs from the standard look on the same frame.
        let standard = try MetalFrameRenderer(sourceWidth: w, sourceHeight: h, outWidth: w, outHeight: h, rotation: 0,
                                              lutURL: try XCTUnwrap(ColourLUT.standardURL()))
        let s2 = try standard.makeSlot()
        input.withUnsafeBytes { memcpy(s2.bytes, $0.baseAddress!, n * 6) }
        XCTAssertNotEqual([UInt8](BGRA.read(try standard.render(s2).wait())), gpu)
    }
}

/// The renderer's live swap: a new table takes effect on the next frame, without a new renderer.
final class MetalLookSwapTests: XCTestCase {
    func testSetLookSwapsTheTableBetweenFrames() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        let identity = CubeFile.make(size: 2) { r, g, b in [r, g, b] }
        let inverted = CubeFile.make(size: 3) { r, g, b in [1 - r, 1 - g, 1 - b] }
        let r = try MetalFrameRenderer(sourceWidth: 4, sourceHeight: 2, outWidth: 4, outHeight: 2, rotation: 0,
                                       table: identity, analytic: false)
        func frame() throws -> [UInt8] {
            let slot = try r.makeSlot()
            let words = slot.bytes.bindMemory(to: UInt16.self, capacity: 24)
            // Video black in every pixel.
            for i in 0 ..< 24 { words[i] = UInt16(i < 8 ? 256 : 2048).littleEndian }
            return [UInt8](BGRA.read(try r.render(slot).wait()))
        }
        XCTAssertEqual(Array(try frame()[0 ..< 3]), [0, 0, 0])
        try r.setLook(table: inverted, analytic: false)
        XCTAssertEqual(Array(try frame()[0 ..< 3]), [255, 255, 255])
        try r.setLook(table: identity, analytic: false)
        XCTAssertEqual(Array(try frame()[0 ..< 3]), [0, 0, 0])
    }

    func testSwitchingToALookDisablesTheAnalyticBranchAndBackRestoresIt() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        let identity = CubeFile.make(size: 2) { r, g, b in [r, g, b] }
        let r = try MetalFrameRenderer(sourceWidth: 2, sourceHeight: 2, outWidth: 2, outHeight: 2, rotation: 0,
                                       table: identity, analytic: true, recovery: 0.5)
        XCTAssertEqual(r.recovery, 0.5, accuracy: 1e-6)
        try r.setLook(table: identity, analytic: false)
        XCTAssertEqual(r.recovery, 0)
        try r.setLook(table: identity, analytic: true)
        XCTAssertEqual(r.recovery, 0.5, accuracy: 1e-6)
    }
}
