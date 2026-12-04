import Foundation
import Testing
@testable import MCRAWCore

/// Send to Resolve is not MLV-only any more. These pin the two things that are easy to regress: a movie
/// travels as its own file (no mount, no audio sidecar), and a 1-based MCRAW bake reports its first index
/// so the timeline does not start on a missing frame.
@Suite("Resolve send")
struct ResolveSendTests {
    private func movie(id: Int64 = 7, frames: Int = 310) -> Clip {
        var c = Clip(path: "/x/A.mov", volume: "V", fileSize: 1, mtime: 0, shotAt: nil,
                     containerVersion: 0, numFrames: frames, durationS: nil, fps: 24.003, width: 3840,
                     height: 2160, iso: nil, lensMM: nil, aperture: nil, exposureNs: nil,
                     focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil, deviceModel: nil,
                     cameraId: nil, appVersion: nil, captureMode: nil, hasAudio: true, audioRate: nil,
                     audioChannels: nil, hasGyro: false, hasAccel: false, gpsLat: nil, gpsLon: nil,
                     gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
        c.id = id
        c.kind = .movie
        return c
    }

    @Test func movieTravelsAsItsOwnFile() throws {
        let clip = movie()
        let m = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false, rotations: [clip.id: 90])
        #expect(m.items.count == 1)
        #expect(m.items[0].path == "/x/A.mov")
        #expect(m.items[0].pattern == nil)
        #expect(m.items[0].audio == nil)
        #expect(m.items[0].start == 0)
        #expect(m.items[0].end == 309)
        #expect(m.items[0].rotation == 90)
        #expect(m.items[0].zoomX == 1)
        #expect(m.items[0].zoomY == 1)
        #expect(m.width == 3840)
        #expect(m.height == 2160)
    }

    @Test func sequenceReportsItsFirstFrame() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in [1, 2, 3] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(String(format: "B_%06d.dng", i)).path,
                                           contents: Data([0]))
        }
        let seq = try #require(MLVMounts.sequence(root: dir.path, stem: "B"))
        #expect(seq.firstIndex == 1)
        #expect(seq.pattern.hasSuffix("B_%06d.dng"))
    }

    @Test func mlvWithoutMountFailsLoudly() {
        var clip = movie(id: 9, frames: 10)
        clip.kind = .mlv
        clip.path = "/x/M01.MLV"
        #expect(throws: ResolveSend.Err.self) {
            _ = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false)
        }
    }
}
