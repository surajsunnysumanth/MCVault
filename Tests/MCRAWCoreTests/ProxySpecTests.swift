import XCTest
@testable import MCRAWCore

/// The proxy rules that were measured rather than chosen. Each test names the experiment it encodes, so
/// a future change to one of them has to answer the evidence first (docs/PROXY-FINDINGS.md).
final class ProxySpecTests: XCTestCase {

    // MARK: naming

    func testPublishNameIsTheStemWithMov() {
        // Resolve matched 3 of 3 clips against a directory of files named this way.
        XCTAssertEqual(ProxySpec.publishName(stem: "261127_070050_VIDEO_117mm"),
                       "261127_070050_VIDEO_117mm.mov")
    }

    func testPublishNameKeepsADottedStemIntact() {
        // The sequence's frames are `<stem>_000000.dng`; deleting only the extension must not eat a dot
        // inside the stem, or the name stops matching the clip Resolve imported.
        let stem = (("/x/261127_070050_VIDEO_117mm.mcraw") as NSString).deletingPathExtension
        XCTAssertEqual(ProxySpec.publishName(stem: (stem as NSString).lastPathComponent),
                       "261127_070050_VIDEO_117mm.mov")
    }

    // MARK: store layout

    func testStoreIsKeyedByFingerprintNotClipId() {
        // Two copies of one recording share a fingerprint. Keying by clip id would encode the bytes
        // twice and lose the proxy when the catalogue is rebuilt.
        let root = URL(fileURLWithPath: "/tmp/proxies")
        XCTAssertEqual(ProxySpec.storeDirectory(root: root, fingerprint: "abc123").path,
                       "/tmp/proxies/abc123")
    }

    // MARK: rotation — the mapping must match LivePreview, or the proxy and the app disagree

    func testRotationFilterMatchesTheAppChain() {
        XCTAssertEqual(ProxySpec.rotationFilter(0), "")
        XCTAssertEqual(ProxySpec.rotationFilter(90), "transpose=1")     // clockwise
        XCTAssertEqual(ProxySpec.rotationFilter(180), "hflip,vflip")
        XCTAssertEqual(ProxySpec.rotationFilter(270), "transpose=2")
    }

    func testRotationFilterToleratesNegativeAndOverRotatedAngles() {
        XCTAssertEqual(ProxySpec.rotationFilter(-90), "transpose=2")
        XCTAssertEqual(ProxySpec.rotationFilter(450), "transpose=1")
        XCTAssertEqual(ProxySpec.rotationFilter(360), "")
    }

    func testUnknownAngleDoesNotInventARotation() {
        // A corrupt or absent override must leave the picture alone rather than guess a quarter turn.
        XCTAssertEqual(ProxySpec.rotationFilter(45), "")
        XCTAssertEqual(ProxySpec.rotationFilter(1), "")
    }

    // MARK: bake chain

    func testBakeChainMatchesTheAppOrderExactly() {
        // rotate → range to full RGB → the cube → back to video-range Rec.709. Mirroring LivePreview is
        // what keeps the proxy and the window in agreement (measured: 0.4 luma apart on the same frame).
        let look = URL(fileURLWithPath: "/tmp/standard-v3.cube")
        XCTAssertEqual(ProxySpec.bakeFilter(rotation: 90, lookURL: look), [
            "transpose=1",
            "scale=in_color_matrix=bt2020nc:in_range=tv:out_range=pc:flags=area",
            "format=rgb48le",
            "lut3d='/tmp/standard-v3.cube'",
            "scale=out_range=tv:out_color_matrix=bt709",
            "format=yuv422p10le",
        ].joined(separator: ","))
    }

    func testVideoRangeCubeIsResampledOntoTheDomainLut3dIsHanded() {
        // Measured: declaring the range in the filter chain did nothing — swscale normalised it away and
        // `--look-range video` baked byte-identical pixels to `full`. So a Resolve cube is re-sampled at
        // legalBlack + (legalWhite − legalBlack)·x and baked full range.
        XCTAssertFalse(ProxySpec.bakeFilter(rotation: 0, lookURL: URL(fileURLWithPath: "/tmp/x.cube"))
            .contains("out_range=tv:flags=area"))

        // An identity cube re-sampled video→full is still identity *as a function*: row (r,g,b) must
        // come back at black + span·(r,g,b)/n on each axis.
        let identity = identityCube(size: 5)
        let mapped = ProxySpec.resample(cube: identity, range: .video)
        XCTAssertNotNil(mapped)
        let rows = (mapped ?? "").split(separator: "\n").filter { $0.first.map { "0123456789".contains($0) } ?? false }
        XCTAssertEqual(rows.count, 125)
        let span = ProxySpec.legalWhite - ProxySpec.legalBlack
        for (k, row) in rows.enumerated() {
            let c = row.split(separator: " ").compactMap { Double($0) }
            XCTAssertEqual(c.count, 3)
            let r = Double(k % 5) / 4, g = Double((k / 5) % 5) / 4, b = Double(k / 25) / 4
            XCTAssertEqual(c[0], ProxySpec.legalBlack + span * r, accuracy: 1e-4)
            XCTAssertEqual(c[1], ProxySpec.legalBlack + span * g, accuracy: 1e-4)
            XCTAssertEqual(c[2], ProxySpec.legalBlack + span * b, accuracy: 1e-4)
        }
        XCTAssertEqual(ProxySpec.resample(cube: identity, range: .full), identity)
    }

    func testResampledCubeMovesTheBlackPointToZero() {
        // A cube that is identity in code values: legal black (16/255) must be the value at 0 after the
        // crossing, and legal white (235/255) at 1 — i.e. the table's ends are re-anchored.
        let mapped = ProxySpec.resample(cube: identityCube(size: 5), range: .video) ?? ""
        let rows = mapped.split(separator: "\n").filter { $0.first.map { "0123456789".contains($0) } ?? false }
        let first = rows.first!.split(separator: " ").compactMap { Double($0) }
        let last = rows.last!.split(separator: " ").compactMap { Double($0) }
        XCTAssertEqual(first[0], ProxySpec.legalBlack, accuracy: 1e-4)
        XCTAssertEqual(last[2], ProxySpec.legalWhite, accuracy: 1e-4)
    }

    private func identityCube(size: Int) -> String {
        var text = "TITLE \"identity\"\nLUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        let n = Double(size - 1)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    text += String(format: "%.6f %.6f %.6f\n", Double(r) / n, Double(g) / n, Double(b) / n)
                }
            }
        }
        return text
    }

    func testBakeChainWithoutRotationOrLookStillFormats() {
        XCTAssertEqual(ProxySpec.bakeFilter(rotation: 0, lookURL: nil), "format=yuv422p10le")
    }

    func testColourTagsSayRec709() {
        // The engine's proxy arrives BT.2020 with an unknown transfer, which Resolve reads as something
        // else; the bake is Rec.709, so it has to say so.
        XCTAssertEqual(ProxySpec.colourTags,
                       ["-color_primaries", "bt709", "-color_trc", "bt709",
                        "-colorspace", "bt709", "-color_range", "tv"])
    }

    // MARK: identity

    private func claim(_ json: String) -> ProxySpec.SourceClaim? {
        ProxySpec.SourceClaim.parse(Data(json.utf8))
    }

    func testSidecarClaimParsesTheIdentityFields() {
        let c = claim("""
        {"source_file_basename":"261127_070050_VIDEO_117mm.mcraw","source_file_bytes":832347653,
         "frame_count":185,"output_stem":"x","color_primaries":"bt2020"}
        """)
        XCTAssertEqual(c, ProxySpec.SourceClaim(basename: "261127_070050_VIDEO_117mm.mcraw",
                                                bytes: 832_347_653, frames: 185))
    }

    func testClaimRejectsMissingFields() {
        XCTAssertNil(claim("{\"frame_count\":185}"))
        XCTAssertNil(ProxySpec.SourceClaim.parse(Data("not json".utf8)))
    }

    func testClaimMatchesOnlyTheSameClip() {
        let c = ProxySpec.SourceClaim(basename: "a.mcraw", bytes: 10, frames: 5)
        XCTAssertTrue(c.matches(clipPath: "/Volumes/V/a.mcraw", fileSize: 10, frameCount: 5))
        // Same stem elsewhere on disk is a different clip only if the bytes or frames differ.
        XCTAssertFalse(c.matches(clipPath: "/Volumes/W/a.mcraw", fileSize: 11, frameCount: 5))
        XCTAssertFalse(c.matches(clipPath: "/Volumes/V/a.mcraw", fileSize: 10, frameCount: 6))
        XCTAssertFalse(c.matches(clipPath: "/Volumes/V/b.mcraw", fileSize: 10, frameCount: 5))
    }
}
