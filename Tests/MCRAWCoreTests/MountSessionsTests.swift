import XCTest
@testable import MCRAWCore

final class MountSessionsTests: XCTestCase {
    let root = URL(fileURLWithPath: "/Users/test/mcraw4vulkan")

    private func manifest(useCurrent: Bool, items: [[String: Any]]) -> Data {
        let m: [String: Any] = ["project": "Planned", "timeline": "Selects", "width": 4096, "height": 3072,
                                "fps": "24", "audioRate": 48000, "useCurrentProject": useCurrent, "items": items]
        return try! JSONSerialization.data(withJSONObject: m)
    }

    private func item(_ name: String, route: String = "dngSequence", pattern: String?, source: String? = nil)
        -> [String: Any] {
        var i: [String: Any] = ["name": name, "route": route, "start": 0, "end": 9, "zoomX": 1, "zoomY": 1,
                                "fps": "24", "rotation": 0]
        if let pattern { i["pattern"] = pattern }
        if route != "dngSequence" { i["path"] = "/Volumes/X/\(name).mov" }
        if let source { i["source"] = source }
        return i
    }

    func testReadsMembersProjectAndTimeline() throws {
        let data = manifest(useCurrent: true, items: [
            item("A", pattern: "\(root.path)/A__0123456789/A_%06d.dng", source: "/Volumes/V/A.mcraw"),
            item("M04-0029", pattern: "/Users/test/MLV Mounts/MCVault/100CANON/M04-0029/M04-0029_%06d.dng"),
            item("Film", route: "movie", pattern: nil),
            item("A", pattern: "\(root.path)/A__0123456789/A_%06d.dng"),
        ])
        let result = try JSONSerialization.data(withJSONObject: ["ok": true, "project": "Grade", "timeline": "T1"])
        let s = try XCTUnwrap(MountSessions.session(stamp: "2026-12-29T08-01-01Z", manifest: data, result: result,
                                                    mountRoot: root))
        XCTAssertEqual(s.project, "Grade")
        XCTAssertEqual(s.timeline, "T1")
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.members.map(\.name), ["A", "M04-0029"], "movies are not mounts; repeats count once")
        XCTAssertEqual(s.members[0], .init(name: "A", kind: .mcraw, source: "/Volumes/V/A.mcraw",
                                           mountFolder: "A__0123456789"))
        XCTAssertEqual(s.members[1].kind, .mlv)
        XCTAssertNotNil(s.date)
    }

    func testUnfinishedSendIntoOpenProjectHasNoProject() throws {
        let data = manifest(useCurrent: true, items: [item("A", pattern: "\(root.path)/A__01/A_%06d.dng")])
        let s = try XCTUnwrap(MountSessions.session(stamp: "s", manifest: data, result: nil, mountRoot: root))
        XCTAssertNil(s.project)
        XCTAssertFalse(s.finished)
        XCTAssertEqual(s.timeline, "Selects")

        let newProject = manifest(useCurrent: false, items: [item("A", pattern: "\(root.path)/A__01/A_%06d.dng")])
        XCTAssertEqual(MountSessions.session(stamp: "s", manifest: newProject, result: nil, mountRoot: root)?.project,
                       "Planned")
    }

    func testSendWithoutMountsIsNotASession() {
        let data = manifest(useCurrent: true, items: [item("Film", route: "movie", pattern: nil)])
        XCTAssertNil(MountSessions.session(stamp: "s", manifest: data, result: nil, mountRoot: root))
    }

    func testProjectsGroupNewestFirstUnknownLast() {
        func s(_ id: String, _ p: String?) -> MountSessions.Session {
            .init(id: id, date: nil, project: p, timeline: id, finished: p != nil,
                  members: [.init(name: id, kind: .mcraw, source: nil, mountFolder: id + "__1")])
        }
        let projects = MountSessions.projects([s("1", "Old"), s("4", nil), s("3", "New"), s("2", "Old")])
        XCTAssertEqual(projects.map(\.name), ["New", "Old", nil])
        XCTAssertEqual(projects[1].sessions.map(\.id), ["2", "1"])
        XCTAssertEqual(projects[1].members.count, 2)
    }

    func testMatchPrefersRecordedSourceThenLiveMountThenAnAttachedCopy() {
        let copies: [MountSessions.Candidate] = [
            .init(id: 1, path: "/Volumes/Backup/A.mcraw", kind: .mcraw),
            .init(id: 2, path: "/Volumes/Main/A.mcraw", kind: .mcraw),
            .init(id: 3, path: "/Volumes/Gone/B.mcraw", kind: .mcraw),
            .init(id: 4, path: "/Volumes/Main/C.mcraw", kind: .mcraw),
        ]
        let onDisk: Set<String> = ["/Volumes/Backup/A.mcraw", "/Volumes/Main/A.mcraw", "/Volumes/Main/C.mcraw"]
        let members: [MountSessions.Member] = [
            .init(name: "A", kind: .mcraw, source: "/Volumes/Main/A.mcraw", mountFolder: "A__1"),
            .init(name: "B", kind: .mcraw, source: nil, mountFolder: "B__1"),
            .init(name: "C", kind: .mcraw, source: nil, mountFolder: "C__1"),
        ]
        let m = MountSessions.match(members, candidates: copies, exists: onDisk.contains)
        XCTAssertEqual(m.ids, [2, 4])
        XCTAssertEqual(m.missing, ["B"], "a clip whose only copy is not attached cannot be mounted")

        let old = [MountSessions.Member(name: "A", kind: .mcraw, source: nil, mountFolder: "A__9")]
        XCTAssertEqual(MountSessions.match(old, candidates: copies, exists: onDisk.contains,
                                           mountedPaths: ["A__9": "/Volumes/Main/A.mcraw"]).ids, [2])
    }

    func testLiveCountUsesExactFolderAndMLVStems() {
        let members: [MountSessions.Member] = [
            .init(name: "A", kind: .mcraw, source: nil, mountFolder: "A__1"),
            .init(name: "A2", kind: .mcraw, source: nil, mountFolder: "A2__1"),
            .init(name: "M04-0029", kind: .mlv, source: nil, mountFolder: nil),
        ]
        XCTAssertEqual(MountSessions.liveCount(members, liveFolders: ["A__1", "A2__2"], liveMLVStems: ["m04-0029"]), 2)
    }

    func testLoadReadsRecordFolders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sends-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        for stamp in ["2026-12-01T10-00-00Z", "2026-12-02T10-00-00Z"] {
            let d = dir.appendingPathComponent(stamp)
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let pattern = MountRegistry.root().path + "/A__1/A_%06d.dng"
            try manifest(useCurrent: true, items: [item("A", pattern: pattern)])
                .write(to: d.appendingPathComponent("manifest.json"))
        }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("empty"), withIntermediateDirectories: true)
        XCTAssertEqual(MountSessions.load(root: dir).map(\.id), ["2026-12-02T10-00-00Z", "2026-12-01T10-00-00Z"])
        XCTAssertEqual(MountSessions.folders(sentFrom: MountRegistry.root(), records: dir), ["A__1"])
        XCTAssertEqual(MountSessions.folders(sentFrom: URL(fileURLWithPath: "/elsewhere"), records: dir), [])
        // A send from before the drive moved is still a RAW one.
        let before = manifest(useCurrent: false, items: [item("A", pattern: MountRegistry.engineRoot.path + "/A__1/A_%06d.dng")])
        let session = MountSessions.session(stamp: "s", manifest: before, result: nil, mountRoot: URL(fileURLWithPath: "/new"))
        XCTAssertEqual(session?.members.map(\.mountFolder), ["A__1"])
    }

    func testManifestCarriesSource() throws {
        var item = ResolveSend.Item(name: "A", route: .dngSequence, pattern: "/p/A_%06d.dng", path: nil, start: 0,
                                    end: 1, audio: nil, zoomX: 1, zoomY: 1, fps: "24", rotation: 0)
        item.source = "/Volumes/V/A.mcraw"
        let back = try JSONDecoder().decode(ResolveSend.Item.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back.source, "/Volumes/V/A.mcraw")
    }
}
