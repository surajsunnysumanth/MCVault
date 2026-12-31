import Foundation
import SQLite3

/// Develop grades, keyed by the recording's content fingerprint: copies of one recording share a grade, and a
/// move or re-index keeps it. Nothing here is derived from the file, so a re-scan never touches it.
extension Catalog {
    public enum GradeError: Error, Equatable {
        /// A clip without a fingerprint would share one row with every other such clip.
        case noFingerprint
    }

    func createGradesTable() throws {
        let sql = """
            CREATE TABLE IF NOT EXISTS grades (
                fingerprint TEXT PRIMARY KEY,
                payload TEXT NOT NULL,
                updated_at REAL NOT NULL
            )
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("grades") }
        let rc = sqlite3_step(st)
        sqlite3_finalize(st)
        guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }

    public func grade(fingerprint: String) throws -> Grade? {
        try grades(fingerprints: [fingerprint])[fingerprint]
    }

    /// Grades for the given fingerprints; recordings without one are absent. A row that no longer decodes
    /// is skipped rather than failing the whole read.
    /// Every recording that has a grade: what the Library badges.
    public func gradedFingerprints() throws -> Set<String> {
        try createGradesTable()
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT fingerprint, payload FROM grades", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("list grades") }
        defer { sqlite3_finalize(st) }
        var out = Set<String>()
        while sqlite3_step(st) == SQLITE_ROW {
            guard let c = sqlite3_column_text(st, 0) else { continue }
            // A row may hold only what a clip remembers of a film or look it is not on.
            if let p = sqlite3_column_text(st, 1), (try? Grade.decode(payload: String(cString: p)))?.isDefault == true { continue }
            out.insert(String(cString: c))
        }
        return out
    }

    public func grades(fingerprints: [String]) throws -> [String: Grade] {
        try createGradesTable()
        let wanted = Array(Set(fingerprints.filter { !$0.isEmpty }))
        var out: [String: Grade] = [:]
        // SQLite's default limit on bound parameters is 999 on older builds.
        for start in stride(from: 0, to: wanted.count, by: 500) {
            let chunk = Array(wanted[start ..< min(start + 500, wanted.count)])
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT fingerprint, payload FROM grades WHERE fingerprint IN (\(marks))",
                                     -1, &st, nil) == SQLITE_OK else { throw Err.prepare("read grades") }
            for (i, f) in chunk.enumerated() {
                sqlite3_bind_text(st, Int32(i + 1), f, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            while sqlite3_step(st) == SQLITE_ROW {
                let f = String(cString: sqlite3_column_text(st, 0))
                if let g = try? Grade.decode(payload: String(cString: sqlite3_column_text(st, 1))) { out[f] = g }
            }
            sqlite3_finalize(st)
        }
        return out
    }

    /// Stores `grade` for the recording; nil or a default grade removes the row, so an untouched clip and a
    /// reset clip read the same.
    public func setGrade(_ grade: Grade?, fingerprint: String, now: Date = Date()) throws {
        guard !fingerprint.isEmpty else { throw GradeError.noFingerprint }
        try createGradesTable()
        let stored = grade?.clamped()
        var st: OpaquePointer?
        if let stored, stored != Grade() {
            let sql = """
                INSERT INTO grades (fingerprint, payload, updated_at) VALUES (?, ?, ?)
                ON CONFLICT(fingerprint) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at
                """
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("write grade") }
            sqlite3_bind_text(st, 1, fingerprint, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(st, 2, try stored.payload(), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_double(st, 3, now.timeIntervalSince1970)
        } else {
            guard sqlite3_prepare_v2(db, "DELETE FROM grades WHERE fingerprint = ?", -1, &st, nil) == SQLITE_OK
            else { throw Err.prepare("clear grade") }
            sqlite3_bind_text(st, 1, fingerprint, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        let rc = sqlite3_step(st)
        sqlite3_finalize(st)
        guard rc == SQLITE_DONE else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
    }
}
