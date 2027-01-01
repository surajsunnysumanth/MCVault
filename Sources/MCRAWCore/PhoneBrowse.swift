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
        /// Seconds since the epoch. For a stock item, its capture time (MediaStore `datetaken`), so the phone
        /// page's Shot sort orders both sources by when they were shot.
        public let mtime: Int64
        /// Set for an item of the phone's own camera roll (the stock source): what MediaStore said about it.
        /// nil for everything listed from a MotionCam folder.
        public let stock: StockCamera.StockItem?

        public init(name: String, path: String, isDirectory: Bool, size: Int64, mtime: Int64) {
            self.name = name; self.path = path; self.isDirectory = isDirectory; self.size = size; self.mtime = mtime
            self.stock = nil
        }

        /// A stock-camera item as a gallery entry: its MediaStore name, phone path, size and capture time.
        public init(stock item: StockCamera.StockItem) {
            name = item.displayName; path = item.remotePath; isDirectory = false; size = item.size
            mtime = Int64((item.captureDate?.timeIntervalSince1970 ?? 0).rounded(.down))
            stock = item
        }

        /// Something the gallery lists, selects and can copy: a MotionCam recording, or a stock item.
        public var isClip: Bool { !isDirectory && (stock != nil || isRecording) }
        /// A recording, in either of the two shapes MotionCam writes: an `.mcraw` container, or a
        /// DirectLog movie (`…_VIDEO_…_LogC3_ARRI-WG3.mov`). A `.mov` from another camera app in the same
        /// folder is not a recording, so the name has to be recognised, not just the extension. Never true
        /// for a stock item, whatever it is called.
        public var isRecording: Bool { !isDirectory && stock == nil && AndroidOffload.isRecording(named: name) && !AndroidOffload.isProxy(path) }
        public var isStock: Bool { stock != nil }
        /// A stock photograph: one picture, no duration, no frame rate.
        public var isStill: Bool { stock?.kind == .still }
        public var date: Date { Date(timeIntervalSince1970: TimeInterval(mtime)) }
        public var remoteFile: RemoteFile { RemoteFile(path: path, size: size, mtime: mtime) }
    }

    /// Whether a file name is something MotionCam or the Blackmagic Camera app recorded — the one rule the browser, the offload
    /// listing and the copy step all share.
    public static func isRecording(named name: String) -> Bool {
        if name.lowercased().hasSuffix(".mcraw") { return true }
        return DirectLog.recognise(filename: name) != nil || BlackmagicCamera.recognise(filename: name)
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
        if let serial, IPhone.isIPhone(serial) { return try IPhone.listFolder(dir, serial: serial, timeout: timeout) }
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
        if let serial, IPhone.isIPhone(serial) { return try IPhone.storage(serial: serial) }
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
        try pull(remote, to: local, size: nil, serial: serial, timeout: 30)
    }

    // MARK: Previewing what has not been copied

    /// A phone clip cannot be played in place: the decoder needs a file it can seek, and adb is a pipe. So a
    /// preview pulls the clip into a cache and plays that. It is not an offload — no receipt, no MD5 pass,
    /// nothing deleted from the phone — and the cache is capped, keeping only the newest few previews.
    public static func previewCacheRoot() -> URL {
        VaultPaths.dataRoot.appendingPathComponent("preview-cache", isDirectory: true)
    }

    /// `<serial>/<size>/<name>`: the size in the path, so a file that changed on the phone cannot answer for
    /// the old one, while the name itself stays exactly as the phone wrote it — the catalogue recognises a
    /// recording by its name, and a prefixed copy stops looking like footage.
    public static func previewCacheURL(remote: String, size: Int64, serial: String?) -> URL {
        let folder = (serial ?? "phone").replacingOccurrences(of: ":", with: "-")
        let name = (remote as NSString).lastPathComponent
        return previewCacheRoot().appendingPathComponent(folder)
            .appendingPathComponent(String(size)).appendingPathComponent(name)
    }

    public static func cachedPreview(remote: String, size: Int64, serial: String?) -> URL? {
        let url = previewCacheURL(remote: remote, size: size, serial: serial)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.size] as? NSNumber)?.int64Value == size else { return nil }
        return url
    }

    /// Pull one clip for preview. Generous timeout: this is the whole file over USB, not a thumbnail.
    @discardableResult
    public static func fetchForPreview(_ remote: String, size: Int64, serial: String?) throws -> URL {
        let url = previewCacheURL(remote: remote, size: size, serial: serial)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try pull(remote, to: url, size: size, serial: serial, timeout: 900)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let have = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        guard have == size else {
            throw Failure.command("copy", "\(remote): copied \(have) of \(size) bytes")
        }
        evictPreviewCache()
        return url
    }

    /// Keep the newest previews and nothing else. A 440 MB CineForm clip left lying about is disk use a
    /// person notices.
    public static func evictPreviewCache(maxBytes: Int64 = 4_000_000_000) {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: previewCacheRoot(),
                                                   includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])) ?? []
        var files: [(url: URL, size: Int64, date: Date)] = []
        for folder in folders {
            for file in (try? fm.contentsOfDirectory(at: folder,
                                                     includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                                                     options: [.skipsHiddenFiles])) ?? [] {
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                files.append((file, Int64(values?.fileSize ?? 0), values?.contentModificationDate ?? .distantPast))
            }
        }
        files.sort { $0.date < $1.date }
        var total = files.reduce(Int64(0)) { $0 + $1.size }
        for file in files where total > maxBytes {
            try? fm.removeItem(at: file.url)
            total -= file.size
        }
    }

    // MARK: Thumbnails

    /// `<serial>/<size>/<name>.jpg`, in the same shape as the preview cache.
    ///
    /// A phone page with no pictures is a wall of black, and the only thing telling two clips apart is a
    /// filename. Nothing can be read off the phone without pulling a file, but a preview copy that has
    /// already been pulled *is* a file — so one frame of it becomes the tile's thumbnail, and the tile
    /// stops being a placeholder the moment the clip has been looked at once.
    public static func thumbCacheRoot() -> URL {
        VaultPaths.dataRoot.appendingPathComponent("thumb-cache", isDirectory: true)
    }

    public static func thumbURL(remote: String, size: Int64, serial: String?) -> URL {
        let folder = (serial ?? "phone").replacingOccurrences(of: ":", with: "-")
        let name = (remote as NSString).lastPathComponent
        return thumbCacheRoot().appendingPathComponent(folder)
            .appendingPathComponent(String(size)).appendingPathComponent(name + ".jpg")
    }

    public static func cachedThumb(remote: String, size: Int64, serial: String?) -> URL? {
        let url = thumbURL(remote: remote, size: size, serial: serial)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// One JPEG frame of a file that is already on this Mac. ffmpeg rather than AVFoundation: it reads all
    /// four DirectLog codecs, including the two AVFoundation refuses — and it honours the display matrix by
    /// itself, so no rotation is applied here (`transpose` on top of it turned these clips sideways).
    @discardableResult
    public static func renderThumb(from file: URL, remote: String, size: Int64, serial: String?,
                                   at seconds: Double = 1, log: DirectLogCST.Profile? = nil) -> URL? {
        let out = thumbURL(remote: remote, size: size, serial: serial)
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        try? fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        var scale = "scale=480:480:force_original_aspect_ratio=decrease"
        if let cube = log.flatMap(DirectLogCST.cubeURL(for:)) { scale += ",format=gbrp16le,lut3d=\(cube.path)" }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
        process.arguments = ["-v", "error", "-y", "-ss", String(format: "%.3f", max(0, seconds)),
                             "-i", file.path, "-frames:v", "1", "-vf", scale, "-q:v", "4", out.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        process.waitUntilExit()
        let written = ((try? fm.attributesOfItem(atPath: out.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard process.terminationStatus == 0, written > 0 else {
            try? fm.removeItem(at: out)
            return nil
        }
        return out
    }

    /// `adb disconnect` only means something for a phone attached over the network. adb's disconnect wants an
    /// address, so a phone adb named after its mDNS service is looked up first. While Wireless debugging stays
    /// on, adb may well reconnect it on its own; turning that off on the phone is what keeps it away.
    public static func disconnect(serial: String) throws {
        if WirelessADB.splitAddress(serial) == nil,
           let service = (try? WirelessADB.services())?.first(where: {
               $0.type == WirelessADB.connectType && (serial == $0.name || serial.hasPrefix($0.name + "."))
           }) {
            try run(["disconnect", service.address], timeout: 10)
            return
        }
        try run(["disconnect", serial], timeout: 10)
    }
}
