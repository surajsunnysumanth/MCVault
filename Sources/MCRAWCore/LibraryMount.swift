import Foundation

/// One DNG drive for every mounted clip, for engines that can serve a list of clips from one mount.
///
/// The per-clip way starts a server and a drive for each clip, and each server keeps its decoder until the
/// clip is unmounted: 236 of them ran a 64 GB Mac out of memory. Here one server follows a list file and
/// keeps only a few clips open. The drive sits at `MountRegistry.root()` with the same folder names as the
/// per-clip mounts, which were elsewhere: see `keepOldPaths` for the projects that remember those.
public enum LibraryMount {
    /// Whether the resolved engine has the `dng library` command. Marked in the engine's bundle, because
    /// asking the program would mean starting it before every mount.
    public static var isSupported: Bool { engineHas(marker) }

    /// Whether the engine mounts with macOS's own NFS client. Otherwise it needs macFUSE.
    public static var needsNothingInstalled: Bool { isSupported && engineHas(nfsMarker) }

    public static let marker = "mcvault-library-mount"
    static let nfsMarker = "mcvault-nfs-mount"

    private static func engineHas(_ marker: String) -> Bool {
        guard let engine = Engine.resolve()?.executable, let app = Engine.appBundle(containing: engine)
        else { return false }
        return FileManager.default.fileExists(
            atPath: app.appendingPathComponent("Contents/Resources/\(marker)").path)
    }

    /// The server's command. `isServed` finds it by how it begins.
    static func command(engine: String, root: URL, nfs: Bool) -> [String] {
        [engine, "dng", "library", "--list", listFile.path, "--mountpoint", root.path] + (nfs ? ["--nfs"] : [])
    }

    static var folder: URL { VaultPaths.dataRoot.appendingPathComponent("library-mount", isDirectory: true) }
    static var listFile: URL { folder.appendingPathComponent("clips.txt") }
    static var logFile: URL { folder.appendingPathComponent("mount.log") }
    static var jobFile: URL { folder.appendingPathComponent("server.plist") }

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

    /// Whether the drive's server is running. Asked by its command, so it finds servers any version started, and by where it
    /// mounts: a copy of MCVault with another library must not take a drive that works for a dead one.
    static func isServed() -> Bool {
        !Tool.run("/usr/bin/pgrep", ["-f", serverPattern(list: listFile, root: MountRegistry.root())], timeout: 5).isEmpty
    }

    static func serverPattern(list: URL, root: URL) -> String {
        let list = NSRegularExpression.escapedPattern(for: list.path), root = NSRegularExpression.escapedPattern(for: root.path)
        return "dng library --list (\(list)|.* --mountpoint \(root)( |$))"
    }

    /// Take away a drive whose server is gone. Every program that touches one waits for an answer that cannot
    /// come, Finder and Resolve included. It is read-only, so nothing is lost; the clip list is kept, and the
    /// next mount brings them all back. Returns true when there was one.
    @discardableResult
    public static func clearIfDead() -> Bool {
        guard isMounted(), !isServed() else { return false }
        usleep(700_000)      // an ordinary unmount passes through here for a moment
        guard isMounted(), !isServed() else { return false }
        _ = Tool.run("/sbin/umount", ["-f", MountRegistry.root().path], timeout: 20)
        return true
    }

    public static let diedMessage = "The DNG drive stopped unexpectedly, so MCVault removed it. Mount or send again "
        + "to bring it back. If Resolve or Finder is frozen, restart the Mac."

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
            clearIfDead()
            let live = isMounted() && isReady(log()) ? Set(folders().compactMap(MountRegistry.stem(fromMountPoint:))) : []
            let new = clips.map(\.path).filter { !live.contains(stem($0)) }
            if !new.isEmpty { try write(adding(new, to: paths())) }
            try start()
            try waitUntilReady { progress?(0, clips.count, waitingNote) }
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
        keepOldPaths()
        return clips.map { clip in
            if let point = found[stem(clip.path)] { return (clip.id, true, point) }
            let there = FileManager.default.isReadableFile(atPath: clip.path)
            return (clip.id, false, there ? "\(stem(clip.path)) did not appear on the DNG drive."
                                          : "\(clip.path) cannot be read. Is its drive connected?")
        }
    }

    /// Mounts the drive for a moment, so that macOS asks whether MCVault may read it before the first send needs the answer.
    /// It may be empty. One that is already there stays; the list of clips is left as it is.
    public static func askPermission() throws {
        clearIfDead()
        let was = isMounted()
        if !was, !FileManager.default.fileExists(atPath: listFile.path) { try write([]) }
        defer { if !was { _ = Tool.run("/sbin/umount", [MountRegistry.root().path], timeout: 30) } }
        try start()
        try waitUntilReady {}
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
        let host = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.executablePath.map { [$0, serveFlag] } : nil
        try launch((host ?? []) + command(engine: MountRegistry.engine, root: root, nfs: needsNothingInstalled))

        var check = Date().addingTimeInterval(2)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isMounted() { return }
            if Date() > check {
                check = Date().addingTimeInterval(1)
                if isServed() { continue }
                let said = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
                throw MountRegistry.Err.failed("The DNG drive did not start: \(MountRegistry.lastLine(of: said))")
            }
            usleep(100_000)
        }
        throw MountRegistry.Err.mountTimedOut("the DNG drive")
    }

    // MARK: - macOS asking first

    /// Passed to `progress` in place of a file name while macOS waits for the person.
    public static let waitingNote = "If macOS asks about files on a network volume, choose Allow."
    public static let refusedMessage = "macOS does not let MCVault read its DNG drive. In System Settings, open Privacy & "
        + "Security, then Files & Folders, turn on Network Volumes for MCVault, and mount again."
    static let unansweredMessage = "macOS is still waiting for an answer about files on a network volume. "
        + "Choose Allow, then mount again."

    static func log() -> String? { try? String(contentsOf: logFile, encoding: .utf8) }

    /// Whether the server has read its own drive. No log means a drive this version did not start.
    static func isReady(_ log: String?) -> Bool { log?.contains("DNG library mounted:") ?? true }

    /// macOS counts the drive as a network volume and asks once whether MCVault may read those. Until the
    /// person answers, every read of the drive hangs, the server's first one included. Over macFUSE the server gives up
    /// after 20 s and ends once the answer comes, so a late answer needs a new server.
    static func waitUntilReady(noticeAfter: TimeInterval = 2, limit: TimeInterval = 300, step: TimeInterval = 0.1,
                               log: () -> String? = log, isServed: () -> Bool = isServed,
                               list: () -> String = { Tool.run("/bin/ls", [MountRegistry.root().path], timeout: 2) },
                               remove: () -> Void = { _ = Tool.run("/sbin/umount", ["-f", MountRegistry.root().path], timeout: 20) },
                               restart: () throws -> Void = { clearIfDead(); try start() },
                               waiting: () -> Void) throws {
        let began = Date()
        var restarts = 0, checked = began, told = false
        while true {
            let text = log()
            if isReady(text) { return }
            let now = Date()
            if now.timeIntervalSince(began) > limit { throw MountRegistry.Err.failed(unansweredMessage) }
            if !told, now.timeIntervalSince(began) > noticeAfter { told = true; waiting() }
            if now.timeIntervalSince(checked) > min(1, noticeAfter) {
                checked = now
                if !isServed() {
                    // The server that needs no macFUSE ends by itself when it is refused.
                    if log()?.contains("does not allow reading the DNG mount") == true { throw MountRegistry.Err.failed(refusedMessage) }
                    guard restarts < 2 else {
                        throw MountRegistry.Err.failed("The DNG drive did not start: \(MountRegistry.lastLine(of: text ?? ""))")
                    }
                    restarts += 1
                    try restart()
                } else if text?.contains("cleanup pending") == true, list().contains("not permitted") {
                    // A refused server cannot tell which drive is its own, so it would keep it for good.
                    remove()
                    throw MountRegistry.Err.failed(refusedMessage)
                }
            }
            usleep(UInt32(step * 1_000_000))
        }
    }

    private static let serveFlag = "--serve-drive"
    nonisolated(unsafe) private static var server: pid_t = 0

    /// `--serve-drive <engine> <arguments>`: run the engine and end with it.
    ///
    /// launchd starts MCVault this way, not the engine itself, because macOS asks who may read external drives
    /// by the program launchd started. The engine alone would wait, before its first file, on a question of its
    /// own; as MCVault's child it reads what MCVault is already allowed to.
    public static func serveIfAsked(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count > 2, arguments[1] == serveFlag else { return }
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.dropFirst(2).map { strdup($0) }
        argv.append(nil)
        guard posix_spawn(&server, arguments[2], nil, nil, argv, environ) == 0 else { exit(127) }
        signal(SIGTERM) { _ in kill(LibraryMount.server, SIGTERM) }
        var status: Int32 = 0
        while waitpid(server, &status, 0) < 0, errno == EINTR {}
        exit(status & 0x7F == 0 ? (status >> 8) & 0xFF : 1)
    }

    /// The server's name for launchd, one for each place a drive can be. Starting a server ends the last one of
    /// that name, so with a single name a test drive would take the user's own away while files on it are open.
    static func label(for root: URL) -> String {
        let name = "co.nocturnalsun.mcvault.dng-drive"
        guard root.path != MountRegistry.defaultRoot().path else { return name }
        return name + "." + root.path.utf8.map { String(format: "%02x", $0) }.joined().suffix(80)
    }

    /// Hand the server to launchd. A child of the app belongs to it even after the app quits: the Dock still
    /// shows MCVault running, and Force Quit there ends the server and leaves a dead drive behind.
    static func launch(_ command: [String], label: String = label(for: MountRegistry.root())) throws {
        let job: [String: Any] = [
            "Label": label, "ProgramArguments": command, "RunAtLoad": true, "ProcessType": "Interactive",
            "StandardOutPath": logFile.path, "StandardErrorPath": logFile.path,
        ]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            .write(to: jobFile, options: .atomic)
        let domain = "gui/\(getuid())"
        _ = Tool.run("/bin/launchctl", ["bootout", "\(domain)/\(label)"])     // the last one, already ended
        let said = Tool.run("/bin/launchctl", ["bootstrap", domain, jobFile.path])
        guard said.isEmpty else {
            throw MountRegistry.Err.failed("macOS did not start the DNG drive: \(MountRegistry.lastLine(of: said))")
        }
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
        if paths().isEmpty { _ = stop() } else { keepOldPaths() }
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
        while isServed(), Date() < deadline { usleep(100_000) }
        keepOldPaths()
        return ""
    }

    // MARK: - projects from before

    /// Resolve remembers full paths, and those of earlier sends are in the engine's folder. Each such clip that is on the
    /// drive now gets a link there, so the project finds its frames as before.
    private static func keepOldPaths() {
        let root = MountRegistry.root(), old = MountRegistry.engineRoot
        guard root.path == MountRegistry.defaultRoot().path, root.path != old.path else { return }
        let sent = MountSessions.folders(sentFrom: old)
        guard !sent.isEmpty else { return }
        link(isMounted() ? folders().filter { sent.contains($0.lastPathComponent) } : [], in: old, to: root)
    }

    /// Makes the links in `old` into `root` exactly these. Anything else of that name there is left alone.
    static func link(_ folders: [URL], in old: URL, to root: URL) {
        let fm = FileManager.default, wanted = Set(folders.map(\.path))
        for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
            let at = old.appendingPathComponent(name).path
            guard let to = try? fm.destinationOfSymbolicLink(atPath: at), to.hasPrefix(root.path + "/"), !wanted.contains(to) else { continue }
            unlink(at)
        }
        guard !folders.isEmpty else { return }
        try? fm.createDirectory(at: old, withIntermediateDirectories: true)
        for folder in folders { symlink(folder.path, old.appendingPathComponent(folder.lastPathComponent).path) }
    }
}
