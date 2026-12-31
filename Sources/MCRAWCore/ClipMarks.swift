import Foundation
import SQLite3

/// In and out points on a clip: the part of it that plays, exports and goes to Resolve. The file is never cut.
public struct ClipMarks: Equatable, Sendable {
    /// The first and last frame of the part, both inside it. Nil is the clip's own first or last frame.
    public private(set) var first: Int?
    public private(set) var last: Int?

    public init(first: Int? = nil, last: Int? = nil) { self.first = first; self.last = last }

    public var isEmpty: Bool { first == nil && last == nil }

    /// Marks the in point. An out point at or before it no longer fits, and goes.
    public func markingIn(_ frame: Int, of frames: Int) -> ClipMarks {
        ClipMarks(first: frame, last: last.flatMap { $0 > frame ? $0 : nil }).fitted(to: frames)
    }

    public func markingOut(_ frame: Int, of frames: Int) -> ClipMarks {
        ClipMarks(first: first.flatMap { $0 < frame ? $0 : nil }, last: frame).fitted(to: frames)
    }

    /// The marked part of a clip of `frames` frames; nil when that is all of it.
    public func range(of frames: Int) -> ClosedRange<Int>? {
        let m = fitted(to: frames)
        return m.isEmpty ? nil : (m.first ?? 0) ... (m.last ?? frames - 1)
    }

    /// Inside the clip, and at least two frames long. A point on the clip's own end marks nothing.
    private func fitted(to frames: Int) -> ClipMarks {
        guard frames > 1 else { return ClipMarks() }
        var a = first.flatMap { $0 > 0 ? min($0, frames - 1) : nil }, b = last.flatMap { $0 < frames - 1 ? max($0, 0) : nil }
        if let x = a, x == frames - 1 { a = nil }
        if let y = b, y == 0 { b = nil }
        if let x = a, let y = b, x >= y { a = nil; b = nil }
        return ClipMarks(first: a, last: b)
    }
}

extension Clip {
    /// What its marks are stored under. Empty when nothing tells the recording from others, and for a still.
    public var marksKey: String {
        if kind == .still { return "" }
        if !gradeKey.isEmpty { return gradeKey }
        if !fingerprint.isEmpty { return fingerprint }
        return fileSize > 0 ? "file-\((path as NSString).lastPathComponent)-\(fileSize)" : ""
    }
}

/// Keyed like grades, by recording: every copy of it has the same marks, and a move or a re-scan keeps them.
extension Catalog {
    private func createMarksTable() throws {
        try run("""
            CREATE TABLE IF NOT EXISTS clip_marks (
                fingerprint TEXT PRIMARY KEY,
                first_frame INTEGER,
                last_frame INTEGER,
                updated_at REAL NOT NULL
            )
            """)
    }

    private func run(_ sql: String, bind: (OpaquePointer?) -> Void = { _ in }) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("clip marks") }
        bind(st)
        let rc = sqlite3_step(st)
        sqlite3_finalize(st)
        guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }

    /// Every recording with marks.
    public func clipMarks() throws -> [String: ClipMarks] {
        try createMarksTable()
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT fingerprint, first_frame, last_frame FROM clip_marks", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("read clip marks") }
        defer { sqlite3_finalize(st) }
        func n(_ i: Int32) -> Int? { sqlite3_column_type(st, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, i)) }
        var out: [String: ClipMarks] = [:]
        while sqlite3_step(st) == SQLITE_ROW {
            guard let c = sqlite3_column_text(st, 0) else { continue }
            out[String(cString: c)] = ClipMarks(first: n(1), last: n(2))
        }
        return out
    }

    /// Nil or empty marks remove the row.
    public func setClipMarks(_ marks: ClipMarks?, fingerprint: String, now: Date = Date()) throws {
        guard !fingerprint.isEmpty else { throw GradeError.noFingerprint }
        try createMarksTable()
        let text = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard let marks, !marks.isEmpty else {
            return try run("DELETE FROM clip_marks WHERE fingerprint = ?") { sqlite3_bind_text($0, 1, fingerprint, -1, text) }
        }
        try run("""
            INSERT INTO clip_marks (fingerprint, first_frame, last_frame, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(fingerprint) DO UPDATE SET first_frame = excluded.first_frame, last_frame = excluded.last_frame,
                                                   updated_at = excluded.updated_at
            """) { st in
            sqlite3_bind_text(st, 1, fingerprint, -1, text)
            if let v = marks.first { sqlite3_bind_int64(st, 2, Int64(v)) } else { sqlite3_bind_null(st, 2) }
            if let v = marks.last { sqlite3_bind_int64(st, 3, Int64(v)) } else { sqlite3_bind_null(st, 3) }
            sqlite3_bind_double(st, 4, now.timeIntervalSince1970)
        }
    }
}
