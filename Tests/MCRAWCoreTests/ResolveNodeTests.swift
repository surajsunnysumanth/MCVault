import Foundation
import simd
import Testing
@testable import MCRAWCore

/// MCVault's sliders in Resolve (`Resources/resolve/MCVault v1.dctl`) do what Develop does. The file is C, so it is
/// compiled here with Resolve's few names stood in for, and run on the same pixels as `GradePipeline`.
@Suite struct ResolveNodeTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/resolve/MCVault v1.dctl")

    static let controls = """
    static int footage, output, rolloff;
    static float kelvin, tint, stops, contrast_, highlights_, shadows_, whites_, blacks_, saturation_, vibrance_, shotKelvin, shotTint;
    """

    static let harness = """
    #include <math.h>
    #include <stdio.h>
    typedef struct { float x, y; } float2; typedef struct { float x, y, z; } float3;
    static float2 make_float2(float a, float b) { return (float2){a, b}; }
    static float3 make_float3(float a, float b, float c) { return (float3){a, b, c}; }
    #define __DEVICE__ static
    #define __CONSTANT__ static const
    #define _powf powf
    #define _sqrtf sqrtf
    #define _log10f log10f
    #define _log2f log2f
    #define _fminf fminf
    #define _fmaxf fmaxf
    #define DEFINE_UI_PARAMS(...)
    enum { REC709, DI, LOGC3, LOGC4, APPLE, VLOG, SAMSUNG, SLOG3, SLOG3C }; enum { OUT_SAME, OUT_DI, OUT_709 };
    #include "node.dctl"
    int main(void) {
        float r, g, b;
        while (scanf("%d %d %d %f %f %f %f %f %f %f %f %f %f %f %f %f %f %f", &footage, &output, &rolloff, &kelvin, &tint, &stops,
                     &contrast_, &highlights_, &shadows_, &whites_, &blacks_, &saturation_, &vibrance_, &shotKelvin, &shotTint,
                     &r, &g, &b) == 18) {
            float3 o = transform(1, 1, 0, 0, r, g, b);
            printf("%.8f %.8f %.8f\\n", o.x, o.y, o.z);
        }
    }
    """

    /// One grade on one pixel, as the node gets it.
    struct Sample { var node: ResolveSend.Node; var pixel: SIMD3<Double> }

    static func run(_ samples: [Sample]) throws -> [SIMD3<Double>] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-node-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Resolve hands the controls to transform() alone, so they are declared right before it: a helper that reads one
        // must not build here either, as it does not on a graphics card.
        let source = try String(contentsOf: file, encoding: .utf8)
        try #require(source.components(separatedBy: "__DEVICE__ float3 transform(").count == 2)
        try source.replacingOccurrences(of: "__DEVICE__ float3 transform(", with: controls + "\n__DEVICE__ float3 transform(")
            .write(to: dir.appendingPathComponent("node.dctl"), atomically: true, encoding: .utf8)
        try harness.write(to: dir.appendingPathComponent("main.c"), atomically: true, encoding: .utf8)
        func shell(_ command: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", command]
            p.currentDirectoryURL = dir
            try p.run()
            p.waitUntilExit()
            try #require(p.terminationStatus == 0)
        }
        let lines = samples.map { s -> String in
            let n = s.node
            let sliders = [n.temperature ?? 6500, n.tint ?? 0, n.exposure, n.contrast, n.highlights, n.shadows, n.whites, n.blacks,
                           n.saturation, n.vibrance, n.shotTemperature ?? 6500, n.shotTint ?? 0, s.pixel.x, s.pixel.y, s.pixel.z]
            return "\(n.footage.rawValue) \(n.output.rawValue) \(n.rolloff ? 1 : 0) " + sliders.map { "\($0)" }.joined(separator: " ")
        }
        try lines.joined(separator: "\n").write(to: dir.appendingPathComponent("in"), atomically: true, encoding: .utf8)
        try shell("cc -O1 -w -o node main.c -lm && ./node < in > out")
        return try String(contentsOf: dir.appendingPathComponent("out"), encoding: .utf8).split(separator: "\n").map {
            let v = $0.split(separator: " ").compactMap { Double($0) }
            return SIMD3(v[0], v[1], v[2])
        }
    }

    static let profiles: [DirectLogCST.Profile] = [.arriLogC3, .arriLogC4, .appleLog, .panasonicVLog, .samsungLog, .sonySLog3, .sonySLog3Cine]

    static func clip(_ path: String, _ kind: MediaKind) -> Clip {
        var c = Clip(path: path, volume: "V", fileSize: 1, mtime: 0, shotAt: nil, containerVersion: 0,
                     numFrames: 48, durationS: 2, fps: 24, width: 3840, height: 2160, iso: nil, lensMM: nil,
                     aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil,
                     deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil, hasAudio: false,
                     audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false, gpsLat: nil, gpsLon: nil,
                     gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
        c.id = 9
        c.kind = kind
        return c
    }

    @Test(arguments: Grade.Base.allCases) func theFinishedPictureIsDevelops(base: Grade.Base) throws {
        var dice = Dice(seed: 7)
        var samples: [Sample] = [], truth: [SIMD3<Double>] = []
        for i in 0 ..< 3000 {
            let profile = Self.profiles[i % Self.profiles.count]
            var g = Grade()
            g.base = base
            // The standard look leaves clipped areas to the clip's own sensor data, which a node does not have.
            g.neutraliseClipped = base == .raw ? 1 : 0
            if dice.coin { g.temperature = dice.in(2600 ... 11000); g.tint = dice.in(-60 ... 60) }
            if dice.coin { g.exposure = dice.in(-3 ... 3) }
            if dice.coin { g.contrast = dice.in(-100 ... 100); g.highlights = dice.in(-100 ... 100); g.shadows = dice.in(-100 ... 100) }
            if dice.coin { g.whites = dice.in(-100 ... 100); g.blacks = dice.in(-100 ... 100) }
            if dice.coin { g.saturation = dice.in(-100 ... 100); g.vibrance = dice.in(-100 ... 100) }
            let pixel = SIMD3(dice.in(0.05 ... 0.95), dice.in(0.05 ... 0.95), dice.in(0.05 ... 0.95))
            var node = ResolveSend.Node(footage: .init(profile), output: .rec709)
            node.set(g, asShot: nil)
            samples.append(Sample(node: node, pixel: pixel))
            let lin = GradePipeline(grade: g, colour: nil, input: profile).evaluate(linear: profile.sceneLinear(pixel))
            // The app encodes for a Mac's gamma, the node for a timeline's 2.4: the same light on the screen.
            let shown = StandardLook.display(linear: [lin.x, lin.y, lin.z]).map { pow($0, StandardLook.appleGamma / StandardLook.displayGamma) }
            truth.append(SIMD3(shown[0], shown[1], shown[2]))
        }
        let got = try Self.run(samples)
        #expect(got.count == truth.count)
        let off = zip(got, truth).map { simd_reduce_max(simd_abs($0 - simd_clamp($1, SIMD3(repeating: 0), SIMD3(repeating: 1)))) }.sorted()
        #expect(off[off.count * 99 / 100] < 0.0005, "99% within \(off[off.count * 99 / 100])")
        #expect(off.last! < 0.004, "worst \(off.last!)")
    }

    @Test func nothingSetIsNothingChangedAndFlatComesBack() throws {
        var dice = Dice(seed: 3)
        let pixels = (0 ..< 200).map { _ in SIMD3(dice.in(0.05 ... 0.9), dice.in(0.05 ... 0.9), dice.in(0.05 ... 0.9)) }
        let still = try Self.run(pixels.map { Sample(node: .init(footage: .logC3, output: .sameAsFootage), pixel: $0) })
        #expect(zip(still, pixels).allSatisfy { simd_distance($0, $1) < 1e-6 })
        // To DaVinci Intermediate and, as its own footage, to the same finished picture.
        for footage in [ResolveSend.Node.Footage.logC3, .sLog3, .appleLog] {
            let flat = try Self.run(pixels.map { Sample(node: .init(footage: footage, output: .davinciIntermediate), pixel: $0) })
            let back = try Self.run(flat.map { Sample(node: .init(footage: .davinciIntermediate, output: .rec709), pixel: $0) })
            let direct = try Self.run(pixels.map { Sample(node: .init(footage: footage, output: .rec709), pixel: $0) })
            #expect(zip(back, direct).allSatisfy { simd_distance($0, $1) < 0.003 })
        }
    }

    @Test func whichClipsGetANode() throws {
        var g = Grade()
        let raw = Self.clip("/x/A.mcraw", .mcraw)
        #expect(ResolveSend.Node(for: raw, grade: nil, asShot: nil, output: nil) == nil, "DNG frames are finished as they are")
        #expect(ResolveSend.Node(for: raw, grade: g, asShot: nil, output: nil) == nil)
        #expect(ResolveSend.Node(for: raw, grade: nil, asShot: nil, output: .davinciIntermediate)?.output == .davinciIntermediate)
        g.contrast = 12; g.temperature = 4200
        let shot = CameraColour.White(xy: SIMD2(0.3457, 0.3585), temperature: 4800, tint: 3, cameraToBT2020: matrix_identity_double3x3)
        let node = try #require(ResolveSend.Node(for: raw, grade: g, asShot: shot, output: nil))
        #expect(node.footage == .rec709 && node.output == .sameAsFootage && node.contrast == 12)
        #expect(node.temperature == 4200 && node.tint == 3 && node.shotTemperature == 4800 && node.shotTint == 3)
        var phone = Self.clip("/x/a.mp4", .movie)
        phone.origin = .stockCamera
        #expect(ResolveSend.Node(for: phone, grade: g, asShot: nil, output: .davinciIntermediate) == nil,
                "a phone movie goes as it is")
        #expect(ResolveSend.Node(for: Self.clip("/x/a.jpg", .still), grade: nil, asShot: nil, output: .davinciIntermediate) == nil)
        let log = Self.clip("/x/20260627_192756_1x_awg3_logC3.mov", .movie)
        let plain = try #require(ResolveSend.Node(for: log, grade: nil, asShot: nil, output: nil), "a log clip needs one to look finished")
        #expect(plain.footage == .logC3 && plain.output == .rec709 && !plain.rolloff && plain.temperature == nil)
        #expect(ResolveSend.Node(for: log, grade: g, asShot: nil, output: nil)?.rolloff == true)
        #expect(ResolveSend.Node(for: log, grade: g, asShot: nil, output: .davinciIntermediate)?.rolloff == false)

        // The file's own turn goes along, so the script can tell what Resolve has done already.
        var facts = DirectLog.Facts(codec: nil, width: 3840, height: 2160, fps: 24, frames: 48, durationS: 2, audioRate: nil,
                                    audioChannels: nil, taggedSpace: nil, taggedTransfer: nil, rotation: 270)
        func item() throws -> ResolveSend.Item? {
            try ResolveSend.manifest(for: [log], project: "P", timeline: "T", bin: nil, useCurrentProject: true, rotations: [9: 270],
                                     nodes: [9: plain], facts: { _ in facts }, rawMountPoints: { [] }).items.first
        }
        let turned = try #require(try item())
        #expect(turned.node == plain && turned.fileRotation == 270 && turned.fileWidth == 3840 && turned.fileHeight == 2160)
        let json = String(decoding: try JSONEncoder().encode(turned), as: UTF8.self)
        #expect(json.contains(#""footage":2"#) && json.contains(#""output":2"#), "numbered as in the file's menus")
        facts.rotation = 0
        #expect(try item()?.fileRotation == nil)

        g = Grade(); g.clarity = 20
        #expect(ResolveSend.Node(for: raw, grade: g, asShot: nil, output: nil) == nil, "Clarity alone has nothing to go with")
        #expect(ResolveSend.Develop.stays(g, node: true) == "clarity")
    }
}

/// The same numbers every run.
struct Dice {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 33) / Double(1 << 31)
    }
    mutating func `in`(_ r: ClosedRange<Double>) -> Double { r.lowerBound + next() * (r.upperBound - r.lowerBound) }
    var coin: Bool { mutating get { next() < 0.5 } }
}
