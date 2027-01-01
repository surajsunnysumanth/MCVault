import AppKit
import Foundation

/// "Send to Resolve": a short-lived helper, run by Resolve's own Python, that creates (or adds to) a project,
/// imports the mounted DNG sequences, movies and stills, and applies each clip's desqueeze and rotation.
///
/// Resolve is never launched and an existing project is never touched. The helper is a bundled file driven
/// by a JSON manifest, so no path is ever interpolated into code.
public enum ResolveSend {

    public enum Err: LocalizedError {
        case notRunning
        case noInterpreter
        case noScript
        case timedOut
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .notRunning:
                return "Open DaVinci Resolve first — sending targets the running app."
            case .noInterpreter:
                return "This Resolve install has no ResolvePython interpreter."
            case .noScript:
                return "The Resolve helper is missing from the app."
            case .timedOut:
                return "Resolve stopped making progress for five minutes. It may be showing a dialog."
            case let .failed(message):
                return message
            }
        }
    }

    /// What was decided about a clip in MCVault, in Resolve's own terms, so the culling arrives with the
    /// footage. The helper only adds: anything already set on the clip in Resolve is kept.
    public struct Review: Sendable, Codable, Equatable {
        /// Resolve flag colour: Green for a pick, Red for a reject.
        public var flag: String?
        /// Resolve clip colour, from the label.
        public var color: String?
        /// The tags, then the rating as "4 stars", so both can be searched and drive a smart bin.
        public var keywords: [String]
        /// The note, for Resolve's Comments field.
        public var comments: String?

        /// Resolve has no red clip colour; Pink is its nearest.
        static let clipColors = ["red": "Pink", "orange": "Orange", "yellow": "Yellow",
                                 "green": "Green", "blue": "Blue", "purple": "Purple"]

        /// Nil when nothing was decided, so an unreviewed clip is left exactly as Resolve imports it.
        public init?(_ clip: Clip) {
            flag = clip.flag > 0 ? "Green" : clip.flag < 0 ? "Red" : nil
            color = clip.label.flatMap { Self.clipColors[$0.lowercased()] }
            var words: [String] = []
            for tag in TagList.normalised(clip.tags) where !words.contains(tag) { words.append(tag) }
            if clip.rating > 0 { words.append(clip.rating == 1 ? "1 star" : "\(clip.rating) stars") }
            keywords = words
            let note = clip.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            comments = note.isEmpty ? nil : note
            if flag == nil, color == nil, keywords.isEmpty, comments == nil { return nil }
        }
    }

    /// Where MCRAW OFX goes on a clip. Resolve works through Fusion, then the Edit page's sizing and
    /// stabilizer, then Color. So Stabilize only sees the RAW picture when the plug-in is in Fusion; on the Color
    /// page the plug-in draws the RAW afterwards and the stabilizer has no effect.
    public enum OFXPage: String, Sendable, Codable, CaseIterable { case color, fusion }

    /// What Resolve's plug-ins can take over from a clip's Develop settings. Only a start: each stays adjustable there.
    public struct Develop: Sendable, Codable, Equatable {
        /// Spektrafilm's settings, in the order they have to be made (`Film.settings`).
        public var film: [String]?
        public var temperature: Double?
        public var tint: Double?
        /// Stops.
        public var exposure: Double?
        /// What could not go along, for the send's report.
        public var leftOut: String?

        /// Nil when the grade has nothing of what is asked for. `asShot` fills in the half of a white balance that was
        /// left alone. Without it (a clip with no colour profile) MCVault's temperature is only a shift from a nominal
        /// one, which means nothing to the plug-in.
        public init?(_ grade: Grade, film: Bool = true, whiteBalance: Bool = true, exposure: Bool = true,
                     asShot: CameraColour.White?) {
            let g = grade.clamped()
            if film, let f = g.activeFilm { self.film = f.clamped().settings }
            if whiteBalance, Self.hasWhiteBalance(g) {
                if let asShot { (temperature, tint) = (g.temperature ?? asShot.temperature, g.tint ?? asShot.tint) }
                else { leftOut = "the white balance stays as shot: the clip has no colour profile to set it by" }
            }
            if exposure, g.exposure != 0 { self.exposure = g.exposure }
            if self.film == nil, temperature == nil, self.exposure == nil, leftOut == nil { return nil }
        }

        /// The changes in `g` that stay in MCVault, in a few words; nil when there are none. MCRAW OFX takes a white balance
        /// and an exposure; MCVault's own node (`node`) every slider but Clarity. `film` is the one that cannot go along.
        public static func stays(_ g: Grade, film: String? = nil, node: Bool = false) -> String? {
            let sliders: [(Double, String)] = node ? [] : Node.tone(g).filter { $0.0 != 0 }.map { ($0.0, $0.1.lowercased()) }
            let all = [film].compactMap { $0 } + (g.active.finish == .look ? ["the LUT"] : [])
                + sliders.map(\.1) + (g.clarity != 0 ? ["clarity"] : [])
            return all.count > 2 ? "\(all[0]) and \(all.count - 1) more" : all.isEmpty ? nil : all.joined(separator: " and ")
        }

        public static func hasWhiteBalance(_ g: Grade) -> Bool { g.temperature != nil || g.tint != nil }
    }

    /// The picture a clip without a film has in Resolve.
    public enum Output: String, Sendable, Codable {
        /// Log, for grading there.
        case davinciIntermediate
    }

    /// MCVault's own sliders on a Color page node: how DNG frames and log movies take their Develop settings and output
    /// along, with no plug-in. The node is `Resources/resolve/MCVault v1.dctl`, which does what `GradePipeline` does.
    public struct Node: Sendable, Codable, Equatable {
        /// What the clip is encoded in when it reaches the node, numbered as in the file's menu.
        public enum Footage: Int, Sendable, Codable {
            /// What Resolve makes of DNG frames.
            case rec709 = 0
            case davinciIntermediate, logC3, logC4, appleLog, vLog, samsungLog, sLog3, sLog3Cine

            init(_ profile: DirectLogCST.Profile) {
                self = switch profile {
                case .arriLogC3: .logC3
                case .arriLogC4: .logC4
                case .appleLog: .appleLog
                case .panasonicVLog: .vLog
                case .samsungLog: .samsungLog
                case .sonySLog3: .sLog3
                case .sonySLog3Cine: .sLog3Cine
                }
            }
        }
        public enum Result: Int, Sendable, Codable { case sameAsFootage = 0, davinciIntermediate, rec709 }

        public var footage: Footage
        public var output: Result
        public var temperature, tint, shotTemperature, shotTint: Double?
        public var exposure = 0.0, contrast = 0.0, highlights = 0.0, shadows = 0.0, whites = 0.0, blacks = 0.0
        public var saturation = 0.0, vibrance = 0.0
        /// Bring a log clip's highlights in under display white, as Develop's raw base does.
        public var rolloff = false

        init(footage: Footage, output: Result) { (self.footage, self.output) = (footage, output) }

        /// Nil when the clip needs no node: a photo or phone movie, or DNG frames with nothing set and nothing to convert.
        /// `grade` is nil for a clip that goes as shot.
        public init?(for clip: Clip, grade: Grade?, asShot: CameraColour.White?, output wanted: Output?) {
            let log = clip.logProfile
            guard clip.kind == .mcraw || clip.kind == .mlv || log != nil else { return nil }
            self.init(footage: log.map(Footage.init) ?? .rec709,
                      output: wanted == .davinciIntermediate ? .davinciIntermediate : log == nil ? .sameAsFootage : .rec709)
            if let grade { set(grade, asShot: asShot) }
            if output == .sameAsFootage, temperature == nil, exposure == 0, grade.map({ Self.tone($0).allSatisfy { $0.0 == 0 } }) ?? true {
                return nil
            }
        }

        mutating func set(_ grade: Grade, asShot: CameraColour.White?) {
            let g = grade.clamped()
            if Develop.hasWhiteBalance(g) {
                // Without a profile, Develop's temperature is a shift from a nominal light.
                let shot = (asShot?.temperature ?? GradePipeline.nominalTemperature, asShot?.tint ?? 0)
                (shotTemperature, shotTint) = shot
                (temperature, tint) = (g.temperature ?? shot.0, g.tint ?? shot.1)
            }
            exposure = g.exposure
            (contrast, highlights, shadows) = (g.contrast, g.highlights, g.shadows)
            (whites, blacks, saturation, vibrance) = (g.whites, g.blacks, g.saturation, g.vibrance)
            rolloff = output == .rec709 && g.base == .raw
        }

        /// The sliders after exposure that the node has, with their names.
        public static func tone(_ g: Grade) -> [(Double, String)] {
            [(g.contrast, "Contrast"), (g.highlights, "Highlights"), (g.shadows, "Shadows"), (g.whites, "Whites"),
             (g.blacks, "Blacks"), (g.saturation, "Saturation"), (g.vibrance, "Vibrance")]
        }
    }

    public struct Item: Sendable, Codable {
        /// How the helper brings a source into Resolve. Written into the manifest so the Python side branches
        /// on what the source is, never on which of `pattern` / `path` happens to be set.
        public enum Route: String, Sendable, Codable {
            /// A mounted DNG sequence (MCRAW, MLV): `pattern` plus a frame range, FPS set on import.
            case dngSequence
            /// A movie file Resolve imports as it is (DirectLog, stock video): `path`, the movie's own rate.
            case movie
            /// One picture (a stock JPEG/PNG/HEIC): `path`, a short source range, no FPS, no audio.
            case still
            /// One of MotionCam's movies (see `MotionCamMovie`): `path`, imported like any movie, then given the
            /// MCRAW OFX plug-in, which reads the RAW. Nothing is mounted.
            case ofxMovie
        }

        public var name: String
        public var route: Route
        /// Absolute path to a mounted DNG sequence, e.g. `…/M04-0029_%06d.dng`. Nil for a movie or a still.
        public var pattern: String?
        /// Absolute path to a movie or still Resolve can import directly. Nil for a DNG sequence.
        public var path: String?
        /// Source range, inclusive at both ends. A still's range is how long it holds on the timeline.
        public var start: Int
        public var end: Int
        public var audio: String?
        public var zoomX: Double
        public var zoomY: Double
        public var fps: String
        /// Clockwise display rotation in degrees.
        public var rotation: Double
        /// For `movie`: the turn and size in the file itself. Resolve follows that turn, so only the rest is left to do.
        public var fileRotation: Int?
        public var fileWidth, fileHeight: Int?
        /// For DNG frames and log movies: MCVault's sliders, on a node of their own.
        public var node: Node?
        /// Nil for a clip nobody has reviewed.
        public var review: Review?
        /// The source file a mounted sequence is served from, so the timeline's mounts can be brought back
        /// from the same copy later (see `MountSessions`). The helper ignores it.
        public var source: String?
        /// For `ofxMovie`: the page the plug-in goes on, and the RAW's size, to tell a small picture from it.
        public var ofxPage: OFXPage?
        public var rawPixels: Int?
        /// The part between the clip's in and out points, counted from its first frame, both included. All of it is
        /// imported; the timeline gets the part.
        public var trimStart: Int?
        public var trimEnd: Int?
        /// For `ofxMovie`: what the plug-in, and the film after it, start with.
        public var develop: Develop?
        /// For `ofxMovie`: what the plug-in puts out, when not its own finished picture.
        public var output: Output?
        /// How many frames go on the timeline.
        public var usedFrames: Int { if let trimStart, let trimEnd { trimEnd - trimStart + 1 } else { end - start + 1 } }

        mutating func trim(to part: ClosedRange<Int>?) {
            guard let part, part.lowerBound >= 0, part.upperBound <= end - start, part.count < end - start + 1 else { return }
            (trimStart, trimEnd) = (part.lowerBound, part.upperBound)
        }

        public init(name: String, route: Route, pattern: String?, path: String?, start: Int, end: Int,
                    audio: String?, zoomX: Double, zoomY: Double, fps: String, rotation: Double) {
            self.name = name
            self.route = route
            self.pattern = pattern
            self.path = path
            self.start = start
            self.end = end
            self.audio = audio
            self.zoomX = zoomX
            self.zoomY = zoomY
            self.fps = fps
            self.rotation = rotation
        }
    }

    public struct Manifest: Sendable, Codable {
        public var project: String
        public var timeline: String
        public var width: Int
        public var height: Int
        public var fps: String
        public var audioRate: Int
        public var items: [Item]
        /// Media-pool bin to import into. A unique name keeps a current-project send removable in one step.
        public var bin: String?
        /// Import into the project Resolve already has open instead of creating a new one.
        public var useCurrentProject: Bool?
        /// Read-only probe: ask Resolve for its version and edition without creating a project.
        public var check: Bool?
        /// Send nothing: make the MCRAW OFX nodes on Fusion pages of the open project find their RAW again.
        public var wake: Bool?
        /// Put each item in place of the same recording on this timeline of the open project, instead of
        /// building a new timeline: how a clip MCRAW OFX could not open is swapped for its DNG frames.
        public var replaceTimeline: String?

        public init(project: String, timeline: String, width: Int, height: Int, fps: String,
                    audioRate: Int, items: [Item], bin: String? = nil, useCurrentProject: Bool? = nil,
                    check: Bool? = nil) {
            self.project = project
            self.timeline = timeline
            self.width = width
            self.height = height
            self.fps = fps
            self.audioRate = audioRate
            self.items = items
            self.bin = bin
            self.useCurrentProject = useCurrentProject
            self.check = check
        }
    }

    public struct Applied: Sendable, Decodable {
        public var name: String?
        public var zoomX: Double?
        public var zoomY: Double?
        public var applied: Bool?
    }

    public struct Failure: Sendable, Decodable {
        public var name: String?
        public var error: String?
        /// The clip is on the timeline, but MCRAW OFX does not show its RAW there.
        public var plugin: Bool?
        /// The clip is on the timeline and plays; only its settings are not all there.
        public var arrived: Bool?
    }

    public struct Outcome: Sendable, Decodable {
        public var ok: Bool
        public var project: String?
        public var timeline: String?
        public var error: String?
        public var version: String?
        public var items: [Applied]?
        public var failures: [Failure]?
        /// Clips that landed but lost some of their review: which, and what Resolve would not take.
        public var reviewFailures: [Failure]?
        /// After `wake`: clips that show their RAW again, and those that already did.
        public var woken, awake: Int?
    }

    /// Resolve, whether it is running or not. The free and Studio editions share this bundle identifier.
    public static func appURL() -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.blackmagic-design.DaVinciResolve")
    }

    public static func isRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.blackmagic-design.DaVinciResolve"
        }
    }

    /// The interpreter Resolve ships for its scripting API. Both paths are checked because the old
    /// `Contents/Applications` location survives in some installs.
    public static func interpreter() -> URL? {
        guard let app = appURL() else { return nil }
        for relative in ["Contents/Resources/ResolvePython/ResolvePython",
                         "Contents/Applications/ResolvePython/ResolvePython"] {
            let url = app.appendingPathComponent(relative)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    /// The bundled helper. `MCVAULT_RESOLVE_SCRIPT` overrides it; a development build is found by walking
    /// up from the executable to the repository's `Resources/resolve`, so no machine path is baked in.
    public static func scriptURL() -> URL? {
        var candidates: [String] = []
        if let raw = getenv("MCVAULT_RESOLVE_SCRIPT"), let path = String(validatingUTF8: raw), !path.isEmpty {
            candidates.append(path)
        }
        candidates.append(Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/resolve/mcvault_send.py").path)
        if let resource = Bundle.main.resourceURL {
            candidates.append(resource.appendingPathComponent("resolve/mcvault_send.py").path)
        }
        var dir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        for _ in 0..<6 {
            candidates.append(dir.appendingPathComponent("Resources/resolve/mcvault_send.py").path)
            dir = dir.deletingLastPathComponent()
        }
        candidates.append(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/mcvault/resolve/mcvault_send.py").path)
        for candidate in candidates where FileManager.default.isReadableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }

    /// A fresh WAV for an MLV, independent of whatever a live mount is serving. A mount made by an older
    /// helper keeps its old, short WAV until it is restarted; the send must not reuse that. The cache key
    /// carries the clip's mtime and the helper's build time, so an update or a re-recorded clip refreshes.
    static func cachedAudio(for clip: Clip) -> String? {
        guard let helper = MLV.helperURL() else { return nil }
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".mcvault/audio")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let helperStamp = ((try? fm.attributesOfItem(atPath: helper.path))?[.modificationDate] as? Date)
            .map { Int($0.timeIntervalSince1970) } ?? 0
        let out = dir.appendingPathComponent("\(clip.id)-\(Int(clip.mtime))-\(helperStamp).wav")
        if let size = (try? fm.attributesOfItem(atPath: out.path))?[.size] as? NSNumber, size.intValue > 44 {
            return out.path
        }
        _ = Tool.run(helper.path, ["wav", clip.path, "--out", out.path], timeout: 120)
        if let size = (try? fm.attributesOfItem(atPath: out.path))?[.size] as? NSNumber, size.intValue > 44 {
            return out.path
        }
        return nil
    }

    /// How long a still holds on the timeline: one second at the send's rate, never a zero-frame clip.
    public static func stillFrames(fps: Double) -> Int { max(1, Int(fps.rounded())) }

    /// Build the manifest from clips on disk. MLV and MCRAW must already be served by live mounts; a movie
    /// (DirectLog or stock video) is read as the file it is; a still is imported as one picture. The app and
    /// the CLI both call this, so they send the same thing for every media kind.
    public static func manifest(for clips: [Clip], project: String, timeline: String,
                                bin: String?, useCurrentProject: Bool,
                                rotations: [Int64: Int] = [:],
                                ofx: [Int64: MotionCamMovie] = [:], ofxPage: OFXPage = .color,
                                parts: [Int64: ClosedRange<Int>] = [:], develop: [Int64: Develop] = [:],
                                nodes: [Int64: Node] = [:], output: Output? = nil) throws -> Manifest {
        try manifest(for: clips, project: project, timeline: timeline, bin: bin,
                     useCurrentProject: useCurrentProject, rotations: rotations, ofx: ofx, ofxPage: ofxPage, parts: parts, develop: develop,
                     nodes: nodes, output: output, rawMountPoints: MountRegistry.liveMountPoints)
    }

    /// The clips in the order they were shot, earliest first, whatever order they were selected in, so the
    /// timeline plays like the day did. Shooting time is the clip's capture time, or its file date when it
    /// has none; clips shot at the same moment keep filename order.
    public static func chronological(_ clips: [Clip]) -> [Clip] {
        clips.sorted { a, b in
            let ta = a.shotAt ?? a.mtime, tb = b.shotAt ?? b.mtime
            if ta != tb { return ta < tb }
            return (a.path as NSString).lastPathComponent
                .localizedStandardCompare((b.path as NSString).lastPathComponent) == .orderedAscending
        }
    }

    /// The same, with the live RAW mount points supplied by the caller: the tests stand a folder of DNGs in
    /// for a FUSE mount, which they cannot make.
    static func manifest(for clips: [Clip], project: String, timeline: String,
                         bin: String?, useCurrentProject: Bool, rotations: [Int64: Int],
                         ofx: [Int64: MotionCamMovie] = [:], ofxPage: OFXPage = .color,
                         parts: [Int64: ClosedRange<Int>] = [:], develop: [Int64: Develop] = [:],
                         nodes: [Int64: Node] = [:], output: Output? = nil,
                         facts: (String) -> DirectLog.Facts? = { try? DirectLog.probe(url: URL(fileURLWithPath: $0)) },
                         rawMountPoints: () -> [URL]) throws -> Manifest {
        let clips = chronological(clips)
        var items: [Item] = []
        var width = 0, height = 0
        // A still's size only shapes a new project's timeline when nothing with motion is sent: a 50 MP
        // photo must not turn a 4K edit into an 8K one. Resolve scales it to fit either way.
        var stillWidth = 0, stillHeight = 0
        // The send's rate comes from the first clip that has one; a still has none.
        let baseFPS = clips.lazy.compactMap(\.fps).first(where: { $0 > 0 }) ?? 24
        let manifestFPS = String(format: "%g", baseFPS)
        for clip in clips {
            let stem = ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let rotation = Double(rotations[clip.id] ?? 0)
            let sx = max(1, clip.sampleX ?? 1)
            let sy = max(1, clip.sampleY ?? 1)
            let zoomX = sx > sy ? Double(sx) / Double(sy) : 1.0
            let zoomY = sy > sx ? Double(sy) / Double(sx) : 1.0
            let clipFPS = clip.fps.flatMap { $0 > 0 ? $0 : nil } ?? baseFPS
            let fps = String(format: "%g", clipFPS)

            // RAW clips going by MotionCam's plug-in: the link or MOV beside the clip, or the clip when it is one.
            if let plugged = ofx[clip.id] {
                let movie = plugged.path
                guard FileManager.default.fileExists(atPath: movie) else {
                    throw Err.failed("\((movie as NSString).lastPathComponent) is not on disk.")
                }
                let frames = plugged.frameCount
                guard frames > 0 else { throw Err.failed("\(stem) has no frames to import.") }
                width = max(width, clip.width)
                height = max(height, clip.height)
                var item = Item(name: stem, route: .ofxMovie, pattern: nil, path: movie, start: 0, end: frames - 1,
                                audio: nil, zoomX: 1, zoomY: 1, fps: fps,
                                // None: the plug-in turns the picture itself, by the RAW's own orientation.
                                rotation: 0)
                item.develop = develop[clip.id]
                // A film has a node of its own, which only Fusion lets a script add. It makes the finished picture itself.
                let film = item.develop?.film != nil
                item.ofxPage = film ? .fusion : ofxPage
                item.output = film ? nil : output
                item.rawPixels = clip.width * clip.height
                item.review = Review(clip)
                item.trim(to: parts[clip.id])
                items.append(item)
                continue
            }

            switch clip.kind {
            case .still:
                // One picture, never a DNG sequence or a raw frame: no mount, no FPS, no audio.
                guard FileManager.default.fileExists(atPath: clip.path) else {
                    throw Err.failed("\(stem) is not on disk.")
                }
                stillWidth = max(stillWidth, clip.width)
                stillHeight = max(stillHeight, clip.height)
                items.append(Item(name: stem, route: .still, pattern: nil, path: clip.path,
                                  start: 0, end: stillFrames(fps: baseFPS) - 1, audio: nil,
                                  zoomX: 1, zoomY: 1, fps: manifestFPS, rotation: rotation))

            case .mlv:
                let folder = (clip.path as NSString).deletingLastPathComponent
                guard let mount = MLVMounts.list().first(where: {
                    $0.folder == folder && $0.stems.contains { $0.caseInsensitiveCompare(stem) == .orderedSame }
                }) else { throw Err.failed("\(stem) is not served by a live mount.") }
                guard let sequence = MLVMounts.sequence(root: mount.root, stem: stem) else {
                    throw Err.failed("\(stem) has no DNG frames in the mount.")
                }
                guard clip.numFrames > 0 else { throw Err.failed("\(stem) has no frames to import.") }
                width = max(width, Int((Double(clip.width) * zoomX).rounded()))
                height = max(height, Int((Double(clip.height) * zoomY).rounded()))
                items.append(Item(name: stem, route: .dngSequence, pattern: sequence.pattern, path: nil,
                                  start: sequence.firstIndex, end: sequence.firstIndex + clip.numFrames - 1,
                                  audio: cachedAudio(for: clip) ?? sequence.audio,
                                  zoomX: zoomX, zoomY: zoomY,
                                  fps: fps, rotation: rotation))
                items[items.count - 1].source = clip.path

            case .mcraw:
                guard let point = rawMountPoints().first(where: {
                    $0.lastPathComponent.hasPrefix(stem + "__")
                }), let sequence = MLVMounts.sequence(root: point.path, stem: stem) else {
                    throw Err.failed("\(stem) is not served by a live RAW mount.")
                }
                guard clip.numFrames > 0 else { throw Err.failed("\(stem) has no frames to import.") }
                width = max(width, Int((Double(clip.width) * zoomX).rounded()))
                height = max(height, Int((Double(clip.height) * zoomY).rounded()))
                items.append(Item(name: stem, route: .dngSequence, pattern: sequence.pattern, path: nil,
                                  start: sequence.firstIndex, end: sequence.firstIndex + clip.numFrames - 1,
                                  audio: sequence.audio, zoomX: zoomX, zoomY: zoomY,
                                  fps: fps, rotation: rotation))
                items[items.count - 1].source = clip.path

            case .movie:
                // DirectLog and stock video travel the same way: the file as it is, with its own rate and
                // sound. Nothing here carries DirectLog's colour; Resolve reads what the file says. A stock
                // movie's frame count is only known when the phone or AVFoundation reported it, so fall back
                // to its duration before giving up.
                var frames = clip.numFrames
                if frames <= 0, clip.isStock, let seconds = clip.durationS, seconds > 0 {
                    frames = Int((seconds * clipFPS).rounded())
                }
                guard frames > 0 else { throw Err.failed("\(stem) has no frames to import.") }
                width = max(width, clip.width)
                height = max(height, clip.height)
                items.append(Item(name: stem, route: .movie, pattern: nil, path: clip.path,
                                  start: 0, end: frames - 1, audio: nil,
                                  zoomX: 1, zoomY: 1, fps: fps, rotation: rotation))
                if let file = facts(clip.path), file.rotation != 0 {
                    items[items.count - 1].fileRotation = file.rotation
                    (items[items.count - 1].fileWidth, items[items.count - 1].fileHeight) = (file.width, file.height)
                }
            }
            // Every route above appends exactly one item or throws.
            items[items.count - 1].review = Review(clip)
            items[items.count - 1].node = nodes[clip.id]
            if clip.kind != .still { items[items.count - 1].trim(to: parts[clip.id]) }
        }
        guard !items.isEmpty else { throw Err.failed("Nothing to send.") }
        if width == 0 || height == 0 { width = stillWidth; height = stillHeight }
        return Manifest(project: project, timeline: timeline,
                        width: max(1, width), height: max(1, height),
                        fps: manifestFPS,
                        audioRate: 48000, items: items, bin: bin,
                        useCurrentProject: useCurrentProject)
    }

    /// Run the helper. The manifest and result live under `~/.mcvault/resolve-sends/<stamp>/`, so a failed
    /// send leaves the exact thing that was asked for next to the trace.
    ///
    /// `timeout` is how long the helper may go without reporting progress (it writes a line to its log for
    /// each clip it imports and each step after), not how long the whole send may take: a 194-clip send on a
    /// busy machine took longer than five minutes in all and was stopped half-imported. `limit` caps the
    /// whole run.
    /// One step the Resolve helper reported, as it reports them: "importing 12/194: clip", "sound 3/40".
    public struct Step: Equatable, Sendable {
        public let stage: String
        public let done: Int?
        public let total: Int?
        public let item: String?
        public init(stage: String, done: Int? = nil, total: Int? = nil, item: String? = nil) {
            self.stage = stage; self.done = done; self.total = total; self.item = item
        }
    }

    /// Pure: the step a helper log line names, or nil for anything else it prints (warnings, errors).
    public static func step(fromLine raw: String) -> Step? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        func count(_ text: Substring) -> (Int, Int)? {
            let parts = text.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) else { return nil }
            return (a, b)
        }
        if line == "opening the project" { return Step(stage: "opening the project") }
        if line.hasPrefix("importing ") {
            let rest = line.dropFirst("importing ".count)
            let head = rest.prefix { $0 != ":" }
            guard let (a, b) = count(head) else { return nil }
            let name = rest.dropFirst(head.count).drop { $0 == ":" || $0 == " " }
            return Step(stage: "importing", done: a, total: b, item: name.isEmpty ? nil : String(name))
        }
        if line.hasPrefix("building the timeline from ") {
            let n = Int(line.dropFirst("building the timeline from ".count).prefix { $0.isNumber })
            return Step(stage: "building the timeline", total: n)
        }
        if line.hasPrefix("setting zoom and rotation on ") {
            let n = Int(line.dropFirst("setting zoom and rotation on ".count).prefix { $0.isNumber })
            return Step(stage: "sizing", total: n)
        }
        if line.hasPrefix("sliders "), let (a, b) = count(line.dropFirst("sliders ".count)) {
            return Step(stage: "adding sliders", done: a, total: b)
        }
        if line.hasPrefix("plug-in "), let (a, b) = count(line.dropFirst("plug-in ".count)) {
            return Step(stage: "adding MCRAW OFX", done: a, total: b)
        }
        if line.hasPrefix("checking "), let (a, b) = count(line.dropFirst("checking ".count)) {
            return Step(stage: "checking RAW", done: a, total: b)
        }
        if line.hasPrefix("sound "), let (a, b) = count(line.dropFirst("sound ".count)) {
            return Step(stage: "placing sound", done: a, total: b)
        }
        return nil
    }

    /// The parts of a send, in the order they happen: what a person can follow, coarser than `Step`.
    public enum Phase: Int, Sendable, CaseIterable {
        case mount, importing, timeline, plugin, check, sound

        /// The part a reported stage belongs to.
        public init(stage: String) {
            switch stage {
            case "checking mounts", "mounting", "mounting MLV", "waiting for macOS": self = .mount
            case "building the timeline", "sizing", "adding sliders": self = .timeline
            case "adding MCRAW OFX": self = .plugin
            case "checking RAW": self = .check
            case "placing sound": self = .sound
            default: self = .importing
            }
        }

        /// The parts a send has. Only a mounted clip brings a sound file of its own, and only Fusion says which
        /// RAW the plug-in opened.
        public static func parts(mounts: Bool, plugin: Bool, page: OFXPage) -> [Phase] {
            allCases.filter { part in
                switch part {
                case .mount, .sound: mounts
                case .plugin: plugin
                case .check: plugin && page == .fusion
                case .importing, .timeline: true
                }
            }
        }
    }

    public static func send(_ manifest: Manifest, timeout: TimeInterval = 300,
                            limit: TimeInterval = 4 * 3600,
                            progress: (@Sendable (Step) -> Void)? = nil) throws -> Outcome {
        guard isRunning() else { throw Err.notRunning }
        guard let python = interpreter() else { throw Err.noInterpreter }
        guard let script = scriptURL() else { throw Err.noScript }

        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let dir = VaultPaths.dataRoot.appendingPathComponent("resolve-sends/\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        let resultURL = dir.appendingPathComponent("result.json")
        let logURL = dir.appendingPathComponent("helper.log")

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
        try? FileManager.default.removeItem(at: resultURL)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        guard let log = try? FileHandle(forWritingTo: logURL) else {
            throw Err.failed("Could not open the Resolve helper log.")
        }
        defer { try? log.close() }

        let p = Process()
        p.executableURL = python
        p.arguments = [script.path, manifestURL.path, resultURL.path]
        p.standardOutput = log
        p.standardError = log
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw Err.failed("Could not start Resolve scripting: \(error)") }

        let onLine: ((String) -> Void)? = progress.map { report in { line in step(fromLine: line).map(report) } }
        if !waitWhileReporting(p, log: logURL, idle: timeout, limit: limit, onLine: onLine) {
            p.terminate()
            let grace = Date().addingTimeInterval(2)
            while p.isRunning && Date() < grace { Thread.sleep(forTimeInterval: 0.1) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            throw Err.timedOut
        }

        guard let data = try? Data(contentsOf: resultURL) else {
            let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            let last = text.split(separator: "\n").suffix(3).joined(separator: " ")
            throw Err.failed(last.isEmpty ? "Resolve returned no answer." : last)
        }
        let outcome: Outcome
        do { outcome = try JSONDecoder().decode(Outcome.self, from: data) }
        catch { throw Err.failed("Could not read Resolve's answer: \(error)") }
        guard outcome.ok else {
            throw Err.failed(outcome.error ?? "Resolve refused the send.")
        }
        return outcome
    }

    /// Waits for `process` while its log keeps growing: true once it has exited, false when the log has not
    /// grown for `idle` seconds or `limit` seconds have passed in all.
    /// Each complete line the log gains is passed to `onLine` as it arrives.
    static func waitWhileReporting(_ process: Process, log: URL, idle: TimeInterval, limit: TimeInterval,
                                   poll: TimeInterval = 0.2, onLine: ((String) -> Void)? = nil) -> Bool {
        func size() -> Int { (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? 0 }
        let started = Date()
        let reader = LineReader()
        var lastSize = size(), lastProgress = started
        while process.isRunning {
            let now = Date()
            if now.timeIntervalSince(started) >= limit { return false }
            let current = size()
            if current != lastSize {
                if let onLine { reader.read(log, onLine) }
                lastSize = current; lastProgress = now
            }
            if now.timeIntervalSince(lastProgress) >= idle { return false }
            Thread.sleep(forTimeInterval: poll)
        }
        if let onLine { reader.read(log, onLine) }
        return true
    }

    /// Reads a growing log from where it last stopped, keeping a line that is not finished yet for next time.
    final class LineReader {
        private var offset: UInt64 = 0
        private var partial = Data()
        func read(_ url: URL, _ each: (String) -> Void) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }
            guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.readToEnd(), !data.isEmpty else { return }
            offset += UInt64(data.count)
            partial.append(data)
            while let newline = partial.firstIndex(of: 0x0A) {
                let line = partial[partial.startIndex..<newline]
                partial.removeSubrange(partial.startIndex...newline)
                each(String(decoding: line, as: UTF8.self))
            }
        }
    }

    /// Read-only probe used by the CLI and the review checks. It asks Resolve for its version and whether
    /// external scripting is live, without creating or switching a project.
    /// Clips on Fusion pages show black after their project is opened again, until MCRAW OFX is made to look for its RAW.
    public static func wake() throws -> Outcome {
        var manifest = Manifest(project: "", timeline: "", width: 1, height: 1, fps: "24", audioRate: 48000, items: [])
        manifest.wake = true
        return try send(manifest)
    }

    public static func check() throws -> String {
        let manifest = Manifest(project: "", timeline: "", width: 1, height: 1,
                                fps: "24", audioRate: 48000, items: [], check: true)
        let outcome = try send(manifest)
        return outcome.version ?? "Resolve"
    }
}
