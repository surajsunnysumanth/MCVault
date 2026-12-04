import Foundation
import SQLite3

/// What the decoder said about a clip, kept beside the catalogue rather than in the clip row so a note can be
/// written without touching every column of `clips`.
public struct DecodeNote: Sendable, Equatable {
    /// One line for a badge or a status line.
    public var summary: String
    /// The numbers behind it, for a tooltip or a report.
    public var detail: String

    public init(summary: String, detail: String) {
        self.summary = summary; self.detail = detail
    }
}

extension Catalog {
    public func createDecodeNotesTable() throws {
        let sql = """
            CREATE TABLE IF NOT EXISTS decode_notes (
                clip_id INTEGER PRIMARY KEY,
                summary TEXT NOT NULL,
                detail TEXT NOT NULL,
                checked_at REAL NOT NULL
            )
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("decode_notes") }
        let rc = sqlite3_step(st)
        sqlite3_finalize(st)
        guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }

    public func decodeNotes() throws -> [Int64: DecodeNote] {
        try createDecodeNotesTable()
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT clip_id, summary, detail FROM decode_notes", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("read decode notes") }
        var out: [Int64: DecodeNote] = [:]
        while sqlite3_step(st) == SQLITE_ROW {
            out[sqlite3_column_int64(st, 0)] = DecodeNote(summary: String(cString: sqlite3_column_text(st, 1)),
                                                         detail: String(cString: sqlite3_column_text(st, 2)))
        }
        sqlite3_finalize(st)
        return out
    }

    public func setDecodeNote(_ note: DecodeNote?, clipId: Int64) throws {
        try createDecodeNotesTable()
        if let note {
            let sql = """
                INSERT INTO decode_notes (clip_id, summary, detail, checked_at) VALUES (?, ?, ?, ?)
                ON CONFLICT(clip_id) DO UPDATE SET summary = excluded.summary, detail = excluded.detail,
                                                   checked_at = excluded.checked_at
                """
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("write decode note") }
            sqlite3_bind_int64(st, 1, clipId)
            sqlite3_bind_text(st, 2, note.summary, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(st, 3, note.detail, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_double(st, 4, Date().timeIntervalSince1970)
            let rc = sqlite3_step(st)
            sqlite3_finalize(st)
            guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
        } else {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM decode_notes WHERE clip_id = ?", -1, &st, nil) == SQLITE_OK
            else { throw Err.prepare("clear decode note") }
            sqlite3_bind_int64(st, 1, clipId)
            let rc = sqlite3_step(st)
            sqlite3_finalize(st)
            guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
        }
    }

    /// Clips worth asking the engine about: those whose recorded height does not fill whole four-row blocks
    /// (the shape that produces a partial final group in the compressed payload), and anything checked before
    /// this build existed. Cheap to compute; the probe itself is the expensive part.
    public func clipsToProbe(limit: Int = 400, checked: Set<Int64> = []) throws -> [Clip] {
        try find(order: "shot_at DESC", limit: 20_000).filter { clip in
            guard clip.kind == .mcraw, !checked.contains(clip.id) else { return false }
            return clip.height % 4 != 0
        }.prefix(limit).map { $0 }
    }
}
