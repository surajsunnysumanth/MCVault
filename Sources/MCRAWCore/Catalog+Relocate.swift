import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Everything on a clip row the user made rather than the scanner derived. These must follow a clip
/// when its file moves; a delete-and-rescan would start them from zero.
public struct ClipAnnotations: Codable, Equatable, Sendable {
    public var rating = 0
    public var flag = 0
    public var label: String?
    public var tags: String?
    public var notes: String?
    /// Rotation baked into the poster file `thumbs/<id>.jpg`. Belongs to the poster, so it follows the id.
    public var rotation = 0
    public var rotationOverride: Int?

    public init(rating: Int = 0, flag: Int = 0, label: String? = nil, tags: String? = nil,
                notes: String? = nil, rotation: Int = 0, rotationOverride: Int? = nil) {
        self.rating = rating; self.flag = flag; self.label = label; self.tags = tags
        self.notes = notes; self.rotation = rotation; self.rotationOverride = rotationOverride
    }

    /// True when nothing here was set by the user.
    public var isEmpty: Bool {
        rating == 0 && flag == 0 && (label ?? "").isEmpty && TagList.normalised(tags).isEmpty
            && (notes ?? "").isEmpty && rotationOverride == nil
    }

    /// Merge two rows that turn out to be the same clip. `self` is the row being kept and wins wherever it
    /// holds a value; `other` only fills what `self` left unset, and tags are the union of both. `rotation`
    /// always stays with `self`, because it describes `self`'s poster file.
    public func filling(from other: ClipAnnotations) -> ClipAnnotations {
        var out = self
        if out.rating == 0 { out.rating = other.rating }
        if out.flag == 0 { out.flag = other.flag }
        if (out.label ?? "").isEmpty { out.label = other.label }
        if (out.notes ?? "").isEmpty { out.notes = other.notes }
        if out.rotationOverride == nil { out.rotationOverride = other.rotationOverride }
        var tags = TagList.normalised(tags)
        for t in TagList.normalised(other.tags) where !tags.contains(t) { tags.append(t) }
        out.tags = tags.isEmpty ? nil : tags.joined(separator: ",")
        return out
    }
}

extension Catalog {
    public func clip(id: Int64) throws -> Clip? {
        try find(where: "id = \(id)", order: "id", limit: 1).first
    }

    /// The row currently claiming `path`, if any.
    public func rowId(atPath path: String) throws -> Int64? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM clips WHERE path = ?", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("clip at path") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, path, -1, transient)
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : nil
    }

    public func annotations(clipId: Int64) throws -> ClipAnnotations? {
        var st: OpaquePointer?
        let sql = "SELECT rating, flag, label, tags, notes, rotation, rotation_override FROM clips WHERE id = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("annotations") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, clipId)
        guard sqlite3_step(st) == SQLITE_ROW else { return nil }
        func s(_ c: Int32) -> String? { sqlite3_column_text(st, c).map { String(cString: $0) } }
        return ClipAnnotations(
            rating: Int(sqlite3_column_int(st, 0)), flag: Int(sqlite3_column_int(st, 1)),
            label: s(2), tags: s(3), notes: s(4), rotation: Int(sqlite3_column_int(st, 5)),
            rotationOverride: sqlite3_column_type(st, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int(st, 6)))
    }

    public func setAnnotations(_ a: ClipAnnotations, clipId: Int64) throws {
        var st: OpaquePointer?
        let sql = """
        UPDATE clips SET rating = ?, flag = ?, label = ?, tags = ?, notes = ?, rotation = ?, rotation_override = ?
        WHERE id = ?
        """
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("set annotations") }
        defer { sqlite3_finalize(st) }
        func text(_ i: Int32, _ v: String?) {
            if let v { sqlite3_bind_text(st, i, v, -1, transient) } else { sqlite3_bind_null(st, i) }
        }
        sqlite3_bind_int(st, 1, Int32(a.rating))
        sqlite3_bind_int(st, 2, Int32(a.flag))
        text(3, a.label); text(4, a.tags); text(5, a.notes)
        sqlite3_bind_int(st, 6, Int32(a.rotation))
        if let r = a.rotationOverride { sqlite3_bind_int(st, 7, Int32(r)) } else { sqlite3_bind_null(st, 7) }
        sqlite3_bind_int64(st, 8, clipId)
        guard sqlite3_step(st) == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }

    /// Point an existing row at the file's new location. The row keeps its id, so its annotations, frame
    /// table and poster (`thumbs/<id>.jpg`) stay attached without being copied anywhere.
    ///
    /// If another row already claims `path` — a stale row for a file that has gone, or a row a rescan made
    /// after the file was moved outside the app — that row is folded into this one: its annotations fill
    /// whatever this row left unset, then it is deleted so the path ends up with exactly one row.
    /// Everything happens in one transaction.
    public func relocate(clipId: Int64, to path: String, volume: String, fileSize: Int64, mtime: Double) throws {
        try execRaw("BEGIN IMMEDIATE;")
        do {
            guard var mine = try annotations(clipId: clipId) else {
                throw Err.sql("no clip \(clipId) to relocate")
            }
            if let other = try rowId(atPath: path), other != clipId {
                if let theirs = try annotations(clipId: other) {
                    mine = mine.filling(from: theirs)
                    try setAnnotations(mine, clipId: clipId)
                }
                try deleteRow(other)
            }
            var st: OpaquePointer?
            let sql = "UPDATE clips SET path = ?, volume = ?, file_size = ?, mtime = ?, present = 1 WHERE id = ?"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("relocate") }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, path, -1, transient)
            sqlite3_bind_text(st, 2, volume, -1, transient)
            sqlite3_bind_int64(st, 3, fileSize)
            sqlite3_bind_double(st, 4, mtime)
            sqlite3_bind_int64(st, 5, clipId)
            guard sqlite3_step(st) == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
            try execRaw("COMMIT;")
        } catch {
            try? execRaw("ROLLBACK;")
            throw error
        }
    }

    /// Drop a row entirely: its clip is gone from disk (to the Trash, in this app). The poster goes with it —
    /// a restore re-indexes the file and renders a new one — so a deleted clip cannot leave a tile behind.
    /// The file itself is never touched here: moving it is `FileOps`' job, and it is reversible.
    public func forget(clipId: Int64) throws {
        try deleteRow(clipId)
        let poster = VaultPaths.posterURL(clipId)
        try? FileManager.default.removeItem(at: poster)
    }

    /// Drop every row that belongs to one drive, because the drive no longer exists in the library: the
    /// footage was moved off it, or the disk is gone for good.
    ///
    /// This is recollection, not deletion — nothing under `/Volumes` is touched, so an "undo" is simply
    /// scanning the drive again. Posters go with the rows: they name the clip id, and a re-scan renders new
    /// ones. Returns how many clips left the library.
    @discardableResult
    public func forget(volume name: String) throws -> Int {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM clips WHERE volume = ?", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("ids of a volume") }
        sqlite3_bind_text(st, 1, name, -1, transient)
        var ids: [Int64] = []
        while sqlite3_step(st) == SQLITE_ROW { ids.append(sqlite3_column_int64(st, 0)) }
        sqlite3_finalize(st)
        guard !ids.isEmpty else { return 0 }
        for id in ids {
            try deleteRow(id)
            try? FileManager.default.removeItem(at: VaultPaths.posterURL(id))
        }
        return ids.count
    }

    /// Foreign keys are not enforced on this connection, so dependants are removed by hand.
    private func deleteRow(_ id: Int64) throws {
        for sql in ["DELETE FROM frames WHERE clip_id = ?", "DELETE FROM clip_tags WHERE clip_id = ?",
                    "DELETE FROM clips WHERE id = ?"] {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("delete row") }
            sqlite3_bind_int64(st, 1, id)
            let rc = sqlite3_step(st)
            sqlite3_finalize(st)
            guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
        }
    }

    /// A file moved outside the app (Finder, a drag out of the grid) comes back from the next scan as a new
    /// row with no annotations, while the old row points at nothing. When a row the scan just created has
    /// the same fingerprint as exactly one row whose file is gone, that old row adopts the new path and the
    /// new row is folded into it — annotations, poster and id survive. Returns (kept id, new path) pairs.
    ///
    /// Pass only paths that had no row before the scan. "Gone" means missing from a volume that is attached:
    /// a copy on an unplugged disk is a real duplicate, not a move.
    @discardableResult
    public func adoptMovedFiles(newPaths: [String], isGone: (String) -> Bool = Catalog.isGone) throws
        -> [(id: Int64, path: String)] {
        var adopted: [(Int64, String)] = []
        for path in newPaths {
            guard let fresh = try rowId(atPath: path), let row = try clip(id: fresh), !row.fingerprint.isEmpty
            else { continue }
            let orphans = try sameFingerprint(row.fingerprint, excluding: fresh).filter { isGone($0.path) }
            guard orphans.count == 1, let old = orphans.first else { continue }
            try relocate(clipId: old.id, to: path, volume: row.volume, fileSize: row.fileSize, mtime: row.mtime)
            adopted.append((old.id, path))
        }
        return adopted
    }

    /// Missing, and its disk is attached (the nearest existing ancestor is not `/` or `/Volumes`).
    public static func isGone(_ path: String) -> Bool {
        guard !FileManager.default.fileExists(atPath: path) else { return false }
        let anchor = Volumes.nearestExisting(URL(fileURLWithPath: path)).path
        return anchor != "/" && anchor != "/Volumes"
    }

    private func sameFingerprint(_ fp: String, excluding id: Int64) throws -> [(id: Int64, path: String)] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, path FROM clips WHERE fingerprint = ? AND id <> ?",
                                 -1, &st, nil) == SQLITE_OK else { throw Err.prepare("same fingerprint") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, fp, -1, transient)
        sqlite3_bind_int64(st, 2, id)
        var out: [(Int64, String)] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((sqlite3_column_int64(st, 0), sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""))
        }
        return out
    }

    private func execRaw(_ sql: String) throws {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw Err.sql(String(cString: sqlite3_errmsg(db)))
        }
    }
}
