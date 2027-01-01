import CryptoKit
import Darwin
import Foundation

/// Reports whether two locations sit on the same volume. Injectable so the cross-volume path can be
/// exercised with two temp directories instead of two physical disks.
public typealias VolumeTest = @Sendable (URL, URL) -> Bool

public enum Volumes {
    /// The real answer, from the filesystem's volume identifiers. A path that does not exist yet is judged
    /// by its nearest existing ancestor.
    public static let system: VolumeTest = { a, b in
        guard let x = identifier(a), let y = identifier(b) else { return false }
        return x.isEqual(y)
    }

    private static func identifier(_ url: URL) -> NSObjectProtocol? {
        let existing = nearestExisting(url)
        return (try? existing.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObjectProtocol
    }

    /// Treat each of `roots` as its own volume. Paths under no root fall through to `otherwise`.
    public static func simulated(roots: [URL], otherwise: @escaping VolumeTest = system) -> VolumeTest {
        let canon = roots.map { canonicalPath($0) }
        return { a, b in
            func root(_ u: URL) -> String? {
                let p = canonicalPath(u)
                return canon.filter { p == $0 || p.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            }
            switch (root(a), root(b)) {
            case let (x?, y?): return x == y
            case (nil, nil): return otherwise(a, b)
            default: return false
            }
        }
    }

    /// Symlinks resolved on the part of the path that exists (`/tmp` → `/private/tmp`), the rest appended.
    static func canonicalPath(_ url: URL) -> String {
        let std = url.standardizedFileURL
        let existing = nearestExisting(std)
        let resolved = existing.resolvingSymlinksInPath().path
        let rest = String(std.path.dropFirst(existing.path.count))
        return (resolved == "/" ? "" : resolved) + (rest.isEmpty ? "" : (rest.hasPrefix("/") ? rest : "/" + rest))
    }

    static func nearestExisting(_ url: URL) -> URL {
        var u = url.standardizedFileURL
        while u.path != "/", !FileManager.default.fileExists(atPath: u.path) { u = u.deletingLastPathComponent() }
        return u
    }
}

/// How one file gets to its new folder.
public enum MoveStrategy: String, Codable, Sendable {
    /// Same volume: one atomic, no-clobber rename. Nothing is copied.
    case rename
    /// Different volume: copy to a temporary name beside the target, verify, publish, then delete the source.
    case copyVerifyDelete

    public static func decide(source: URL, destinationFolder: URL, sameVolume: VolumeTest) -> MoveStrategy {
        sameVolume(source.deletingLastPathComponent(), destinationFolder) ? .rename : .copyVerifyDelete
    }
}

/// Names. Kept pure so the collision rules are tested rather than trusted.
public enum MoveNaming {
    /// A move keeps the file name; only the folder changes.
    public static func target(for source: URL, in folder: URL) -> URL {
        folder.appendingPathComponent(source.lastPathComponent)
    }

    /// Where a move actually puts the file: inside the shooting-day folder when the name carries a date.
    ///
    /// An offload has filed `260622_143012_…` into `20260622/` since it was written, but a move into the
    /// archive dropped the file beside those folders — which is why offloaded clips arrived in the vault
    /// loose next to the dated folders the owner had made. One rule, used by both.
    public static func filedTarget(for source: URL, in folder: URL, organiseByDate: Bool, day: String?) -> URL {
        let resolved = day ?? DateFolderOrganiser.folderName(forFileName: source.lastPathComponent)
        guard organiseByDate, let resolved else {
            return target(for: source, in: folder)
        }
        let dir = folder.appendingPathComponent(resolved, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(source.lastPathComponent)
    }

    /// Where a cross-volume copy is written before it is verified. Same directory as the target, so the
    /// final publish is a rename within one volume. Hidden and not ending in `.mcraw`, so a scan that runs
    /// mid-copy (it skips hidden files and matches on the extension) never indexes a partial file.
    public static func temporary(for target: URL, token: String = UUID().uuidString) -> URL {
        target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).mcvault-partial-\(token.prefix(8))")
    }

    public static func isTemporary(_ name: String) -> Bool {
        name.hasPrefix(".") && name.contains(".mcvault-partial-")
    }

    /// Case-insensitive key for "is this name already taken in the batch": APFS and HFS+ volumes are
    /// case-insensitive by default, so `A.mcraw` and `a.mcraw` collide.
    public static func collisionKey(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }
}

// MARK: - File primitive

public struct FileStamp: Codable, Equatable, Sendable {
    public var size: Int64
    public var mtime: Double

    public static func of(_ path: String) -> FileStamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return FileStamp(size: (a[.size] as? NSNumber)?.int64Value ?? 0,
                         mtime: (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }
}

public enum MoveError: Error, CustomStringConvertible, Equatable {
    case collision(String)
    case verify(String)
    case io(String)

    public var description: String {
        switch self {
        case .collision(let s), .verify(let s), .io(let s): return s
        }
    }
}

/// Moves and copies that never overwrite and never leave the only copy of a clip under a temporary name.
public enum SafeFile {
    public static let defaultHashLimit: Int64 = 2 << 30   // 2 GiB: hash the whole read-back below this

    /// Move `source` to `target` (which must not exist). Returns the stamp of the file at `target`.
    @discardableResult
    public static func move(_ source: URL, to target: URL, strategy: MoveStrategy,
                            hashLimit: Int64 = defaultHashLimit,
                            progress: ((Int64, Int64) -> Void)? = nil) throws -> FileStamp {
        switch strategy {
        case .rename:
            switch renameExclusive(source.path, target.path) {
            case 0:
                break
            case EXDEV:
                // The volume test said "same", the kernel disagrees. The kernel is right.
                return try move(source, to: target, strategy: .copyVerifyDelete, hashLimit: hashLimit, progress: progress)
            case EEXIST:
                throw MoveError.collision("\(target.lastPathComponent) already exists in \(target.deletingLastPathComponent().path)")
            case let e:
                throw MoveError.io("rename failed: \(String(cString: strerror(e)))")
            }
        case .copyVerifyDelete:
            try copyVerified(source, to: target, hashLimit: hashLimit, progress: progress)
            // The verified copy is already published under its real name. Only now does the source go; if it
            // cannot, the copy is withdrawn so the move is all-or-nothing rather than a silent duplicate.
            if unlink(source.path) != 0 {
                let why = String(cString: strerror(errno))
                unlink(target.path)
                throw MoveError.io("could not remove the source (\(why)); the copy was withdrawn, nothing moved")
            }
        }
        guard let stamp = FileStamp.of(target.path) else { throw MoveError.io("moved file not found at \(target.path)") }
        return stamp
    }

    /// Copy to a temporary name beside `target`, flush, verify, then publish with a no-clobber rename.
    /// The source is untouched. On any failure the temporary file is removed and `target` never appears.
    public static func copyVerified(_ source: URL, to target: URL, hashLimit: Int64 = defaultHashLimit,
                                    progress: ((Int64, Int64) -> Void)? = nil) throws {
        guard let before = FileStamp.of(source.path) else { throw MoveError.io("source missing: \(source.path)") }
        if FileManager.default.fileExists(atPath: target.path) {
            throw MoveError.collision("\(target.lastPathComponent) already exists in \(target.deletingLastPathComponent().path)")
        }
        let temp = MoveNaming.temporary(for: target)
        var published = false
        defer { if !published { unlink(temp.path) } }

        let sourceDigest = try streamCopy(from: source.path, to: temp.path, total: before.size, progress: progress)

        // Same timestamps and permissions as the source, so "modified since" checks and mtime sorting hold.
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: before.mtime)],
                                               ofItemAtPath: temp.path)
        if let perms = (try? FileManager.default.attributesOfItem(atPath: source.path))?[.posixPermissions] {
            try? FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: temp.path)
        }

        // Verify: the source did not change underneath us, the size matches, and the bytes match.
        guard FileStamp.of(source.path) == before else {
            throw MoveError.verify("the source changed while it was being copied")
        }
        guard let copied = FileStamp.of(temp.path), copied.size == before.size else {
            throw MoveError.verify("size mismatch after copy (\(FileStamp.of(temp.path)?.size ?? -1) of \(before.size) bytes)")
        }
        if before.size <= hashLimit {
            let back = try digest(of: temp.path)
            guard back == sourceDigest else { throw MoveError.verify("md5 mismatch after copy") }
        } else {
            try compareSamples(source.path, temp.path, size: before.size)
        }

        switch renameExclusive(temp.path, target.path) {
        case 0: published = true
        case EEXIST:
            throw MoveError.collision("\(target.lastPathComponent) appeared in \(target.deletingLastPathComponent().path) during the copy")
        case let e: throw MoveError.io("publish failed: \(String(cString: strerror(e)))")
        }
    }

    /// True only when both files are the same size and have the same bytes. Both stamps are checked again
    /// after the read, so a file edited during verification is not accepted as a duplicate. This is used
    /// before a move deletes a source whose destination already exists; a false positive would be data loss.
    public static func identical(_ a: URL, _ b: URL) throws -> Bool {
        guard let beforeA = FileStamp.of(a.path), let beforeB = FileStamp.of(b.path),
              beforeA.size == beforeB.size else { return false }
        let digestA = try digest(of: a.path)
        let digestB = try digest(of: b.path)
        guard FileStamp.of(a.path) == beforeA, FileStamp.of(b.path) == beforeB else {
            throw MoveError.verify("a file changed while checking whether the destination already had it")
        }
        return digestA == digestB
    }

    /// `rename` that refuses to replace an existing file. Atomic on APFS/HFS+ via RENAME_EXCL; on
    /// filesystems without it (some exFAT/SMB) falls back to check-then-rename. Returns 0 or an errno.
    static func renameExclusive(_ from: String, _ to: String) -> Int32 {
        if renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let e = errno
        guard e == ENOTSUP || e == EINVAL else { return e }
        if FileManager.default.fileExists(atPath: to) { return EEXIST }
        return rename(from, to) == 0 ? 0 : errno
    }

    private static let chunk = 8 << 20

    private static func streamCopy(from src: String, to dst: String, total: Int64,
                                   progress: ((Int64, Int64) -> Void)?) throws -> Insecure.MD5Digest {
        let inFD = open(src, O_RDONLY)
        guard inFD >= 0 else { throw MoveError.io("open source: \(String(cString: strerror(errno)))") }
        defer { close(inFD) }
        let outFD = open(dst, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard outFD >= 0 else { throw MoveError.io("create \(dst): \(String(cString: strerror(errno)))") }
        defer { close(outFD) }
        // Keep a multi-gigabyte copy out of the buffer cache, so the read-back below comes off the disk.
        _ = fcntl(inFD, F_NOCACHE, 1)
        _ = fcntl(outFD, F_NOCACHE, 1)

        var md5 = Insecure.MD5()
        var buffer = [UInt8](repeating: 0, count: chunk)
        var done: Int64 = 0
        while true {
            let n = buffer.withUnsafeMutableBytes { read(inFD, $0.baseAddress, chunk) }
            if n < 0 { throw MoveError.io("read: \(String(cString: strerror(errno)))") }
            if n == 0 { break }
            try buffer.withUnsafeBytes { raw in
                let slice = UnsafeRawBufferPointer(rebasing: raw[0..<n])
                md5.update(bufferPointer: slice)
                var off = 0
                while off < n {
                    let w = write(outFD, slice.baseAddress! + off, n - off)
                    if w < 0 { throw MoveError.io("write: \(String(cString: strerror(errno)))") }
                    off += w
                }
            }
            done += Int64(n)
            progress?(done, total)
        }
        // On removable disks a plain fsync stops at the drive's cache; F_FULLFSYNC asks the drive to flush.
        if fcntl(outFD, F_FULLFSYNC) != 0, fsync(outFD) != 0 {
            throw MoveError.io("flush: \(String(cString: strerror(errno)))")
        }
        return md5.finalize()
    }

    static func digest(of path: String) throws -> Insecure.MD5Digest {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw MoveError.io("open \(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var md5 = Insecure.MD5()
        var buffer = [UInt8](repeating: 0, count: chunk)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunk) }
            if n < 0 { throw MoveError.io("read back: \(String(cString: strerror(errno)))") }
            if n == 0 { break }
            buffer.withUnsafeBytes { md5.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        }
        return md5.finalize()
    }

    /// Above the hash limit, compare head, middle and tail byte for byte instead of re-reading everything.
    private static func compareSamples(_ a: String, _ b: String, size: Int64) throws {
        guard let ha = FileHandle(forReadingAtPath: a), let hb = FileHandle(forReadingAtPath: b) else {
            throw MoveError.io("cannot reopen for verification")
        }
        defer { try? ha.close(); try? hb.close() }
        let span: Int64 = 4 << 20
        for offset in [0, max(0, size / 2 - span / 2), max(0, size - span)] {
            try ha.seek(toOffset: UInt64(offset)); try hb.seek(toOffset: UInt64(offset))
            guard try ha.read(upToCount: Int(span)) == hb.read(upToCount: Int(span)) else {
                throw MoveError.verify("content mismatch at offset \(offset)")
            }
        }
    }

    /// iCloud/File Provider placeholders carry SF_DATALESS: reading them triggers a download.
    public static func isDataless(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_flags & 0x4000_0000) != 0   // SF_DATALESS
    }
}

// MARK: - Journal

/// The last move batch, so it can be undone. One level only: a new batch that moves anything replaces it.
public struct MoveJournal: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var clipId: Int64
        public var from: String
        public var to: String
        /// The file as it was left at `to`. Undo skips it if it no longer matches.
        public var stamp: FileStamp
        /// "copy" when the batch created `to` rather than moving a file into it. "dedupe" when the
        /// destination already existed and undo must copy it back instead of removing it. Absent in
        /// journals written before copying existed, which were all moves.
        public var kind: String?
        /// The source's stamp before a dedupe. Undo restores its modification time; the destination's
        /// stamp is the one in `stamp` and is what proves the destination has not been edited since.
        public var fromStamp: FileStamp?
        /// A file that went along with a clip (`ClipCompanions`). It has no row in the catalogue.
        public var companion: Bool?

        public init(clipId: Int64, from: String, to: String, stamp: FileStamp, kind: String? = nil,
                    fromStamp: FileStamp? = nil, companion: Bool? = nil) {
            self.clipId = clipId; self.from = from; self.to = to; self.stamp = stamp
            self.kind = kind; self.fromStamp = fromStamp; self.companion = companion
        }
    }

    public var version = 1
    public var createdAt: Double
    public var destination: String
    public var entries: [Entry]

    public init(createdAt: Double = Date().timeIntervalSince1970, destination: String, entries: [Entry] = []) {
        self.createdAt = createdAt; self.destination = destination; self.entries = entries
    }

    public static var defaultURL: URL {
        URL(fileURLWithPath: NSString(string: "~/.mcvault/moves.json").expandingTildeInPath)
    }

    public static func load(from url: URL) throws -> MoveJournal? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(MoveJournal.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    public static func clear(at url: URL) { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Service

public enum ClipMover {
    /// What the mover may assume about the world. Defaults are the real system; tests and the self-test
    /// swap in their own.
    public struct Environment: @unchecked Sendable {
        public var sameVolume: VolumeTest = Volumes.system
        public var hashLimit: Int64 = SafeFile.defaultHashLimit
        public var journalURL: URL = MoveJournal.defaultURL
        public var fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
        public var isDataless: (String) -> Bool = SafeFile.isDataless
        /// How a copied file is indexed. Tests replace it, so a copy can be exercised on plain files.
        public var index: (URL) throws -> Catalog.IndexResult = { try Scanner.indexOne(url: $0) }
        /// File stems (name without extension) currently served as live DNG mounts.
        public var mountedStems: () -> Set<String> = {
            Set(((try? MountRegistry.list(catalog: nil)) ?? []).filter(\.live).map(\.displayName))
        }

        public init() {}
    }

    public enum Decision: Equatable, Sendable {
        case move(target: URL, strategy: MoveStrategy)
        /// The destination already has this clip. A move verifies the two files are identical and removes
        /// the source, leaving the existing destination alone; a copy only skips it.
        case keepDestination(target: URL)
        case skip(String)
        case refuse(String)
    }

    public struct Planned: Sendable {
        public let clipId: Int64
        public let source: URL
        public let decision: Decision
        public var name: String { source.lastPathComponent }
    }

    public struct Progress: Sendable, Equatable {
        public var index: Int          // 1-based clip being processed
        public var total: Int
        public var name: String
        public var fileFraction: Double
        /// Bytes of the current file written so far, and its size.
        public var fileBytes: Int64
        public var fileTotal: Int64
        /// Bytes of the batch's files finished before this one (landed, or given up on), and the whole
        /// batch's bytes: every file the plan means to write. Skipped files are in neither.
        public var doneBytes: Int64
        public var totalBytes: Int64
        /// Bytes actually streamed so far, the current file included. A same-volume move is a rename and
        /// streams nothing, which is why this is not `doneBytes + fileBytes`: a transfer rate is measured
        /// on this, so a rename never reads as terabytes a second.
        public var copiedBytes: Int64

        public init(index: Int, total: Int, name: String, fileFraction: Double,
                    fileBytes: Int64 = 0, fileTotal: Int64 = 0, doneBytes: Int64 = 0, totalBytes: Int64 = 0,
                    copiedBytes: Int64 = 0) {
            self.index = index; self.total = total; self.name = name; self.fileFraction = fileFraction
            self.fileBytes = fileBytes; self.fileTotal = fileTotal
            self.doneBytes = doneBytes; self.totalBytes = totalBytes; self.copiedBytes = copiedBytes
        }

        /// The batch's bytes so far: finished files plus the part of this one already written.
        public var batchBytes: Int64 { doneBytes + fileBytes }

        /// How far through the batch: by bytes when the batch has any, else by clip count.
        public var batchFraction: Double {
            if totalBytes > 0 { return min(1, Double(batchBytes) / Double(totalBytes)) }
            return total == 0 ? 0 : (Double(max(0, index - 1)) + fileFraction) / Double(total)
        }
    }

    /// The batch's running byte counts, kept in one place so every loop reports them the same way.
    struct ByteTally {
        let total: Int
        let totalBytes: Int64
        var doneBytes: Int64 = 0
        var copiedBefore: Int64 = 0

        init(total: Int, totalBytes: Int64) { self.total = total; self.totalBytes = totalBytes }

        func progress(_ index: Int, _ name: String, fileBytes: Int64, fileTotal: Int64,
                      streamed: Int64 = 0) -> Progress {
            Progress(index: index, total: total, name: name,
                     fileFraction: fileTotal > 0 ? Double(fileBytes) / Double(fileTotal) : 0,
                     fileBytes: fileBytes, fileTotal: fileTotal, doneBytes: doneBytes, totalBytes: totalBytes,
                     copiedBytes: copiedBefore + streamed)
        }

        /// The tick after a file ends: its bytes are in `doneBytes`, and `fileFraction` is 1 so a throttle
        /// that lets every file's end through lets this one through too.
        func finished(_ index: Int, _ name: String, fileTotal: Int64) -> Progress {
            var p = progress(index, name, fileBytes: 0, fileTotal: fileTotal)
            p.fileFraction = 1
            return p
        }

        /// A file is finished: it counts as done, and whatever of it was streamed counts as copied.
        mutating func finish(size: Int64, streamed: Int64) {
            doneBytes += size
            copiedBefore += streamed
        }
    }

    /// Reads the bytes a stream callback reports, so a finished file can say how much it streamed.
    final class StreamCounter: @unchecked Sendable {
        var bytes: Int64 = 0
    }

    public struct Outcome: Sendable {
        public enum Kind: Sendable, Equatable { case moved(to: String), skipped(String), failed(String), refused(String) }
        public let clipId: Int64
        public let name: String
        public let kind: Kind

        public init(clipId: Int64, name: String, kind: Kind) {
            self.clipId = clipId; self.name = name; self.kind = kind
        }
    }

    public struct Report: Sendable {
        public var title: String
        public var outcomes: [Outcome] = []
        /// MotionCam files that went with their clips. Ones that could not are in `outcomes`.
        public var along: [Outcome] = []
        /// True when the batch was refused outright and nothing was touched.
        public var refused = false
        /// "moved", or "copied" for an import, which leaves its sources in place.
        public var verb = "moved"
        /// The batch in bytes, as its last `Progress` said: what the plan meant to write, what was finished,
        /// and what was actually streamed (zero for a batch of same-volume renames). Set when the batch ends,
        /// so a summary never depends on a progress tick that was throttled away.
        public var totalBytes: Int64 = 0
        public var doneBytes: Int64 = 0
        public var copiedBytes: Int64 = 0

        mutating func record(_ tally: ByteTally, landed: Int64) {
            totalBytes = tally.totalBytes
            doneBytes = landed
            copiedBytes = tally.copiedBefore
        }

        public init(title: String, outcomes: [Outcome] = [], refused: Bool = false) {
            self.title = title; self.outcomes = outcomes; self.refused = refused
        }

        public var moved: [Outcome] { outcomes.filter { if case .moved = $0.kind { true } else { false } } }
        public var skipped: [Outcome] { outcomes.filter { if case .skipped = $0.kind { true } else { false } } }
        public var failed: [Outcome] { outcomes.filter { if case .failed = $0.kind { true } else { false } } }
        public var refusals: [Outcome] { outcomes.filter { if case .refused = $0.kind { true } else { false } } }

        public var summary: String {
            refused ? "\(title): refused, nothing \(verb) (\(refusals.count) unsafe)"
                    : "\(title): \(verb) \(moved.count), skipped \(skipped.count), failed \(failed.count)"
                        + (along.isEmpty ? "" : ", with \(along.count) MotionCam file\(along.count == 1 ? "" : "s")")
        }

        public var lines: [String] {
            (outcomes + along).map { o in
                switch o.kind {
                case .moved(let to): return "\(verb.padding(toLength: 8, withPad: " ", startingAt: 0)) \(o.name) → \(to)"
                case .skipped(let r): return "skipped  \(o.name): \(r)"
                case .failed(let r): return "failed   \(o.name): \(r)"
                case .refused(let r): return "refused  \(o.name): \(r)"
                }
            }
        }
    }

    // MARK: plan

    /// Decide every clip before anything is touched. Unsafe cases are refusals and block the whole batch;
    /// name collisions are skips and only drop that clip. An existing destination on a move becomes a
    /// verified dedupe; on a copy it stays a skip.
    public static func plan(_ clips: [Clip], to folder: URL, organiseByDate: Bool = true,
                            env: Environment, forCopy: Bool = false) -> [Planned] {
        let mounted = env.mountedStems()
        let folderKey = Volumes.canonicalPath(folder)
        var claimed = Set<String>()
        return clips.map { clip in
            let source = URL(fileURLWithPath: clip.path)
            let stem = source.deletingPathExtension().lastPathComponent
            // A named date wins (RAW `260622…`, DirectLog `20260627…`); MLV names carry none, so fall back to
            // the clip's own date. Without this an MLV move landed loose beside the dated folders.
            let day = DateFolderOrganiser.folderName(forFileName: source.lastPathComponent)
                ?? DateFolderOrganiser.folderName(forTimestamp: clip.shotAt ?? clip.mtime)
            let target = MoveNaming.filedTarget(for: source, in: folder, organiseByDate: organiseByDate,
                                                day: day)
            let decision: Decision
            if mounted.contains(stem) {
                decision = .refuse("mounted as a DNG sequence; unmount it first")
            } else if !clip.present {
                decision = .refuse("not in the library as a file: marked missing, or its disk is detached")
            } else if !env.fileExists(clip.path) {
                decision = .refuse("file is missing at \(clip.path)")
            } else if env.isDataless(clip.path) {
                decision = .refuse("cloud placeholder with no local data; download it first")
            } else if Volumes.canonicalPath(source.deletingLastPathComponent()).lowercased() == folderKey.lowercased() {
                // A move onto itself is a mistake worth stopping; a copy into the folder it already lives in
                // is a duplicate, and only that clip drops out.
                decision = forCopy
                    ? .skip("already in \(folder.lastPathComponent)")
                    : .refuse("already in \(folder.lastPathComponent); that would move the file onto itself")
            } else if claimed.contains(MoveNaming.collisionKey(target)) {
                decision = .skip("another selected clip is also named \(target.lastPathComponent)")
            } else if env.fileExists(target.path) {
                if forCopy {
                    decision = .skip("\(target.lastPathComponent) already exists in \(folder.lastPathComponent)")
                } else if env.isDataless(target.path) {
                    decision = .skip("destination is a cloud placeholder; source kept")
                } else {
                    // A move removes the source only after byte-for-byte verification. Keeping the
                    // destination is the point: this is a duplicate, not a replacement.
                    claimed.insert(MoveNaming.collisionKey(target))
                    decision = .keepDestination(target: target)
                }
            } else {
                claimed.insert(MoveNaming.collisionKey(target))
                decision = .move(target: target,
                                 strategy: MoveStrategy.decide(source: source, destinationFolder: folder,
                                                               sameVolume: env.sameVolume))
            }
            return Planned(clipId: clip.id, source: source, decision: decision)
        }
    }

    /// What a planned clip adds to the batch's bytes: its file's size when it will be written, nothing when
    /// it is skipped or refused.
    static func plannedSize(_ p: Planned) -> Int64 {
        guard case .move = p.decision else { return 0 }
        return FileStamp.of(p.source.path)?.size ?? 0
    }

    // MARK: move

    public static func move(clipIds: [Int64], to folder: URL, catalog: Catalog,
                            organiseByDate: Bool = true, along: ClipCompanions = [], env: Environment = Environment(),
                            progress: ((Progress) -> Void)? = nil) -> Report {
        var report = Report(title: "Move to \(folder.lastPathComponent)")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            report.refused = true
            report.outcomes = [Outcome(clipId: 0, name: folder.path, kind: .refused("destination is not a folder"))]
            return report
        }
        let clips = clipIds.compactMap { try? catalog.clip(id: $0) }
        let planned = plan(clips, to: folder, env: env)

        if planned.contains(where: { if case .refuse = $0.decision { true } else { false } }) {
            report.refused = true
            report.outcomes = planned.compactMap { p in
                if case .refuse(let why) = p.decision { return Outcome(clipId: p.clipId, name: p.name, kind: .refused(why)) }
                return nil
            }
            return report
        }

        var journal = MoveJournal(destination: folder.path)
        let sizes = planned.map(Self.plannedSize), companions = Companions(along, of: planned)
        var tally = ByteTally(total: planned.count, totalBytes: sizes.reduce(0, +) + companions.bytes)
        var landed: Int64 = 0
        for (i, p) in planned.enumerated() {
            let size = sizes[i], before = journal.entries.count
            defer {
                companions.carry(p, beside: journal.entries.count > before ? URL(fileURLWithPath: journal.entries[before].to) : nil,
                                 copying: false, index: i + 1, env: env, tally: &tally, landed: &landed,
                                 journal: &journal, report: &report, progress: progress)
            }
            progress?(tally.progress(i + 1, p.name, fileBytes: 0, fileTotal: size))
            if case let .keepDestination(target) = p.decision {
                // The destination was already there. Delete the source only when the two files are
                // byte-for-byte identical; a different file at the destination is never overwritten or
                // used as an excuse to delete the only other copy.
                do {
                    guard try SafeFile.identical(p.source, target) else {
                        report.outcomes.append(Outcome(clipId: p.clipId, name: p.name,
                            kind: .skipped("destination has different bytes; source kept")))
                        tally.finish(size: size, streamed: 0)
                        progress?(tally.finished(i + 1, p.name, fileTotal: size))
                        continue
                    }
                    guard let stamp = FileStamp.of(target.path) else {
                        throw MoveError.io("destination disappeared while checking it: \(target.path)")
                    }
                    let sourceStamp = FileStamp.of(p.source.path)
                    if unlink(p.source.path) != 0 {
                        throw MoveError.io("could not remove the source (\(String(cString: strerror(errno)))); destination kept")
                    }
                    // The existing destination is the file now; the source row adopts it and any row
                    // already at that path is folded in. Undo copies it back rather than deleting it.
                    journal.entries.append(.init(clipId: p.clipId, from: p.source.path, to: target.path,
                                                 stamp: stamp, kind: "dedupe", fromStamp: sourceStamp))
                    try? journal.save(to: env.journalURL)
                    do {
                        try catalog.relocate(clipId: p.clipId, to: target.path,
                                             volume: Scanner.volumeName(for: target.path),
                                             fileSize: stamp.size, mtime: stamp.mtime)
                        report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .moved(to: target.path)))
                    } catch {
                        report.outcomes.append(Outcome(clipId: p.clipId, name: p.name,
                            kind: .failed("source removed; destination is at \(target.path), but the catalogue was not updated (\(error))")))
                    }
                } catch let e as MoveError {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed(e.description)))
                } catch {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed("\(error)")))
                }
                tally.finish(size: size, streamed: 0)
                progress?(tally.finished(i + 1, p.name, fileTotal: size))
                continue
            }
            guard case let .move(target, strategy) = p.decision else {
                if case .skip(let why) = p.decision {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .skipped(why)))
                }
                continue
            }
            let streamed = StreamCounter()
            defer {
                tally.finish(size: size, streamed: streamed.bytes)
                progress?(tally.finished(i + 1, p.name, fileTotal: size))
            }
            do {
                let t = tally
                let stamp = try SafeFile.move(p.source, to: target, strategy: strategy, hashLimit: env.hashLimit) { done, total in
                    streamed.bytes = done
                    progress?(t.progress(i + 1, p.name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                }
                landed += size
                // The journal is written before the catalogue so a crash between the two still leaves a
                // record of where the file went.
                journal.entries.append(.init(clipId: p.clipId, from: p.source.path, to: target.path, stamp: stamp))
                try? journal.save(to: env.journalURL)
                do {
                    try catalog.relocate(clipId: p.clipId, to: target.path, volume: Scanner.volumeName(for: target.path),
                                         fileSize: stamp.size, mtime: stamp.mtime)
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .moved(to: target.path)))
                } catch {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name,
                        kind: .failed("file moved to \(target.path) but the catalogue was not updated (\(error)); undo will bring it back")))
                }
            } catch let e as MoveError {
                if case .collision(let why) = e {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .skipped(why)))
                } else {
                    report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed(e.description)))
                }
            } catch {
                report.outcomes.append(Outcome(clipId: p.clipId, name: p.name, kind: .failed("\(error)")))
            }
        }
        report.record(tally, landed: landed)
        return report
    }

    // MARK: undo

    /// Reverse the last batch, newest first. Files that were modified or removed since are skipped and the
    /// entry dropped; entries that fail for a reason that may pass (a detached disk) stay in the journal.
    public static func undoLast(catalog: Catalog, env: Environment = Environment(),
                                progress: ((Progress) -> Void)? = nil) -> Report {
        var report = Report(title: "Undo move")
        guard let journal = (try? MoveJournal.load(from: env.journalURL)) ?? nil, !journal.entries.isEmpty else {
            report.title = "Undo move: nothing to undo"
            return report
        }
        // Undoing a copy removes the files the batch created; undoing a move puts the files back.
        if journal.entries.contains(where: { $0.kind == "copy" }) {
            report.title = "Undo copy"
            report.verb = "removed"
        }
        let mounted = env.mountedStems()
        var keep: [MoveJournal.Entry] = []
        let entries = Array(journal.entries.reversed())
        // Undo cannot know in advance which entries it will skip, so every entry counts towards the batch
        // and is "done" when its turn ends, whatever happened to it.
        var tally = ByteTally(total: entries.count, totalBytes: entries.reduce(0) { $0 + $1.stamp.size })
        var landed: Int64 = 0
        for (i, e) in entries.enumerated() {
            let to = URL(fileURLWithPath: e.to), from = URL(fileURLWithPath: e.from)
            let name = to.lastPathComponent
            let size = e.stamp.size
            let streamed = StreamCounter()
            progress?(tally.progress(i + 1, name, fileBytes: 0, fileTotal: size))
            defer {
                tally.finish(size: size, streamed: streamed.bytes)
                progress?(tally.finished(i + 1, name, fileTotal: size))
            }
            func out(_ k: Outcome.Kind) {
                if case .moved = k { landed += size }
                let o = Outcome(clipId: e.clipId, name: name, kind: k)
                if e.companion == true, case .moved = k { report.along.append(o) } else { report.outcomes.append(o) }
            }

            guard env.fileExists(e.to), let now = FileStamp.of(e.to) else { out(.skipped("no longer at \(e.to)")); continue }
            guard now == e.stamp else {
                let why: String
                switch e.kind {
                case "copy": why = "modified since the copy, so it was left alone"
                case "dedupe": why = "destination modified since the source was removed"
                default: why = "modified since the move"
                }
                out(.skipped(why))
                continue
            }

            if e.kind == "copy" {
                // The copy is ours, but only as we left it: an edited duplicate is the person's work now.
                if mounted.contains(to.deletingPathExtension().lastPathComponent) {
                    keep.append(e); out(.failed("mounted as a DNG sequence; unmount it and undo again")); continue
                }
                do { try FileManager.default.removeItem(at: to) }
                catch { keep.append(e); out(.failed("could not remove \(e.to): \(error)")); continue }
                if e.companion != true { try? catalog.dropClipRow(e.clipId) }
                out(.moved(to: e.to))
                continue
            }
            if mounted.contains(to.deletingPathExtension().lastPathComponent) {
                keep.append(e); out(.failed("mounted as a DNG sequence; unmount it and undo again")); continue
            }
            if env.fileExists(e.from) { out(.skipped("a file already exists at \(e.from)")); continue }

            let folder = from.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: folder.path) {
                // Recreate a deleted folder, but never fabricate a /Volumes/<disk> path on the boot disk.
                let anchor = Volumes.nearestExisting(folder).path
                guard anchor != "/" && anchor != "/Volumes" else {
                    keep.append(e); out(.failed("the original disk is not attached")); continue
                }
                do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                catch { keep.append(e); out(.failed("cannot recreate \(folder.path): \(error)")); continue }
            }

            if e.kind == "dedupe" {
                // The destination predated the move, so undo must copy it back and leave it in place.
                do {
                    let t = tally
                    try SafeFile.copyVerified(to, to: from, hashLimit: env.hashLimit) { done, total in
                        streamed.bytes = done
                        progress?(t.progress(i + 1, name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                    }
                    if let original = e.fromStamp {
                        try? FileManager.default.setAttributes(
                            [.modificationDate: Date(timeIntervalSince1970: original.mtime)],
                            ofItemAtPath: from.path)
                    }
                    guard let restored = FileStamp.of(from.path) else {
                        throw MoveError.io("restored file not found at \(from.path)")
                    }
                    if (try? catalog.clip(id: e.clipId)) != nil {
                        try catalog.relocate(clipId: e.clipId, to: e.from,
                                             volume: Scanner.volumeName(for: e.from),
                                             fileSize: restored.size, mtime: restored.mtime)
                        out(.moved(to: e.from))
                    } else {
                        out(.failed("file restored to \(e.from), but its catalogue row is gone; rescan to index it"))
                    }
                } catch let err as MoveError {
                    if case .collision(let why) = err { out(.skipped(why)) } else { keep.append(e); out(.failed(err.description)) }
                } catch {
                    keep.append(e); out(.failed("\(error)"))
                }
                continue
            }

            do {
                let strategy = MoveStrategy.decide(source: to, destinationFolder: folder, sameVolume: env.sameVolume)
                let t = tally
                let stamp = try SafeFile.move(to, to: from, strategy: strategy, hashLimit: env.hashLimit) { done, total in
                    streamed.bytes = done
                    progress?(t.progress(i + 1, name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                }
                if e.companion == true {
                    out(.moved(to: e.from))
                } else if (try? catalog.clip(id: e.clipId)) != nil {
                    try catalog.relocate(clipId: e.clipId, to: e.from, volume: Scanner.volumeName(for: e.from),
                                         fileSize: stamp.size, mtime: stamp.mtime)
                    out(.moved(to: e.from))
                } else {
                    out(.failed("file restored to \(e.from), but its catalogue row is gone; rescan to index it"))
                }
            } catch let err as MoveError {
                if case .collision(let why) = err { out(.skipped(why)) } else { keep.append(e); out(.failed(err.description)) }
            } catch {
                keep.append(e); out(.failed("\(error)"))
            }
        }

        if keep.isEmpty { MoveJournal.clear(at: env.journalURL) }
        else {
            var rest = journal
            rest.entries = keep.reversed()
            try? rest.save(to: env.journalURL)
        }
        report.record(tally, landed: landed)
        return report
    }

    public static func canUndo(journalURL: URL = MoveJournal.defaultURL) -> Bool {
        ((try? MoveJournal.load(from: journalURL)) ?? nil).map { !$0.entries.isEmpty } ?? false
    }

    // MARK: import

    /// Copy `.mcraw` files dropped from Finder into `folder` (verified, no-clobber) and index them. Sources
    /// are left where they were. Files already in the catalogue are skipped.
    public static func importFiles(_ urls: [URL], into folder: URL, catalog: Catalog, env: Environment = Environment(),
                                   progress: ((Progress) -> Void)? = nil) -> Report {
        var report = Report(title: "Import into \(folder.lastPathComponent)")
        report.verb = "copied"
        let files = urls.filter { $0.pathExtension.lowercased() == "mcraw" }
        let sizes = files.map { FileStamp.of($0.path)?.size ?? 0 }
        var tally = ByteTally(total: files.count, totalBytes: sizes.reduce(0, +))
        var landed: Int64 = 0
        for (i, src) in files.enumerated() {
            let name = src.lastPathComponent
            let size = sizes[i]
            let streamed = StreamCounter()
            progress?(tally.progress(i + 1, name, fileBytes: 0, fileTotal: size))
            defer {
                tally.finish(size: size, streamed: streamed.bytes)
                progress?(tally.finished(i + 1, name, fileTotal: size))
            }
            func out(_ k: Outcome.Kind) {
                if case .moved = k { landed += size }
                report.outcomes.append(Outcome(clipId: 0, name: name, kind: k))
            }
            if (try? catalog.rowId(atPath: src.path)) != nil { out(.skipped("already in the catalogue")); continue }
            let target = MoveNaming.filedTarget(for: src, in: folder, organiseByDate: true, day: nil)
            if Volumes.canonicalPath(src) == Volumes.canonicalPath(target) { out(.skipped("already in that folder")); continue }
            do {
                let t = tally
                try SafeFile.copyVerified(src, to: target, hashLimit: env.hashLimit) { done, total in
                    streamed.bytes = done
                    progress?(t.progress(i + 1, name, fileBytes: done, fileTotal: max(total, size), streamed: done))
                }
                do {
                    try catalog.upsert(try Scanner.indexOne(url: target))
                    out(.moved(to: target.path))
                } catch {
                    out(.failed("copied to \(target.path) but could not index it: \(error)"))
                }
            } catch let e as MoveError {
                if case .collision(let why) = e { out(.skipped(why)) } else { out(.failed(e.description)) }
            } catch {
                out(.failed("\(error)"))
            }
        }
        report.record(tally, landed: landed)
        return report
    }
}
