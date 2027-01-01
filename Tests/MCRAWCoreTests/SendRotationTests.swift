import Foundation
import Testing
@testable import MCRAWCore

@Suite struct SendRotationTests {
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

    @Test func aMoviesOwnTurnGoesAlong() throws {
        let log = Self.clip("/x/20260627_192756_1x_awg3_logC3.mov", .movie)
        // The file's own turn goes along, so the script can tell what Resolve has done already.
        var facts = DirectLog.Facts(codec: nil, width: 3840, height: 2160, fps: 24, frames: 48, durationS: 2, audioRate: nil,
                                    audioChannels: nil, taggedSpace: nil, taggedTransfer: nil, rotation: 270)
        func item() throws -> ResolveSend.Item? {
            try ResolveSend.manifest(for: [log], project: "P", timeline: "T", bin: nil, useCurrentProject: true, rotations: [9: 270],
                                     facts: { _ in facts }, rawMountPoints: { [] }).items.first
        }
        let turned = try #require(try item())
        #expect(turned.fileRotation == 270 && turned.fileWidth == 3840 && turned.fileHeight == 2160)
        facts.rotation = 0
        #expect(try item()?.fileRotation == nil)
    }
}
