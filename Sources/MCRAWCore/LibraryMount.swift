import Foundation

/// One DNG drive for every mounted clip, for engines that can serve a list of clips from one mount.
///
/// The per-clip way starts a server and a drive for each clip, and each server keeps its decoder until the
/// clip is unmounted: 236 of them ran a 64 GB Mac out of memory. Here one server follows a list file and
/// keeps only a few clips open. The drive sits at `MountRegistry.root()` with the same folder names as the
/// per-clip mounts, so Resolve projects made either way find their frames.
public enum LibraryMount {
    /// Whether the resolved engine has the `dng library` command. Marked in the engine's bundle, because
    /// asking the program would mean starting it before every mount.
    public static var isSupported: Bool {
        guard let engine = Engine.resolve()?.executable, let app = Engine.appBundle(containing: engine)
        else { return false }
        return FileManager.default.fileExists(
            atPath: app.appendingPathComponent("Contents/Resources/\(marker)").path)
    }

    public static let marker = "mcvault-library-mount"

    static var folder: URL { VaultPaths.dataRoot.appendingPathComponent("library-mount", isDirectory: true) }
    static var listFile: URL { folder.appendingPathComponent("clips.txt") }
    static var logFile: URL { folder.appendingPathComponent("mount.log") }
    static var pidFile: URL { folder.appendingPathComponent("pid") }

    // MARK: - the list

    static func stem(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// The clips the drive serves. Kept after a restart, so the next mount brings all of them back.
    public static func paths() -> [String] {
        ((try? String(contentsOf: listFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static func write(_ paths: [String]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(paths.map { $0 + "\n" }.joined().utf8).write(to: listFile, options: .atomic)
    }

    /// `list` with `new` added. A second copy of a recording replaces the first: both would claim the same
    /// name, and a send must know which one it reads.
    static func adding(_ new: [String], to list: [String]) -> [String] {
        let new = new.filter { !$0.contains("\n") }
        let stems = Set(new.map(stem))
        var seen: Set<String> = []
        return (list.filter { !stems.contains(stem($0)) } + new).filter { seen.insert(stem($0)).inserted }
    }

    static func removing(_ gone: [String], from list: [String]) -> [String] {
        let stems = Set(gone.map(stem))
        return list.filter { !stems.contains(stem($0)) }
    }

    // MARK: - the drive

    /// Whether the drive itself is in a mount table.
    public static func isMounted(in table: String, root: URL) -> Bool {
        table.split(separator: "\n").contains { $0.contains(" on \(root.path) (") }
    }

    public static func isMounted() -> Bool {
        isMounted(in: MountRegistry.mountTable(), root: MountRegistry.root())
    }

    /// The clip folders on the drive. `ls` rather than FileManager, because a drive whose server has hung
    /// must cost a timeout and not the app.
    static func folders() -> [URL] {
        let root = MountRegistry.root()
        return Tool.run("/bin/ls", ["-1", root.path], timeout: 5).split(separator: "\n")
            .filter { $0.contains("__") }
            .map { root.appendingPathComponent(String($0)) }
    }

    /// Add clips to the drive, starting it if needed.
    static func mount(_ clips: [(id: Int64, path: String)],
                      progress: ((Int, Int, String) -> Void)? = nil) -> [(id: Int64, ok: Bool, note: String)] {
        guard !clips.isEmpty else { return [] }
        progress?(0, clips.count, "the DNG drive")
        do {
            let live = isMounted() ? Set(folders().compactMap(MountRegistry.stem(fromMountPoint:))) : []
            let new = clips.map(\.path).filter { !live.contains(stem($0)) }
            if !new.isEmpty { try write(adding(new, to: paths())) }
            try start()
        } catch {
            return clips.map { ($0.id, false, "\(error)") }
        }
        // The server reads the list four times a second, and adding a clip only reads its size and date.
        var found: [String: String] = [:]
        var deadline = Date().addingTimeInterval(10)
        while true {
            let before = found.count
            for folder in folders() {
                if let stem = MountRegistry.stem(fromMountPoint: folder) { found[stem] = folder.path }
            }
            let ready = clips.filter { found[stem($0.path)] != nil }
            progress?(ready.count, clips.count, ready.last.map { ($0.path as NSString).lastPathComponent } ?? "")
            if ready.count == clips.count || Date() > deadline { break }
            if found.count > before { deadline = Date().addingTimeInterval(10) }
            usleep(100_000)
        }
        return clips.map { clip in
            if let point = found[stem(clip.path)] { return (clip.id, true, point) }
            let there = FileManager.default.isReadableFile(atPath: clip.path)
            return (clip.id, false, there ? "\(stem(clip.path)) did not appear on the DNG drive."
                                          : "\(clip.path) cannot be read. Is its drive connected?")
        }
    }

    /// Start the server unless the drive is already there.
    static func start(timeout: TimeInterval = 30) throws {
        let root = MountRegistry.root()
        let table = MountRegistry.mountTable()
        if isMounted(in: table, root: root) { return }
        let single = MountRegistry.parseMountPoints(from: table, root: root).count
        guard single == 0 else {
            throw MountRegistry.Err.failed("\(single) clip\(single == 1 ? " is" : "s are") still mounted one by one. "
                + "Unmount \(single == 1 ? "it" : "them") first, then mount again.")
        }
        // A drive needs an empty folder. Empty leftovers and Finder's own file go; anything else stays.
        MountRegistry.pruneStale()
        try? FileManager.default.removeItem(at: root.appendingPathComponent(".DS_Store"))
        if let kept = (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.first {
            throw MountRegistry.Err.failed("The folder \(root.path) holds other files (\(kept)). "
                + "Move them somewhere else, then mount again.")
        }

        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let log = try FileHandle(forWritingTo: logFile)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        p.arguments = [MountRegistry.engine, "dng", "library", "--list", listFile.path, "--mountpoint", root.path]
        p.standardOutput = log
        p.standardError = log
        p.standardInput = FileHandle.nullDevice
        try p.run()      // left running on purpose, like a per-clip mount
        try? "\(p.processIdentifier)".write(to: pidFile, atomically: true, encoding: .utf8)

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isMounted() { return }
            if !p.isRunning {
                let said = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
                throw MountRegistry.Err.failed("The DNG drive did not start: \(MountRegistry.lastLine(of: said))")
            }
            usleep(100_000)
        }
        throw MountRegistry.Err.mountTimedOut("the DNG drive")
    }

    /// Take clips off the drive. The drive goes too when it is empty.
    static func unmount(_ clips: [String]) -> [MountRegistry.UnmountReport] {
        let stems = Set(clips.map(stem))
        do { try write(removing(clips, from: paths())) } catch {
            return clips.map { _ in .init(unmounted: false, message: error.localizedDescription, holders: []) }
        }
        var left = stems
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            left = stems.intersection(folders().compactMap(MountRegistry.stem(fromMountPoint:)))
            if left.isEmpty { break }
            usleep(100_000)
        }
        if paths().isEmpty { _ = stop() }
        return clips.map { clip in
            let gone = !left.contains(stem(clip))
            return .init(unmounted: gone, message: gone ? "" : "The DNG drive still lists this clip.", holders: [])
        }
    }

    /// Unmount the drive. It stays, with every clip, while anything has a file on it open.
    @discardableResult
    static func stop() -> String {
        let out = Tool.run("/sbin/umount", [MountRegistry.root().path], timeout: 30)
        // Refused because something has a file open: that will not change by waiting.
        if out.lowercased().contains("busy") { return out }
        let deadline = Date().addingTimeInterval(8)
        while isMounted(), Date() < deadline { usleep(150_000) }
        guard !isMounted() else { return out }
        try? write([])
        // The server notices within a second and removes the folder; a new one must not start before that.
        if let pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap({ pid_t($0) }) {
            while kill(pid, 0) == 0, Date() < deadline { usleep(100_000) }
        }
        try? FileManager.default.removeItem(at: pidFile)
        return ""
    }
}
