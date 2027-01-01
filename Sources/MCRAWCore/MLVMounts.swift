import Foundation

/// Mounting MLV clips as DNG sequences, through `mlvhelper`.
///
/// The RAW engine mounts one clip at a time into `~/mcraw4vulkan/<stem>__<hash>`; MLV's helper mounts
/// *folders* and filters them, so a shoot's clips arrive together under `~/MLV Mounts/<folder>`. This keeps a
/// registry of what was mounted, so the app can show it, reveal it, and unmount it later with the same
/// verdict vocabulary the RAW engine uses: refused, with the holder named.
public enum MLVMounts {

    public struct Mount: Codable, Sendable, Identifiable {
        public var id: String { root }
        public var root: String          // mount point
        public var folder: String        // source directory the clips came from
        public var stems: [String]       // clip file names without .MLV
        public var volume: String
        public var startedAt: Double
        /// True when the mount was already live at this path but was not started by this app (for
        /// example mlv2Resolve). It is reused, not remounted, and never unmounted from here.
        public var external: Bool

        public var displayName: String { (folder as NSString).lastPathComponent }

        enum CodingKeys: String, CodingKey {
            case root, folder, stems, volume, startedAt, external
        }

        public init(root: String, folder: String, stems: [String], volume: String,
                    startedAt: Double, external: Bool) {
            self.root = root
            self.folder = folder
            self.stems = stems
            self.volume = volume
            self.startedAt = startedAt
            self.external = external
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            root = try c.decode(String.self, forKey: .root)
            folder = try c.decode(String.self, forKey: .folder)
            stems = try c.decode([String].self, forKey: .stems)
            volume = try c.decodeIfPresent(String.self, forKey: .volume) ?? ""
            startedAt = try c.decodeIfPresent(Double.self, forKey: .startedAt) ?? 0
            external = try c.decodeIfPresent(Bool.self, forKey: .external) ?? false
        }
    }

    public struct Report: Sendable {
        public var unmounted: Bool
        public var holders: [String]
        public var message: String
    }

    public enum Err: LocalizedError {
        case helperMissing
        case mountFailed(String)

        public var errorDescription: String? {
            switch self {
            case .helperMissing: return "The MLV helper isn't installed."
            case let .mountFailed(why): return "Could not mount: \(why)"
            }
        }
    }

    /// One visible, stable root that Resolve can be pointed at once. It deliberately sits inside the
    /// human-visible `~/MLV Mounts` but is owned by MCVault, so the DNG development is always this app's
    /// neutral one and never another tool's warmer rendering at the same shoot name.
    public static var mountsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("MLV Mounts/MCVault", isDirectory: true)
    }

    static var registryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mcvault/mlv-mounts.json")
    }

    // MARK: registry

    public static func list() -> [Mount] {
        guard let data = try? Data(contentsOf: registryURL),
              let all = try? JSONDecoder().decode([Mount].self, from: data) else { return [] }
        let table = mountTable()
        let root = mountsRoot.path
        return all.filter { $0.root.hasPrefix(root + "/") && table.contains(" on \($0.root) ") }
    }

    /// One read of the kernel table for the whole list, instead of one per registry entry.
    static func mountTable() -> String { MountRegistry.mountTable() }

    static func isLive(_ root: String) -> Bool {
        mountTable().contains(" on \(root) ")
    }

    static func save(_ all: [Mount]) {
        try? FileManager.default.createDirectory(at: registryURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        // One entry per mount point: reusing an external mount for another clip must update its stem list,
        // not draw a second row for the same folder.
        var byRoot: [String: Mount] = [:]
        for mount in all { byRoot[mount.root] = mount }
        if let data = try? JSONEncoder().encode(Array(byRoot.values)) {
            try? data.write(to: registryURL, options: .atomic)
        }
    }

    // MARK: mount / unmount

    /// Groups by source folder (the helper mounts a directory with a clip filter), mounts each group, and
    /// records what it did. Returns one entry per folder.
    public static func mount(clips: [(path: String, volume: String)]) throws -> [Mount] {
        guard let helper = MLV.helperURL() else { throw Err.helperMissing }
        // The helper cannot even start without it.
        guard Toolkit.fuseT.isInstalled else { throw MLV.Err.needsFuseT }
        defer { LocalSound.settle(restore: true) }

        var groups: [String: [String]] = [:]
        var volumes: [String: String] = [:]
        for c in clips {
            let folder = (c.path as NSString).deletingLastPathComponent
            let stem = ((c.path as NSString).lastPathComponent as NSString).deletingPathExtension
            groups[folder, default: []].append(stem)
            volumes[folder] = c.volume
        }

        try? FileManager.default.createDirectory(at: mountsRoot, withIntermediateDirectories: true)
        var made: [Mount] = []

        for (folder, stems) in groups.sorted(by: { $0.key < $1.key }) {
            let name = (folder as NSString).lastPathComponent
            let volume = volumes[folder] ?? ""
            // The path is derived from the shoot, never from the order it was mounted, so a folder that
            // was added to Resolve once keeps resolving to the same place across restarts.
            var root = mountsRoot.appendingPathComponent(name, isDirectory: true).path
            var stemsToServe = Set(stems)
            if isLive(root) {
                let existing = list().first { $0.root == root }
                if let existing, !existing.external {
                    let union = Set(existing.stems).union(stems)
                    if serves(root, stems: Array(union)) {
                        // All requested clips are already served; grow nothing.
                        made.append(Mount(root: root, folder: folder, stems: union.sorted(),
                                          volume: volume, startedAt: existing.startedAt, external: false))
                        continue
                    }
                    // The mount is ours but was created for a smaller selection. Remount at the same path
                    // with the union, so a shoot never grows a second, differently-named mount.
                    let report = take(existing)
                    guard report.unmounted else { throw Err.mountFailed(report.message) }
                    stemsToServe = union
                } else {
                    root = mountsRoot.appendingPathComponent(
                        volume.isEmpty ? "\(name) (MCVault)" : "\(volume)-\(name)", isDirectory: true).path
                    if isLive(root), serves(root, stems: stems) {
                        made.append(Mount(root: root, folder: folder, stems: stems.sorted(), volume: volume,
                                          startedAt: Date().timeIntervalSince1970, external: true))
                        continue
                    }
                    guard !isLive(root) else {
                        throw Err.mountFailed("\(root) is already mounted by another shoot")
                    }
                }
            }
            // A directory left behind by a mount that died is reused, not renamed.
            if FileManager.default.fileExists(atPath: root) && !isLive(root) {
                try? FileManager.default.removeItem(atPath: root)
            }
            try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)

            // The helper *is* the filesystem: it runs until unmounted, so it must not be waited on. Its log
            // goes to a file, and readiness is the mount appearing — the same test the shell script uses.
            let log = mountsRoot.appendingPathComponent("\(name).log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let p = Process()
            p.executableURL = helper
            p.arguments = ["mount", folder, "--at", root, "--clips",
                           stemsToServe.sorted().joined(separator: ","), "--foreground"]
            p.standardOutput = try FileHandle(forWritingTo: log)
            p.standardError = p.standardOutput
            try p.run()

            var up = false
            for _ in 0..<40 {
                if isLive(root) { up = true; break }
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard up else {
                p.terminate()
                let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
                throw Err.mountFailed(text.isEmpty ? "the mount did not come up" : text)
            }
            made.append(Mount(root: root, folder: folder, stems: stemsToServe.sorted(), volume: volume,
                              startedAt: Date().timeIntervalSince1970, external: false))
        }

        var registry = list()
        for mount in made {
            if let index = registry.firstIndex(where: { $0.root == mount.root }) {
                registry[index].stems = Array(Set(registry[index].stems + mount.stems)).sorted()
                registry[index].external = registry[index].external && mount.external
            } else {
                registry.append(mount)
            }
        }
        save(registry)
        return made
    }

    /// The DNG sequence a live mount actually exposes for a stem, in either layout: mlvhelper's
    /// `<root>/<stem>/<stem>_000000.dng`, or mlv2Resolve's `<root>/<arbitrary-name>/<prefix>_000000.dng`.
    /// The pattern is derived from the filename on disk, never assumed.
    public struct Sequence: Sendable {
        public var pattern: String
        public var folder: String
        public var audio: String?
        /// First frame index in the pattern (MLV starts at 0; some MCRAW bakes start at 1).
        public var firstIndex: Int
    }

    public static func sequence(root: String, stem: String) -> Sequence? {
        let fm = FileManager.default
        func firstDNG(in dir: String) -> String? {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
            return names.sorted().first {
                $0.lowercased().hasPrefix(stem.lowercased()) && $0.lowercased().hasSuffix(".dng")
            }
        }
        func sequence(in dir: String) -> Sequence? {
            guard let name = firstDNG(in: dir) else { return nil }
            let base = (name as NSString).deletingPathExtension
            guard let digits = base.range(of: "[0-9]+$", options: .regularExpression) else { return nil }
            let width = base.distance(from: digits.lowerBound, to: digits.upperBound)
            let firstIndex = Int(base[digits]) ?? 0
            let patterned = base.replacingCharacters(in: digits,
                                                     with: String(format: "%%0%dd", width)) + ".dng"
            let audio = (try? fm.contentsOfDirectory(atPath: dir))?.sorted().first {
                $0.lowercased().hasPrefix(stem.lowercased()) && $0.lowercased().hasSuffix(".wav")
            }.map { (dir as NSString).appendingPathComponent($0) }
            return Sequence(pattern: (dir as NSString).appendingPathComponent(patterned),
                            folder: dir, audio: audio, firstIndex: firstIndex)
        }

        // Our helper's layout first: <root>/<stem>/…
        if let found = sequence(in: (root as NSString).appendingPathComponent(stem)) { return found }
        // Then clip folders named after the stem but not exactly it (mlv2Resolve's resolve-naming).
        if let entries = try? fm.contentsOfDirectory(atPath: root) {
            for entry in entries.sorted() where entry.lowercased().hasPrefix(stem.lowercased()) {
                var isDir: ObjCBool = false
                let dir = (root as NSString).appendingPathComponent(entry)
                if fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                   let found = sequence(in: dir) { return found }
            }
        }
        // Last: frames directly in the root.
        return sequence(in: root)
    }

    /// True when a live mount at `root` already exposes every requested stem.
    static func serves(_ root: String, stems: [String]) -> Bool {
        stems.allSatisfy { sequence(root: root, stem: $0) != nil }
    }

    /// Asks the helper to unmount and keeps the reason: "busy" with a holder is a different message from
    /// "already gone", and the app has to say which.
    ///
    /// The helper runs `/bin/umount`, which blocks indefinitely on a wedged FUSE mount. `Tool.run` bounds it
    /// and kills the child, so an unmount that cannot complete becomes a report instead of a hung window.
    public static func unmount(_ mount: Mount) -> Report {
        defer { LocalSound.settle(restore: false) }
        return take(mount)
    }

    private static func take(_ mount: Mount) -> Report {
        if mount.external {
            return Report(unmounted: false, holders: [],
                          message: "\(mount.displayName) is mounted by another app. Unmount it there.")
        }
        guard let helper = MLV.helperURL() else {
            return Report(unmounted: false, holders: [], message: Err.helperMissing.localizedDescription)
        }
        let out = Tool.run(helper.path, ["unmount", mount.root], timeout: 20)

        struct Verdict: Decodable {
            let unmounted: Bool
            let holders: [String]
        }
        let line = out.split(separator: "\n").first { $0.hasPrefix("{") }
        let verdict = line.flatMap { try? JSONDecoder().decode(Verdict.self, from: Data($0.utf8)) }

        guard let verdict else {
            // No JSON means the helper was killed or could not speak. The mount table decides.
            let gone = !isLive(mount.root)
            if gone { forget(mount.root) }
            return Report(unmounted: gone, holders: [],
                          message: gone ? "Unmounted \(mount.displayName)."
                                        : "\(mount.displayName) stayed mounted — the helper did not answer.")
        }

        if verdict.unmounted {
            // The kernel is still dropping the mount when the helper returns; reading straight afterwards
            // would list a dead directory and report "stale" for a mount that was just removed.
            var gone = waitUntilGone(mount.root, timeout: 3)
            // FUSE-T can answer the helper's plain `umount` with success while leaving the NFS entry in the
            // table. Force-drop it — but only when nothing holds the frames: a force unmount would otherwise
            // pull the sequence out from under Resolve, which is the exact failure the refusal exists for.
            if !gone {
                let who = MountRegistry.holders(of: URL(fileURLWithPath: mount.root))
                if !who.isEmpty {
                    return Report(unmounted: false, holders: who,
                                  message: "\(mount.displayName) stayed mounted — \(who.joined(separator: ", ")) "
                                      + "still has the frames open. Close it and try again.")
                }
                _ = Tool.run("/sbin/umount", ["-f", mount.root], timeout: 10)
                gone = waitUntilGone(mount.root, timeout: 5)
            }
            if gone {
                forget(mount.root)
                removeDirectoryIfEmpty(mount.root)
            }
            return Report(unmounted: gone, holders: verdict.holders,
                          message: gone ? "Unmounted \(mount.displayName)."
                                        : "\(mount.displayName) is still listed after unmounting.")
        }

        let message: String
        if verdict.holders.isEmpty {
            message = "\(mount.displayName) stayed mounted. Something is still reading it."
        } else {
            message = "\(mount.displayName) stayed mounted — \(verdict.holders.joined(separator: ", ")) still "
                + "has the frames open. Close it and try again."
        }
        return Report(unmounted: false, holders: verdict.holders, message: message)
    }

    static func waitUntilGone(_ root: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !isLive(root) { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return !isLive(root)
    }

    /// Drop one registry entry without disturbing the others (including entries for mounts that are live
    /// but not in this process's view).
    static func forget(_ root: String) {
        guard let data = try? Data(contentsOf: registryURL),
              let all = try? JSONDecoder().decode([Mount].self, from: data) else { return }
        save(all.filter { $0.root != root })
    }

    /// Only an empty directory is removed: a live mount still holds frames, and a leftover with files in it
    /// is reported, not deleted.
    static func removeDirectoryIfEmpty(_ path: String) {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: path),
              entries.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    /// Mounted clips for a folder, so the grid can show which ones are already served.
    public static func mountedStems() -> Set<String> {
        var out = Set<String>()
        for m in list() { for s in m.stems { out.insert(s) } }
        return out
    }
}
