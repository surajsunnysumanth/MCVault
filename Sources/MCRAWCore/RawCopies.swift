import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Recordings a folder holds more than once: the `.mcraw`, MotionCam's MOV with the same `.mcraw` inside, and the small
/// links that only point at one. Finds them, and compares a MOV with its RAW byte for byte before either is let go.
/// Nothing here removes a file.
public enum RawCopies {
    public struct Link: Sendable, Equatable {
        public enum Misfit: Sendable { case gone, different }
        public let path: String
        public let bytes: Int64
        /// Why it opens nothing: its RAW is not there, or is another recording now (trimmed, say). Nil when it fits, and
        /// when its RAW may be on a drive that is not connected.
        public let misfit: Misfit?
    }

    /// One recording and what stands for it, all in one folder.
    public struct Group: Sendable, Equatable {
        public let raw: String?
        public let rawBytes: Int64
        public let movie: MotionCamMovie?
        public let movieBytes: Int64
        public let links: [Link]

        /// Both are here and the RAW inside the MOV is as long as the one outside.
        public var isPair: Bool { raw != nil && movie?.payload.map { $0.upperBound - $0.lowerBound } == rawBytes }
        /// Both are here, and are not the same recording.
        public var differs: Bool { raw != nil && movie != nil && !isPair }
    }

    /// Every recording at or under `folders` that has a MOV or a link, by name. Reads names and the ends of the MOVs.
    public static func survey(under folders: [URL], stop: () -> Bool = { false }) -> [Group] {
        var all: Set<String> = []
        for root in folders {
            all.insert(root.path)
            let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let url = walk?.nextObject() as? URL {
                if stop() { return [] }
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { all.insert(url.path) }
            }
        }
        return all.sorted().flatMap { stop() ? [] : read(folder: $0, only: nil) }
    }

    /// The same for these `.mcraw` files alone.
    public static func survey(raws paths: [String]) -> [Group] {
        Dictionary(grouping: paths) { ($0 as NSString).deletingLastPathComponent }.sorted { $0.key < $1.key }.flatMap { folder, raws in
            read(folder: folder, only: Set(raws.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }))
        }
    }

    private static func read(folder: String, only: Set<String>?) -> [Group] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        var raws: [String: String] = [:], movies: [String: [MotionCamMovie]] = [:]
        for name in names {
            let path = (folder as NSString).appendingPathComponent(name)
            if (name as NSString).pathExtension.lowercased() == "mcraw" {
                raws[(name as NSString).deletingPathExtension.lowercased()] = path
            } else if let stem = MotionCamMovie.rawStem(filename: name)?.lowercased(), only?.contains(stem) ?? true,
                      let movie = MotionCamMovie.read(url: URL(fileURLWithPath: path)) {
                movies[stem, default: []].append(movie)
            }
        }
        return movies.sorted { $0.key < $1.key }.map { stem, found in
            let raw = raws[stem], movie = found.first { $0.kind == .container }
            return Group(raw: raw, rawBytes: raw.map(size) ?? 0, movie: movie, movieBytes: movie.map { size($0.path) } ?? 0,
                         links: found.filter { $0.kind == .link }.map { Link(path: $0.path, bytes: size($0.path), misfit: misfit($0, beside: raw)) })
        }
    }

    /// The plug-in looks where the link says and beside it.
    private static func misfit(_ link: MotionCamMovie, beside raw: String?) -> Link.Misfit? {
        guard let want = link.rawBytes else { return nil }
        let named = link.rawPath.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        let there = [raw, named].compactMap { $0 }
        if there.contains(where: { size($0) == want }) { return nil }
        if !there.isEmpty { return .different }
        if let parts = link.rawPath?.split(separator: "/"), parts.count > 2, parts[0] == "Volumes",
           !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") { return nil }
        return .gone
    }

    private static func size(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    public enum Failure: LocalizedError, Equatable {
        case different, changed, cancelled
        public var errorDescription: String? {
            switch self {
            case .different: "The MOV holds different data."
            case .changed: "A file changed while it was being compared."
            case .cancelled: "Comparing was stopped."
            }
        }
    }

    /// Reads all of both and throws unless the RAW inside `movie` is `raw`, byte for byte, and neither changed meanwhile.
    /// `progress` gets the bytes of the RAW compared so far and returns false to stop.
    public static func compare(raw: URL, movie: MotionCamMovie, progress: (Int64) -> Bool = { _ in true }) throws {
        guard let payload = movie.payload else { throw Failure.different }
        let box = URL(fileURLWithPath: movie.path), before = try (FileOps.identity(of: raw), FileOps.identity(of: box))
        let a = try FileHandle(forReadingFrom: raw), b = try FileHandle(forReadingFrom: box)
        defer { try? a.close(); try? b.close() }
        // From the disk itself, and without pushing everything else out of memory.
        _ = fcntl(a.fileDescriptor, F_NOCACHE, 1); _ = fcntl(b.fileDescriptor, F_NOCACHE, 1)
        guard try a.seekToEnd() == UInt64(payload.upperBound - payload.lowerBound) else { throw Failure.different }
        try a.seek(toOffset: 0); try b.seek(toOffset: UInt64(payload.lowerBound))
        var left = payload.upperBound - payload.lowerBound, done: Int64 = 0
        while left > 0 {
            guard progress(done) else { throw Failure.cancelled }
            let n = Int(min(left, 16 << 20))
            let same = try autoreleasepool { () -> Bool in
                guard let x = try a.read(upToCount: n), let y = try b.read(upToCount: n), x.count == n else { return false }
                return x == y
            }
            guard same else { throw Failure.different }
            left -= Int64(n); done += Int64(n)
        }
        _ = progress(done)
        guard try FileOps.identity(of: raw) == before.0, try FileOps.identity(of: box) == before.1 else { throw Failure.changed }
    }
}

extension Catalog {
    public func clip(path: String) throws -> Clip? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM clips WHERE path = ?", -1, &st, nil) == SQLITE_OK else { throw Err.prepare("clip by path") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, path, -1, transient)
        return sqlite3_step(st) == SQLITE_ROW ? try clip(id: sqlite3_column_int64(st, 0)) : nil
    }

    /// Lists a file that came back from the Trash. A MotionCam movie beside its RAW is not a clip of its own; and when a RAW
    /// comes back to its MOV, it is the clip again, with what was set on the MOV meanwhile.
    public func takeBack(_ url: URL) throws {
        if MotionCamMovie.rawStem(filename: url.lastPathComponent) != nil {
            if MotionCamMovie.hasRawBeside(url) || MotionCamMovie.read(url: url)?.kind != .container { return }
        }
        if url.pathExtension.lowercased() == "mcraw", let movie = MotionCamMovie.companions(ofRaw: [url.path])[url.path], movie.kind == .container,
           let row = try clip(path: movie.path) {
            try addCopy(url, of: row)
            try forget(clipId: row.id)
        } else {
            try upsert(Scanner.indexOne(url: url))
        }
    }
}
