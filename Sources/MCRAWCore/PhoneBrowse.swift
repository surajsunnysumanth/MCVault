import Foundation

/// Browsing a phone folder by folder, for the in-app phone browser.
///
/// The cost that matters is adb round trips: each one is a process launch plus a USB transaction, tens of
/// milliseconds even when the phone is fast. So a folder is listed with exactly one call — the phone's
/// shell expands `*` and hands every name to a single `stat` — never one call per file.
extension AndroidOffload {
    public struct RemoteEntry: Sendable, Equatable, Hashable {
        public let name: String
        public let path: String
        public let isDirectory: Bool
        public let size: Int64
        /// Seconds since the epoch.
        public let mtime: Int64

        public init(name: String, path: String, isDirectory: Bool, size: Int64, mtime: Int64) {
            self.name = name; self.path = path; self.isDirectory = isDirectory; self.size = size; self.mtime = mtime
        }
        public var isClip: Bool { !isDirectory && name.lowercased().hasSuffix(".mcraw") }
        public var date: Date { Date(timeIntervalSince1970: TimeInterval(mtime)) }
        public var remoteFile: RemoteFile { RemoteFile(path: path, size: size, mtime: mtime) }
    }

    public struct Storage: Sendable, Equatable {
        public let total: Int64
        public let free: Int64
        public init(total: Int64, free: Int64) { self.total = total; self.free = free }
    }

    /// The format both toybox and GNU `stat` accept: raw mode in hex (for the file type), size, mtime,
    /// name. The name is last because it may contain spaces.
    static let folderStatFormat = "%f %s %Y %n"

    /// `stat -c '%f %s %Y %n'` output for the entries of `dir` → entries. Lines that do not parse (a name
    /// containing a newline, a stray error) are dropped rather than guessed at.
    public static func parseFolderStat(_ output: String, in dir: String) -> [RemoteEntry] {
        let base = trimSlash(dir)
        return output.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> RemoteEntry? in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let mode = UInt32(parts[0], radix: 16),
                  let size = Int64(parts[1]), let mtime = Int64(parts[2]) else { return nil }
            let name = String(parts[3])
            guard !name.isEmpty, name != ".", name != ".." else { return nil }
            let isDir = mode & 0o170000 == 0o040000
            let path = base == "/" ? "/" + name : base + "/" + name
            return RemoteEntry(name: name, path: path, isDirectory: isDir, size: size, mtime: mtime)
        }
    }

    /// Every entry directly inside `dir`, in one adb call. An empty folder is an empty list; a missing or
    /// unreadable one throws with the phone's own message.
    public static func listFolder(_ dir: String, serial: String?, timeout: TimeInterval = 20) throws -> [RemoteEntry] {
        let d = trimSlash(dir)
        // `set -- *` leaves a literal "*" in an empty folder, hence the existence test.
        let script = "cd \(shQuote(d)) || exit 2; set -- *; [ -e \"$1\" ] || [ -L \"$1\" ] || exit 0; "
            + "stat -c '\(folderStatFormat)' -- \"$@\""
        return parseFolderStat(try shell(script, serial: serial, timeout: timeout), in: d)
    }

    /// `df -k` output → total and free bytes. Tolerates the filesystem name wrapping onto its own line by
    /// looking for the first run of three integers (blocks, used, available) after the header.
    public static func parseDF(_ output: String) -> Storage? {
        let lines = output.split(separator: "\n").map(String.init)
        guard let header = lines.firstIndex(where: { $0.contains("Filesystem") }) else { return nil }
        let tokens = lines[(header + 1)...].joined(separator: " ").split(separator: " ").map(String.init)
        guard tokens.count >= 3 else { return nil }
        for i in 0 ... tokens.count - 3 {
            if let total = Int64(tokens[i]), let _ = Int64(tokens[i + 1]), let free = Int64(tokens[i + 2]) {
                return Storage(total: total * 1024, free: free * 1024)
            }
        }
        return nil
    }

    public static func storage(serial: String?, path: String = "/sdcard/") throws -> Storage {
        let out = try shell("df -k \(shQuote(path))", serial: serial, timeout: 15)
        guard let s = parseDF(out) else { throw Failure.command("df -k \(path)", "unrecognised output") }
        return s
    }

    /// Preview images written next to a clip: same stem, then a separator, then an image or `.thumb`
    /// extension. `VID_1.mcraw` claims `VID_1.jpg` and `VID_1_thumb.png` but not `VID_10.jpg`.
    ///
    /// MotionCam itself has not been seen to write any — offloaded folders hold only `.mcraw` (and files
    /// other tools added later) — so in practice this usually returns nothing and the browser shows a
    /// placeholder. It costs nothing to look: the folder listing already contains every name.
    public static func sidecars(for clip: RemoteEntry, in entries: [RemoteEntry]) -> [RemoteEntry] {
        let stem = (clip.name as NSString).deletingPathExtension
        let images: Set<String> = ["jpg", "jpeg", "png", "webp"]
        return entries.filter { e in
            guard !e.isDirectory, e.name != clip.name, e.name.hasPrefix(stem) else { return false }
            let rest = e.name.dropFirst(stem.count)
            guard let sep = rest.first, ".-_ ".contains(sep) else { return false }
            let lower = e.name.lowercased()
            return images.contains((lower as NSString).pathExtension) || lower.contains(".thumb")
        }
        .sorted { a, b in
            let at = a.name.lowercased().contains("thumb"), bt = b.name.lowercased().contains("thumb")
            return at != bt ? at : a.name < b.name
        }
    }

    /// Pull one small file (a sidecar preview) to `local`.
    public static func pullSmall(_ remote: String, to local: URL, serial: String?) throws {
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try run(["pull", remote, local.path], serial: serial, timeout: 30)
    }

    /// `adb disconnect` only means something for a phone attached over the network.
    public static func disconnect(serial: String) throws {
        try run(["disconnect", serial], timeout: 10)
    }
}
