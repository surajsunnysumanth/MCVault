import Foundation

/// A clip currently mounted as a virtual DNG sequence.
///
/// Discovery is deliberately filesystem-first: mcraw4vulkan owns the mount, the kernel owns the mount
/// point, and our process may have been restarted since. So the published list is derived from what is
/// actually mounted right now, then joined back to the catalogue for names and frame counts — never
/// from in-memory state that dies with the window.
public struct MountedClip: Identifiable, Sendable, Equatable {
    public var id: String { mountPoint.path }
    public let mountPoint: URL
    /// Catalogue clip id when the mount could be matched to an indexed file, else nil.
    public let clipID: Int64?
    public let clipPath: String?
    public let displayName: String
    public let frameCount: Int
    /// True when the mount point is present in the kernel mount table. A directory without a live mount
    /// is a stale leftover from a killed daemon, and is reported rather than silently listed as usable.
    public let live: Bool

    public init(mountPoint: URL, clipID: Int64?, clipPath: String?, displayName: String,
                frameCount: Int, live: Bool) {
        self.mountPoint = mountPoint
        self.clipID = clipID
        self.clipPath = clipPath
        self.displayName = displayName
        self.frameCount = frameCount
        self.live = live
    }

    public var audioURL: URL? {
        let wav = mountPoint.appendingPathComponent(displayName + ".wav")
        return FileManager.default.fileExists(atPath: wav.path) ? wav : nil
    }
}

public enum MountRegistry {
    /// Resolved rather than fixed, so a copy installed by this app is the one used for mounts too.
    public static var engine: String { Engine.resolve()?.executable.path ?? "/usr/local/bin/mcraw4vulkan" }

    /// `MCVAULT_MOUNT_ROOT` moves it, so the single drive can be tested away from the user's own mounts. Only
    /// `LibraryMount` can serve another place; the engine's per-clip mounts always use the default.
    public static func root() -> URL {
        if let raw = getenv("MCVAULT_MOUNT_ROOT"), let path = String(validatingUTF8: raw), !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return root(default: defaultRoot(), table: mountTable)
    }

    /// What is still mounted in the place used before 0.9 stays usable there until it is unmounted.
    static func root(default usual: URL, before: URL = engineRoot, table: () -> String) -> URL {
        guard usual.path != before.path else { return usual }
        let table = table()
        if LibraryMount.isMounted(in: table, root: usual) { return usual }
        return LibraryMount.isMounted(in: table, root: before) || !parseMountPoints(from: table, root: before).isEmpty ? before : usual
    }

    /// `~/MCVault`, for the single drive. An engine without it always uses its own folder.
    static func defaultRoot() -> URL {
        LibraryMount.isSupported ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("MCVault") : engineRoot
    }

    /// The engine's own folder, where MCVault mounted everything before 0.9. Exports still go there.
    static let engineRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("mcraw4vulkan")

    public enum Err: LocalizedError, CustomStringConvertible {
        case engineMissing(String)
        case mountTimedOut(String)
        case failed(String)

        public var description: String {
            switch self {
            case .engineMissing(let p): return "mcraw4vulkan not found at \(p)"
            case .mountTimedOut(let s): return "mount did not appear for \(s)"
            case .failed(let m): return m
            }
        }
        public var errorDescription: String? { description }
    }

    // MARK: - discovery

    /// The catalogue rows a mount can be joined to, lifted out of `Catalog` so the join stays a pure
    /// function — the window runs the mount scan off the main thread and still uses the same join.
    public struct ClipRef: Sendable {
        public let stem: String
        public let id: Int64
        public let path: String
        public let frames: Int

        public init(stem: String, id: Int64, path: String, frames: Int) {
            self.stem = stem
            self.id = id
            self.path = path
            self.frames = frames
        }

        public init?(clipPath: String, id: Int64, frames: Int) {
            let stem = ((clipPath as NSString).lastPathComponent as NSString).deletingPathExtension
            guard !stem.isEmpty else { return nil }
            self.init(stem: stem, id: id, path: clipPath, frames: frames)
        }
    }

    /// Everything the mount table can tell us, from **one** `/sbin/mount` call.
    ///
    /// `live` is the kernel's answer; `all` adds directories under the engine root that no longer appear
    /// in it — a stale leftover from a killed daemon, reported rather than presented as usable.
    public static func points() -> (live: Set<String>, all: [URL]) {
        let table = mountTable()
        if LibraryMount.isMounted(in: table, root: root()) {
            // Everything on the single drive is live; there is no folder beneath it to be stale.
            let folders = LibraryMount.folders()
            return (Set(folders.map(\.path)), folders)
        }
        let live = Set(parseMountPoints(from: table, root: root()).map(\.path))
        var points: [URL] = Array(live).map { URL(fileURLWithPath: $0) }
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: root(), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for e in entries where e.lastPathComponent.contains("__") && !live.contains(e.path) {
                points.append(e)
            }
        }
        return (live, points)
    }

    /// Join the mount points to catalogue clips. Pure, so a wedged mount table costs one shell call and
    /// nothing else — see `shell`, which can no longer block on a stuck `/sbin/mount`.
    public static func rows(points: (live: Set<String>, all: [URL]), clips: [ClipRef]) -> [MountedClip] {
        var byStem: [String: ClipRef] = [:]
        byStem.reserveCapacity(clips.count)
        for clip in clips { byStem[clip.stem] = clip }

        return points.all.compactMap { point -> MountedClip? in
            guard let stem = stem(fromMountPoint: point) else { return nil }
            let match = byStem[stem]
            return MountedClip(mountPoint: point,
                               clipID: match?.id,
                               clipPath: match?.path,
                               displayName: stem,
                               frameCount: match?.frames ?? 0,
                               live: points.live.contains(point.path))
        }
        .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Mount points mcraw4vulkan is currently serving, straight from the kernel table.
    public static func liveMountPoints() -> [URL] {
        let table = mountTable()
        if LibraryMount.isMounted(in: table, root: root()) { return LibraryMount.folders() }
        return parseMountPoints(from: table, root: root())
    }

    /// Asked of the kernel's cached list, without waiting: `/sbin/mount` asks every drive for its size first,
    /// and a dead one never answers.
    static func mountTable() -> String {
        if mountTool() != "/sbin/mount" { return shell(mountTool(), []) }
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard n > 0, let list else { return shell(mountTool(), []) }
        defer { free(list) }
        func text<T>(_ field: T) -> String {
            withUnsafeBytes(of: field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        return (0 ..< Int(n)).map { i in
            "\(text(list[i].f_mntfromname)) on \(text(list[i].f_mntonname)) (\(text(list[i].f_fstypename)))"
        }.joined(separator: "\n")
    }

    /// Pure parser so the format handling is testable: `macfuse://UUID on <path> (macfuse, ...)`.
    public static func parseMountPoints(from output: String, root: URL) -> [URL] {
        var found: [URL] = []
        for line in output.split(separator: "\n") {
            guard let onRange = line.range(of: " on ") else { continue }
            let rest = line[onRange.upperBound...]
            guard let idx = rest.range(of: " (") else { continue }
            let path = String(rest[..<idx.lowerBound])
            guard path.hasPrefix(root.path), path.contains("__") else { continue }
            found.append(URL(fileURLWithPath: path))
        }
        return found
    }

    /// `251213_170130_EotE_117mm__30ddfed2b5` -> `251213_170130_EotE_117mm`
    public static func stem(fromMountPoint url: URL) -> String? {
        let name = url.lastPathComponent
        guard let range = name.range(of: "__") else { return nil }
        return String(name[..<range.lowerBound])
    }

    /// Everything currently mounted, joined to the catalogue by file stem.
    public static func list(catalog: Catalog?) throws -> [MountedClip] {
        var refs: [ClipRef] = []
        if let catalog, let clips = try? catalog.find(order: "id ASC", limit: 100_000) {
            refs = clips.compactMap { ClipRef(clipPath: $0.path, id: $0.id, frames: $0.numFrames) }
        }
        return rows(points: points(), clips: refs)
    }

    // MARK: - mounting

    /// Mount one clip. The daemon is started under `nohup` and left running on purpose: the mount must
    /// outlive the window, and every mount is discovered again from the filesystem rather than remembered.
    @discardableResult
    public static func mount(clipID: Int64, path: String, timeout: TimeInterval = 30) throws -> MountedClip {
        guard FileManager.default.isExecutableFile(atPath: engine) else { throw Err.engineMissing(engine) }

        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if LibraryMount.isSupported {
            let result = LibraryMount.mount([(id: clipID, path: path)])[0]
            guard result.ok else { throw Err.failed(result.note) }
            return MountedClip(mountPoint: URL(fileURLWithPath: result.note), clipID: clipID, clipPath: path,
                               displayName: stem, frameCount: 0, live: true)
        }
        if let already = try? list(catalog: nil).first(where: { $0.displayName == stem && $0.live }) {
            return already
        }

        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-mount-\(stem).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            p.arguments = [engine, "dng", path]
            p.standardOutput = handle
            p.standardError = handle
            p.standardInput = FileHandle.nullDevice
            try? p.run()      // do not wait: the daemon serves in the foreground, indefinitely
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let found = try? list(catalog: nil).first(where: { $0.displayName == stem && $0.live }) {
                return MountedClip(mountPoint: found.mountPoint, clipID: clipID, clipPath: path,
                                   displayName: stem, frameCount: found.frameCount, live: true)
            }
            usleep(200_000)
        }
        throw Err.mountTimedOut(stem)
    }

    /// Mount many clips, sequentially: FUSE wants one mount at a time and a batch that races itself
    /// produces timeouts that look like failures.
    public static func mountAll(clipIDs: [(id: Int64, path: String)],
                                progress: ((Int, Int, String) -> Void)? = nil) -> [(id: Int64, ok: Bool, note: String)] {
        defer { LocalSound.settle(restore: true) }
        if LibraryMount.isSupported { return LibraryMount.mount(clipIDs, progress: progress) }
        var results: [(id: Int64, ok: Bool, note: String)] = []
        for (index, clip) in clipIDs.enumerated() {
            progress?(index + 1, clipIDs.count, ((clip.path as NSString).lastPathComponent))
            do {
                let m = try mount(clipID: clip.id, path: clip.path)
                results.append((clip.id, true, m.mountPoint.path))
            } catch {
                results.append((clip.id, false, "\(error)"))
            }
        }
        return results
    }

    // MARK: - unmounting

    /// Why an unmount did not happen, in terms a person can act on.
    ///
    /// The engine refuses with `Resource busy` whenever anything still holds a frame open — the usual culprit is
    /// DaVinci Resolve, which keeps the audio file and frames open for as long as the clip is in a media pool.
    /// Swallowing that message made the button look broken when the truth was "quit Resolve first".
    public struct UnmountReport: Sendable, Equatable {
        public let unmounted: Bool
        /// The engine's own words when it refused, trimmed to one line.
        public let message: String
        /// Processes found holding files inside the mount point, friendly names where we know them.
        public let holders: [String]
    }

    /// Processes whose open files keep a mount busy. `lsof` is asked about one mount point, which is cheap;
    /// the engine's own daemon and Spotlight are not the answer the user needs, so they are filtered out.
    public static func holders(of point: URL) -> [String] {
        let out = shell("/usr/sbin/lsof", ["+f", "--", point.path], timeout: 4)
        var names: Set<String> = []
        for line in out.split(separator: "\n").dropFirst() {
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let command = columns.first.map(String.init) else { continue }
            if command.hasPrefix("mcraw4vulkan") || command.hasPrefix("mcraw4vul") { continue }
            if command.hasPrefix("mdworker") { continue }
            names.insert(command == "Resolve" ? "DaVinci Resolve" : command)
        }
        return names.sorted()
    }

    /// The same for several mounts. Clips on the single drive share one answer, so it is asked once.
    public static func holders(ofAny points: [URL]) -> [String] {
        let volumes = LibraryMount.isMounted() ? [root()] : points
        return Set(volumes.flatMap(holders(of:))).sorted()
    }

    /// The directory the engine serves this clip from, if one exists.
    static func mountPoint(forClip path: String) -> URL? {
        let stem = (path as NSString).lastPathComponent.replacingOccurrences(of: ".mcraw", with: "")
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root(), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return entries.first { $0.lastPathComponent.hasPrefix(stem + "__") }
    }

    /// Unmount and say what happened. The throwing form stays for callers that only care whether it worked.
    public static func unmountReport(clipPath: String) -> UnmountReport {
        unmountReports(clipPaths: [clipPath])[0]
    }

    public static func unmountReports(clipPaths: [String]) -> [UnmountReport] {
        defer { LocalSound.settle(restore: false) }
        if !clipPaths.isEmpty, LibraryMount.isMounted() { return LibraryMount.unmount(clipPaths) }
        return clipPaths.map(unmountSingle(clipPath:))
    }

    private static func unmountSingle(clipPath: String) -> UnmountReport {
        let out = shell(engine, ["dng", "unmount", clipPath], timeout: 30)
        let lower = out.lowercased()
        if lower.contains("failed to unmount") || lower.contains("resource busy") {
            let point = mountPoint(forClip: clipPath)
            return UnmountReport(unmounted: false,
                                 message: lastLine(of: out),
                                 holders: point.map(holders(of:)) ?? [])
        }
        if out.contains("multiple DNG mounts exist") {
            // Documented recovery for a stale record; it also drops the engine's other mounts, which is why
            // the message says so rather than pretending only this clip moved.
            let swept = shell(engine, ["dng", "unmount", "all"], timeout: 60)
            _ = waitUntilSettled()
            return UnmountReport(unmounted: !swept.lowercased().contains("failed to unmount"),
                                 message: "The engine had more than one record for this clip, so every DNG mount "
                                    + "was dropped.",
                                 holders: [])
        }
        // The engine has answered; wait for that one mount point to leave the table, not for the whole root.
        if let point = mountPoint(forClip: clipPath) {
            let gone = waitUntilGone(point, timeout: 10)
            return UnmountReport(unmounted: gone,
                                 message: gone ? "" : "The engine reported success but the mount is still listed.",
                                 holders: gone ? [] : holders(of: point))
        }
        return UnmountReport(unmounted: true, message: "", holders: [])
    }

    static func unwrapping(_ out: String) -> String { lastLine(of: out) }

    /// The engine prints a banner first and its verdict last; the verdict is the part worth showing.
    static func lastLine(of text: String) -> String {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("starting mcraw4vulkan") }
            .last ?? "The engine gave no reason."
    }

    static func waitUntilGone(_ point: URL, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !liveMountPoints().contains(where: { $0.path == point.path }) { return true }
            usleep(150_000)
        }
        return !liveMountPoints().contains(where: { $0.path == point.path })
    }

    /// Throwing form for callers that only care whether it worked; the message carries the engine's reason,
    /// so a failure in a log is readable instead of silent.
    public static func unmount(clipPath: String) throws {
        let report = unmountReport(clipPath: clipPath)
        guard report.unmounted else {
            let who = report.holders.isEmpty ? "" : " (\(report.holders.joined(separator: ", ")) has it open)"
            throw NSError(domain: "MCVault.MountRegistry", code: 16,
                          userInfo: [NSLocalizedDescriptionKey: report.message + who])
        }
    }

    /// Unmounting is asynchronous: the command returns while the kernel is still dropping the mount and
    /// the daemon is still removing its directory. Reading the list straight afterwards therefore saw a
    /// directory with no live mount and reported "stale" for something just unmounted. Wait for the
    /// kernel table to empty and the leftover directories to disappear before anyone re-reads it.
    @discardableResult
    public static func waitUntilSettled(timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if liveMountPoints().isEmpty {
                let leftovers = staleDirectories()
                if leftovers.isEmpty { return true }
                for dir in leftovers { try? FileManager.default.removeItem(at: dir) }
                if staleDirectories().isEmpty { return true }
            }
            usleep(150_000)
        }
        return false
    }

    /// Directories under the engine root that carry the mount suffix but are not in the kernel table.
    public static func staleDirectories() -> [URL] {
        let live = Set(liveMountPoints().map(\.path))
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root(), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }
        return entries.filter { $0.lastPathComponent.contains("__") && !live.contains($0.path) }
    }

    /// Remove directories left behind by mounts that are no longer live. Safe: only paths under the
    /// engine's root that carry the `__hash` suffix and are absent from the kernel mount table.
    @discardableResult
    public static func pruneStale() -> [String] {
        removeEmpty(staleDirectories())
    }

    /// `rmdir` each directory, so a folder that still holds anything is left alone rather than emptied:
    /// a mount point whose server is gone is empty, and anything else is not ours to delete.
    @discardableResult
    public static func removeEmpty(_ dirs: [URL]) -> [String] {
        dirs.compactMap { rmdir($0.path) == 0 ? $0.lastPathComponent : nil }
    }

    @discardableResult
    public static func unmountAll() -> String {
        defer { LocalSound.settle(restore: false) }
        if LibraryMount.isMounted() { return LibraryMount.stop() }
        let out = shell(engine, ["dng", "unmount", "all"], timeout: 60)
        waitUntilSettled()
        return out
    }

    // MARK: -

    /// The mount table tool. Overridable so the timeout can be proven with a command that never exits
    /// (`MCVAULT_MOUNT_CMD`) — read with `getenv`, not `ProcessInfo`, for the same reason `MCVAULT_ADB` is.
    static func mountTool() -> String {
        guard let raw = getenv("MCVAULT_MOUNT_CMD"), let path = String(validatingUTF8: raw), !path.isEmpty
        else { return "/sbin/mount" }
        return path
    }

    /// Run a tool and return its output, never blocking on it. See `Tool.run` — the pipe-to-EOF read that
    /// used to live here is what turned a dead FUSE mount into "the app will not launch".
    @discardableResult
    private static func shell(_ exe: String, _ args: [String], timeout: TimeInterval = 5) -> String {
        Tool.run(exe, args, timeout: timeout)
    }
}
