import Foundation
import SQLite3

extension Catalog {
    /// Carry a clip's annotations onto its copy. A copied file is a new row — the scanner made it — and a
    /// person who rated or tagged the original expects the duplicate to arrive the same way.
    ///
    /// Rotation follows too: it is a decision about the footage, not about one file. The poster does not,
    /// because it is keyed by row id and rendering it again is cheap.
    public func copyAnnotations(from source: Int64, to target: Int64) throws {
        let sql = """
            UPDATE clips SET
                rating = (SELECT rating FROM clips WHERE id = ?1),
                label = (SELECT label FROM clips WHERE id = ?1),
                tags = (SELECT tags FROM clips WHERE id = ?1),
                notes = (SELECT notes FROM clips WHERE id = ?1),
                flag = (SELECT flag FROM clips WHERE id = ?1),
                rotation_override = (SELECT rotation_override FROM clips WHERE id = ?1)
            WHERE id = ?2
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("copy annotations") }
        sqlite3_bind_int64(st, 1, source)
        sqlite3_bind_int64(st, 2, target)
        let rc = sqlite3_step(st)
        sqlite3_finalize(st)
        guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }

    /// Forget one row and everything hanging off it. Used when undoing a copy: the file it indexed is
    /// deleted, so its row must go with it rather than waiting to be marked missing.
    public func dropClipRow(_ id: Int64) throws {
        try deleteRow(id)
        try? FileManager.default.removeItem(at: VaultPaths.posterURL(id))
    }
}
