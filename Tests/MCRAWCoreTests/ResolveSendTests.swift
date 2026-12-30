import Foundation
import Testing
@testable import MCRAWCore

/// Send to Resolve is not MLV-only any more. These pin what is easy to regress: a movie travels as its own
/// file (no mount, no audio sidecar), a 1-based MCRAW bake reports its first index so the timeline does not
/// start on a missing frame, and every item names its route — a stock photo as a still, never a DNG sequence.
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

    @Test func timelineRunsInShootingOrderNotSelectionOrder() throws {
        func shot(_ name: String, at: Double?, mtime: Double = 0, id: Int64) -> Clip {
            var c = movie(id: id)
            c.path = "/x/\(name).mov"
            c.shotAt = at
            c.mtime = mtime
            return c
        }
        // Selected newest first, as the browser lists them; one clip has only a file date.
        let picked = [shot("C", at: 300, id: 3), shot("B2", at: 200, id: 5), shot("B10", at: 200, id: 4),
                      shot("NoTime", at: nil, mtime: 250, id: 6), shot("A", at: 100, id: 1)]
        let m = try ResolveSend.manifest(for: picked, project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false, rotations: [:])
        #expect(m.items.map(\.name) == ["A", "B2", "B10", "NoTime", "C"])
    }

    @Test func reviewTravelsInResolvesTerms() throws {
        var pick = movie(id: 1)
        pick.flag = 1; pick.rating = 4; pick.label = "red"
        pick.tags = "night, b-roll,, Night "; pick.notes = "  Best take\n"
        var reject = movie(id: 2)
        reject.path = "/x/B.mov"; reject.flag = -1; reject.rating = 1
        var plain = movie(id: 3)
        plain.path = "/x/C.mov"; plain.tags = " , "; plain.notes = " "
        let m = try ResolveSend.manifest(for: [pick, reject, plain], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false, rotations: [:])
        let first = try #require(m.items[0].review)
        #expect(first.flag == "Green")
        #expect(first.color == "Pink", "Resolve has no red clip colour")
        #expect(first.keywords == ["night", "b-roll", "4 stars"])
        #expect(first.comments == "Best take")
        #expect(m.items[1].review?.flag == "Red")
        #expect(m.items[1].review?.keywords == ["1 star"])
        #expect(m.items[2].review == nil, "nothing decided, nothing sent")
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
        #expect(m.items[0].route == .movie, "DirectLog stays a movie")
    }

    // MARK: stock media and routes

    /// A scratch folder for files the still route checks exist. Synthetic names only.
    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-send-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func stockStill(_ path: String, id: Int64 = 21, w: Int = 4000, h: Int = 3000) -> Clip {
        var c = movie(id: id, frames: 1)
        c.path = path
        c.kind = .still
        c.origin = .stockCamera
        c.fps = nil
        c.width = w
        c.height = h
        c.hasAudio = false
        return c
    }

    private func stockMovie(id: Int64 = 22, frames: Int = 300, fps: Double = 30) -> Clip {
        var c = movie(id: id, frames: frames)
        c.path = "/x/Stock/20260314/20260314_101500.mp4"
        c.origin = .stockCamera
        c.fps = fps
        c.width = 1920
        c.height = 1080
        return c
    }

    @Test func stockStillTravelsAsAStill() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("20260314_091502.jpg")
        FileManager.default.createFile(atPath: file.path, contents: Data([0xFF, 0xD8, 0xFF]))
        let clip = stockStill(file.path)
        let m = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false, rotations: [clip.id: 90])
        let item = try #require(m.items.first)
        #expect(item.route == .still)
        #expect(item.path == file.path)
        #expect(item.pattern == nil, "a still is never a DNG sequence")
        #expect(item.audio == nil)
        #expect(item.start == 0)
        #expect(item.end == 23, "one second at the send's rate: 24 frames, end inclusive")
        #expect(item.end > item.start)
        #expect(item.zoomX == 1 && item.zoomY == 1)
        #expect(item.rotation == 90)
        // Alone, the still sets the new project's geometry.
        #expect(m.width == 4000)
        #expect(m.height == 3000)
        #expect(m.fps == "24")
    }

    @Test func stillHoldsOneSecondAtTheSendRate() throws {
        #expect(ResolveSend.stillFrames(fps: 23.976) == 24)
        #expect(ResolveSend.stillFrames(fps: 30) == 30)
        #expect(ResolveSend.stillFrames(fps: 0.2) == 1, "never a zero-frame clip")
    }

    @Test func missingStillFailsLoudly() {
        let clip = stockStill("/nonexistent/Stock/20260314/20260314_091502.jpg")
        #expect(throws: ResolveSend.Err.self) {
            _ = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false)
        }
    }

    @Test func stockMovieTravelsAsAPlainMovie() throws {
        let clip = stockMovie()
        let m = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: true)
        let item = try #require(m.items.first)
        #expect(item.route == .movie)
        #expect(item.path == clip.path)
        #expect(item.pattern == nil)
        #expect(item.audio == nil, "the movie carries its own sound")
        #expect(item.start == 0 && item.end == 299)
        #expect(item.fps == "30")
        #expect(m.width == 1920 && m.height == 1080)
    }

    /// A stock movie whose frame count was never reported goes by its duration rather than failing.
    @Test func stockMovieWithoutFrameCountUsesItsDuration() throws {
        var clip = stockMovie(frames: 0, fps: 30)
        clip.durationS = 2.5
        let m = try ResolveSend.manifest(for: [clip], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false)
        #expect(m.items.first?.end == 74)
    }

    /// Raw, a stock movie and stills in one send: each takes its own route, the still borrows the send's
    /// rate, and the still's size does not enlarge the timeline the footage sets.
    @Test func mixedSendNamesAllThreeRoutes() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        // A folder of DNGs standing in for a live RAW mount: `<stem>__<hash>/<stem>/<stem>_000001.dng`.
        let point = dir.appendingPathComponent("R01-0007__abcdef0123", isDirectory: true)
        let frames = point.appendingPathComponent("R01-0007", isDirectory: true)
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        for i in 1...3 {
            FileManager.default.createFile(atPath: frames.appendingPathComponent(String(format: "R01-0007_%06d.dng", i)).path,
                                           contents: Data([0]))
        }
        var raw = movie(id: 30, frames: 3)
        raw.kind = .mcraw
        raw.path = "/x/R01-0007.mcraw"
        raw.fps = 24
        raw.width = 4080
        raw.height = 3060
        let still = dir.appendingPathComponent("20260314_091502.heic")
        FileManager.default.createFile(atPath: still.path, contents: Data([0]))
        // Shot in this order, so the timeline keeps it.
        raw.shotAt = 100
        var stock = stockMovie()
        stock.shotAt = 200
        var photo = stockStill(still.path, w: 8160, h: 6120)
        photo.shotAt = 300
        let clips = [photo, raw, stock]
        let m = try ResolveSend.manifest(for: clips, project: "P", timeline: "T", bin: "B",
                                         useCurrentProject: false, rotations: [:],
                                         rawMountPoints: { [point] })
        #expect(m.items.map(\.route) == [.dngSequence, .movie, .still])
        #expect(m.items[0].pattern?.hasSuffix("R01-0007_%06d.dng") == true)
        #expect(m.items[0].start == 1 && m.items[0].end == 3)
        #expect(m.items[0].path == nil)
        #expect(m.items[2].fps == "24")
        #expect(m.items[2].end == 23)
        #expect(m.width == 4080 && m.height == 3060, "the still scales to fit the footage's timeline")
        #expect(m.fps == "24")

        // The manifest the helper reads names each route.
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(m)) as? [String: Any]
        let routes = (json?["items"] as? [[String: Any]])?.compactMap { $0["route"] as? String }
        #expect(routes == ["dngSequence", "movie", "still"])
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

/// The send's time limit restarts whenever the helper writes to its log, so a long send that keeps working is
/// never stopped half-imported, while a helper that goes quiet still is.
@Suite("Resolve send time limit", .serialized)
struct ResolveSendWaitTests {
    private func wait(_ script: String, idle: TimeInterval, limit: TimeInterval) throws -> (finished: Bool, seconds: Double) {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("send-wait-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.standardOutput = try FileHandle(forWritingTo: log)
        try p.run()
        defer { if p.isRunning { p.terminate() }; p.waitUntilExit() }
        let t = Date()
        let finished = ResolveSend.waitWhileReporting(p, log: log, idle: idle, limit: limit, poll: 0.05)
        return (finished, Date().timeIntervalSince(t))
    }

    @Test("a helper that keeps reporting runs past the idle limit")
    func keepsReporting() throws {
        // 1.6 s in all, a line every 0.2 s, against a 0.6 s idle limit.
        let r = try wait("for i in 1 2 3 4 5 6 7 8; do echo step $i; sleep 0.2; done", idle: 0.6, limit: 30)
        #expect(r.finished)
        #expect(r.seconds > 1.0)
    }

    @Test("a quiet helper is stopped at the idle limit")
    func goesQuiet() throws {
        let r = try wait("echo started; sleep 10", idle: 0.5, limit: 30)
        #expect(!r.finished)
        #expect(r.seconds < 3)
    }

    @Test("the overall limit holds even while reporting")
    func overallLimit() throws {
        let r = try wait("while true; do echo tick; sleep 0.1; done", idle: 5, limit: 0.8)
        #expect(!r.finished)
        #expect(r.seconds < 3)
    }
}

@Suite("Resolve send progress")
struct ResolveSendProgressTests {
    @Test func readsEachStepTheHelperPrints() {
        #expect(ResolveSend.step(fromLine: "opening the project") == .init(stage: "opening the project"))
        #expect(ResolveSend.step(fromLine: "importing 12/194: A001_C002")
                == .init(stage: "importing", done: 12, total: 194, item: "A001_C002"))
        #expect(ResolveSend.step(fromLine: "importing 3/9: name: with colon")?.item == "name: with colon")
        #expect(ResolveSend.step(fromLine: "building the timeline from 194 clip(s)")
                == .init(stage: "building the timeline", total: 194))
        #expect(ResolveSend.step(fromLine: "setting zoom and rotation on 40 item(s)") == .init(stage: "sizing", total: 40))
        #expect(ResolveSend.step(fromLine: "sound 3/40") == .init(stage: "placing sound", done: 3, total: 40))
    }

    @Test func ignoresAnythingElse() {
        #expect(ResolveSend.step(fromLine: "Traceback (most recent call last):") == nil)
        #expect(ResolveSend.step(fromLine: "importing soon") == nil)
        #expect(ResolveSend.step(fromLine: "checking 2/4") == .init(stage: "checking RAW", done: 2, total: 4))
        #expect(ResolveSend.step(fromLine: "") == nil)
    }

    @Test func readsAGrowingLogOneWholeLineAtATime() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("importing 1/2: a\nimport".utf8).write(to: url)
        let reader = ResolveSend.LineReader()
        var lines: [String] = []
        reader.read(url) { lines.append($0) }
        #expect(lines == ["importing 1/2: a"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("ing 2/2: b\nsound 1/1\n".utf8))
        try handle.close()
        reader.read(url) { lines.append($0) }
        #expect(lines == ["importing 1/2: a", "importing 2/2: b", "sound 1/1"])
    }

    @Test func sendReportsProgressAsTheHelperRuns() throws {
        // The wait loop hands each new line over while the process is still running.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("helper.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "echo 'opening the project' >> '\(log.path)'; sleep 0.5; echo 'importing 1/1: x' >> '\(log.path)'"]
        try p.run()
        var lines: [String] = []
        #expect(ResolveSend.waitWhileReporting(p, log: log, idle: 10, limit: 10, poll: 0.05) { lines.append($0) })
        #expect(lines == ["opening the project", "importing 1/1: x"])
    }

    @Test func sendPartsFollowWhatIsSent() {
        typealias P = ResolveSend.Phase
        #expect(P.parts(mounts: false, plugin: true, page: .fusion) == [.importing, .timeline, .plugin, .check])
        // On the Color page nothing says which RAW the plug-in opened, so no check is promised.
        #expect(P.parts(mounts: false, plugin: true, page: .color) == [.importing, .timeline, .plugin])
        #expect(P.parts(mounts: true, plugin: false, page: .fusion) == [.mount, .importing, .timeline, .sound])
        #expect(P(stage: "checking RAW") == .check)
        #expect(P(stage: "opening the project") == .importing)
        #expect(P(stage: "mounting") == .mount)
    }

    @Test func aReplacementJoinsItsTimeline() {
        func session(_ id: String, _ timeline: String, _ names: [String], finished: Bool = true) -> MountSessions.Session {
            .init(id: id, date: nil, project: "P", timeline: timeline, finished: finished,
                  members: names.map { .init(name: $0, kind: .mcraw, source: "/v/\($0).mcraw", mountFolder: $0 + "__1") })
        }
        let out = MountSessions.merged([session("3", "A", ["x"]), session("2", "B", ["y"]), session("1", "A", ["z"])])
        #expect(out.map(\.timeline) == ["A", "B"])
        #expect(Set(out[0].members.map(\.name)) == ["x", "z"])
        #expect(MountSessions.merged([session("2", "A", ["x"], finished: false), session("1", "A", ["z"])]).count == 2)
    }
}
