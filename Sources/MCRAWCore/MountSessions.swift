import Foundation

/// The mounts a Resolve timeline needs, read back from the send records MCVault already keeps under
/// `~/.mcvault/resolve-sends/<stamp>/`. Every send leaves a manifest (what was sent, where the frames were
/// mounted) and, once Resolve finished, a result (which project it landed in). Together they say which
/// clips a timeline reads, so a timeline, or a whole project, can be mounted again or put away at once
/// instead of clip by clip.
///
/// Nothing new is stored: the records are the sessions. A send that never finished still names its
/// clips, so it is listed too; only its project is unknown.
public enum MountSessions {

    public enum Kind: String, Sendable, Equatable {
        case mcraw
        case mlv
    }

    /// One clip of a send that Resolve reads from a mount.
    public struct Member: Sendable, Equatable {
        public let name: String
        public let kind: Kind
        /// The source file, recorded by sends from 0.8.0 on. Older records have only the name.
        public let source: String?
        /// The engine's mount folder (`<stem>__<hash>`) for an MCRAW clip. The hash is the engine's
        /// identity of one exact file, so this is what tells copies of the same clip apart.
        public let mountFolder: String?

        public init(name: String, kind: Kind, source: String?, mountFolder: String?) {
            self.name = name
            self.kind = kind
            self.source = source
            self.mountFolder = mountFolder
        }
    }

    public struct Session: Identifiable, Sendable, Equatable {
        /// The record's folder name, a UTC stamp such as `2026-12-29T08-01-01Z`.
        public let id: String
        public let date: Date?
        /// The Resolve project the send went into, when Resolve said so. Nil for a send that never finished.
        public let project: String?
        public let timeline: String
        public let finished: Bool
        public let members: [Member]

        public init(id: String, date: Date?, project: String?, timeline: String, finished: Bool,
                    members: [Member]) {
            self.id = id
            self.date = date
            self.project = project
            self.timeline = timeline
            self.finished = finished
            self.members = members
        }
    }

    /// Sessions under one Resolve project, newest first.
    public struct Project: Identifiable, Sendable, Equatable {
        public var id: String { name ?? "" }
        /// Nil collects the sends that never reported a project.
        public let name: String?
        public let sessions: [Session]

        /// Every clip of every timeline, once each.
        public var members: [Member] { MountSessions.unique(sessions.flatMap(\.members)) }
    }

    // MARK: - reading the records

    public static var recordsRoot: URL {
        VaultPaths.dataRoot.appendingPathComponent("resolve-sends", isDirectory: true)
    }

    /// Every send that needed a mount, newest first.
    public static func load(root: URL = recordsRoot) -> [Session] {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let mountRoot = MountRegistry.root()
        return merged(dirs.compactMap { dir -> Session? in
            guard let manifest = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else {
                return nil
            }
            let result = try? Data(contentsOf: dir.appendingPathComponent("result.json"))
            return session(stamp: dir.lastPathComponent, manifest: manifest, result: result, mountRoot: mountRoot)
        }
        .sorted { $0.id > $1.id })
    }

    /// Clips swapped for DNG frames afterwards are a record of their own; they belong to the timeline they are on.
    static func merged(_ newestFirst: [Session]) -> [Session] {
        var out: [Session] = []
        for s in newestFirst {
            if s.finished, let i = out.firstIndex(where: { $0.finished && $0.project == s.project && $0.timeline == s.timeline }) {
                out[i] = Session(id: s.id, date: s.date, project: s.project, timeline: s.timeline, finished: true,
                                 members: unique(s.members + out[i].members))
            } else { out.append(s) }
        }
        return out
    }

    /// One record, decoded. Pure, so the format handling is testable. Nil when the send mounted nothing
    /// (movies and stills only) or the manifest cannot be read.
    public static func session(stamp: String, manifest: Data, result: Data?, mountRoot: URL = MountRegistry.root())
        -> Session? {
        guard let m = try? JSONDecoder().decode(ResolveSend.Manifest.self, from: manifest) else { return nil }
        let r = result.flatMap { try? JSONDecoder().decode(ResolveSend.Outcome.self, from: $0) }
        let members = unique(m.items.compactMap { member(from: $0, mountRoot: mountRoot) })
        guard !members.isEmpty else { return nil }
        // A send into the open project only learns its name from Resolve; a new project is named up front.
        let project = r?.project ?? (m.useCurrentProject == true ? nil : m.project)
        return Session(id: stamp, date: date(fromStamp: stamp), project: project,
                       timeline: r?.timeline ?? m.timeline, finished: r?.ok == true, members: members)
    }

    static func member(from item: ResolveSend.Item, mountRoot: URL) -> Member? {
        guard item.route == .dngSequence, let pattern = item.pattern else { return nil }
        let folder = (pattern as NSString).deletingLastPathComponent
        let parent = (folder as NSString).deletingLastPathComponent
        // Earlier sends read their frames from the engine's own folder.
        if parent == mountRoot.path || parent == MountRegistry.defaultRoot().path || parent == MountRegistry.engineRoot.path {
            return Member(name: item.name, kind: .mcraw, source: item.source,
                          mountFolder: (folder as NSString).lastPathComponent)
        }
        return Member(name: item.name, kind: .mlv, source: item.source, mountFolder: nil)
    }

    /// The clip folders that sends so far have read from `place`.
    static func folders(sentFrom place: URL, records: URL = recordsRoot) -> Set<String> {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: records, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return Set(dirs.flatMap { dir -> [String] in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let m = try? JSONDecoder().decode(ResolveSend.Manifest.self, from: data) else { return [] }
            return m.items.compactMap(\.pattern).map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
                .filter { $0.deletingLastPathComponent().path == place.path }.map(\.lastPathComponent)
        })
    }

    /// Group sessions by project, the most recently used project first, unknown projects last.
    public static func projects(_ sessions: [Session]) -> [Project] {
        var order: [String?] = []
        var byName: [String?: [Session]] = [:]
        for s in sessions.sorted(by: { $0.id > $1.id }) {
            if byName[s.project] == nil { order.append(s.project) }
            byName[s.project, default: []].append(s)
        }
        let known = order.filter { $0 != nil }
        let unknown = order.filter { $0 == nil }
        return (known + unknown).map { Project(name: $0, sessions: byName[$0] ?? []) }
    }

    static func unique(_ members: [Member]) -> [Member] {
        var seen: Set<String> = []
        return members.filter { seen.insert(key($0)).inserted }
    }

    static func key(_ m: Member) -> String { m.mountFolder ?? m.source ?? "\(m.kind.rawValue):\(m.name)" }

    static func date(fromStamp stamp: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        return f.date(from: stamp)
    }

    // MARK: - matching to the catalogue

    /// A catalogue clip a member can be served from.
    public struct Candidate: Sendable, Equatable {
        public let id: Int64
        public let path: String
        public let kind: Kind

        public init(id: Int64, path: String, kind: Kind) {
            self.id = id
            self.path = path
            self.kind = kind
        }

        var stem: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    public struct Match: Sendable, Equatable {
        /// Catalogue ids to mount or unmount, in the send's order.
        public let ids: [Int64]
        /// Members no catalogue clip could serve: the drive is not attached, or the clip was removed.
        public let missing: [String]
    }

    /// Pick the catalogue clip for each member. The recorded source wins. Without one (older sends), the
    /// clip with the same name is used; when several copies share it, one whose file is on disk now, and
    /// among those the one the engine already mounted under this folder name, if any is live.
    public static func match(_ members: [Member], candidates: [Candidate],
                             exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                             mountedPaths: [String: String] = [:]) -> Match {
        var byPath: [String: Candidate] = [:]
        var byStem: [String: [Candidate]] = [:]
        for c in candidates {
            byPath[c.path] = c
            byStem[c.stem.lowercased(), default: []].append(c)
        }
        var ids: [Int64] = []
        var missing: [String] = []
        for m in members {
            if let source = m.source, let c = byPath[source], exists(c.path) {
                ids.append(c.id)
                continue
            }
            if let folder = m.mountFolder, let path = mountedPaths[folder], let c = byPath[path] {
                ids.append(c.id)
                continue
            }
            let same = (byStem[m.name.lowercased()] ?? []).filter { $0.kind == m.kind && exists($0.path) }
            if let c = same.first { ids.append(c.id) } else { missing.append(m.name) }
        }
        var seen: Set<Int64> = []
        return Match(ids: ids.filter { seen.insert($0).inserted }, missing: missing)
    }

    /// How many of these members are being served right now. An MCRAW clip counts by its exact mount
    /// folder; an MLV clip by its name among the live MLV stems.
    public static func liveCount(_ members: [Member], liveFolders: Set<String>, liveMLVStems: Set<String>) -> Int {
        members.filter { m in
            switch m.kind {
            case .mcraw: return m.mountFolder.map(liveFolders.contains) ?? false
            case .mlv: return liveMLVStems.contains(m.name.lowercased())
            }
        }.count
    }
}
