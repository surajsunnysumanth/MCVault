import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// One indexed clip — the row shape the browser and drill-down queries are built on.
public struct Clip: Sendable {
    public var id: Int64 = 0
    public var path: String
    public var fingerprint: String = ""
    public var volume: String
    public var fileSize: Int64
    public var mtime: Double
    public var shotAt: Double?
    public var containerVersion: Int
    public var numFrames: Int
    public var durationS: Double?
    public var fps: Double?
    public var width: Int
    public var height: Int
    public var iso: Int?
    public var lensMM: Double?
    public var aperture: Double?
    public var exposureNs: Double?
    public var focusDistance: Double?
    public var isBinned: Bool?
    public var cfa: String?
    public var orientation: Int?
    public var deviceModel: String?
    public var cameraId: String?
    public var appVersion: String?
    public var captureMode: String?
    public var hasAudio: Bool
    public var audioRate: Int?
    public var audioChannels: Int?
    public var hasGyro: Bool
    public var hasAccel: Bool
    public var gpsLat: Double?
    public var gpsLon: Double?
    public var gpsAlt: Double?
    public var numSegments: Int?
    public var present: Bool
    public var indexedAt: Double

    // User-editable annotations. The .mcraw is never rewritten; these live in the catalogue and are
    // exported separately if the user ever wants sidecars.
    public var rating: Int = 0        // 0 = unrated, 1...5 stars
    public var flag: Int = 0          // 0 none, 1 pick, -1 reject — culling state, separate from stars
    public var label: String?         // colour label name
    public var tags: String?          // comma-separated
    public var notes: String?

    // What the file is. `.mcraw` is the RAW container the engine decodes; `.movie` is a DirectLog
    // recording — an ordinary movie whose development was baked in at capture, so it needs no engine.
    public var kind: MediaKind = .mcraw
    public var codec: String?
    /// Named colour space and transfer function, from the DirectLog filename (the stream tags are often
    /// wrong: an ARRI Log C3 file measures as `bt709`/`unknown`).
    public var colorSpace: String?
    public var transfer: String?
    /// RAWC sampling per axis (binning + skipping), the source of an anamorphic squeeze. MLV reports it;
    /// the MotionCam container does not, so it stays nil rather than being assumed to be 1×1.
    public var sampleX: Int?
    public var sampleY: Int?
    /// Average compressed payload per frame, in bytes, when the reader reports it. A decode-cost fact,
    /// not a file-size one: the header and audio blocks are not part of it.
    public var frameBytes: Int64?
    /// Which source made the file. Every row indexed before origins existed is MotionCam's; only
    /// `StockCamera.index` writes `.stockCamera`.
    public var origin: MediaOrigin = .motionCam
    /// The Android package that wrote a stock-camera file (`com.sec.android.app.camera`), when the phone said.
    public var sourceApp: String?

    /// One chip's worth of colour description, e.g. `AWG3 · Log C3`; nil for a container we name no space for,
    /// and always nil for a stock-camera movie, which is not DirectLog and was not recorded in a named log.
    public var colourBadge: String? {
        guard kind == .movie, origin != .stockCamera, let space = colorSpace, let transfer else { return nil }
        func short(_ name: String) -> String { DirectLog.Recording.names[name] ?? name }
        return space == transfer ? short(space) : "\(short(space)) · \(short(transfer))"
    }
}

public struct FrameRow: Sendable {
    public var index: Int
    public var timestampNs: Int64
    public var offset: Int64
}

public final class Catalog {
    var db: OpaquePointer?
    public let url: URL

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw Err.open(String(cString: sqlite3_errmsg(db))) }
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        // A move runs on its own connection while the window's connection keeps reading and annotating;
        // wait out a brief write lock instead of failing with SQLITE_BUSY.
        sqlite3_busy_timeout(db, 5000)
        try migrate()
    }

    deinit { sqlite3_close(db) }

    public enum Err: Error, CustomStringConvertible {
        case open(String), sql(String), prepare(String)
        public var description: String {
            switch self {
            case .open(let s): "sqlite open failed: \(s)"
            case .sql(let s): "sqlite error: \(s)"
            case .prepare(let s): "sqlite prepare failed: \(s)"
            }
        }
    }

    private func exec(_ sql: String) throws {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw Err.sql(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS clips (
            id INTEGER PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            fingerprint TEXT NOT NULL DEFAULT '',
            volume TEXT NOT NULL DEFAULT '',
            file_size INTEGER NOT NULL,
            mtime REAL NOT NULL,
            shot_at REAL,
            container_version INTEGER NOT NULL,
            num_frames INTEGER NOT NULL,
            duration_s REAL,
            fps REAL,
            width INTEGER NOT NULL DEFAULT 0,
            height INTEGER NOT NULL DEFAULT 0,
            iso INTEGER,
            lens_mm REAL,
            aperture REAL,
            exposure_ns REAL,
            focus_distance REAL,
            is_binned INTEGER,
            cfa TEXT,
            orientation INTEGER,
            device_model TEXT,
            camera_id TEXT,
            app_version TEXT,
            capture_mode TEXT,
            has_audio INTEGER NOT NULL DEFAULT 0,
            audio_rate INTEGER,
            audio_channels INTEGER,
            has_gyro INTEGER NOT NULL DEFAULT 0,
            has_accel INTEGER NOT NULL DEFAULT 0,
            gps_lat REAL, gps_lon REAL, gps_alt REAL,
            num_segments INTEGER,
            present INTEGER NOT NULL DEFAULT 1,
            indexed_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS frames (
            clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
            idx INTEGER NOT NULL,
            ts_ns INTEGER NOT NULL,
            offset INTEGER NOT NULL,
            PRIMARY KEY (clip_id, idx)
        ) WITHOUT ROWID;

        CREATE TABLE IF NOT EXISTS tags (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL UNIQUE COLLATE NOCASE
        );
        CREATE TABLE IF NOT EXISTS clip_tags (
            clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
            tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
            PRIMARY KEY (clip_id, tag_id)
        ) WITHOUT ROWID;
        """)

        // CREATE TABLE IF NOT EXISTS does not evolve an existing catalogue, and a catalogue is
        // supposed to outlive schema changes. Add late columns explicitly.
        try addColumnIfMissing(table: "clips", column: "fingerprint",
                               definition: "TEXT NOT NULL DEFAULT ''")
        // Rotation actually applied when rendering this clip's poster; 0 means the decoder
        // output is already upright. Kept in the catalogue so renders stay reproducible.
        try addColumnIfMissing(table: "clips", column: "rotation",
                               definition: "INTEGER NOT NULL DEFAULT 0")
        // Manual per-clip correction. NULL means "use the device default". Orientation is decided
        // at capture time (device rotation lock, how the phone was held), so it is a property of
        // the clip, not of the device — the device rule is only a starting guess.
        try addColumnIfMissing(table: "clips", column: "rotation_override",
                               definition: "INTEGER")
        // Per-frame metadata `orientation`. Unlike sensorOrientation this tracks how the phone was
        // actually held, so (device, frame_orientation) predicts display rotation. -1 = unknown.
        try addColumnIfMissing(table: "clips", column: "frame_orientation",
                               definition: "INTEGER NOT NULL DEFAULT -1")
        // Editable annotations. Nothing here is derived from the file, so a re-scan must not clobber it.
        try addColumnIfMissing(table: "clips", column: "rating", definition: "INTEGER NOT NULL DEFAULT 0")
        try addColumnIfMissing(table: "clips", column: "label", definition: "TEXT")
        try addColumnIfMissing(table: "clips", column: "tags", definition: "TEXT")
        try addColumnIfMissing(table: "clips", column: "notes", definition: "TEXT")
        try addColumnIfMissing(table: "clips", column: "flag", definition: "INTEGER NOT NULL DEFAULT 0")
        // DirectLog: the same catalogue holds ordinary movies now, so a row has to say which it is.
        try addColumnIfMissing(table: "clips", column: "kind", definition: "TEXT NOT NULL DEFAULT 'mcraw'")
        try addColumnIfMissing(table: "clips", column: "codec", definition: "TEXT")
        try addColumnIfMissing(table: "clips", column: "color_space", definition: "TEXT")
        try addColumnIfMissing(table: "clips", column: "transfer", definition: "TEXT")
        // Anamorphic readout and decode weight, for formats whose header reports them (MLV).
        try addColumnIfMissing(table: "clips", column: "sample_x", definition: "INTEGER")
        try addColumnIfMissing(table: "clips", column: "sample_y", definition: "INTEGER")
        try addColumnIfMissing(table: "clips", column: "frame_bytes", definition: "INTEGER")
        // Stock-camera media sits beside MotionCam's, so a row says which source made it. Every row that
        // predates the column is MotionCam's, which the default makes true without rewriting anything.
        try addColumnIfMissing(table: "clips", column: "origin", definition: "TEXT NOT NULL DEFAULT 'motioncam'")
        try addColumnIfMissing(table: "clips", column: "source_app", definition: "TEXT")

        // A RAW inside a MOV was first listed as a movie, when only Resolve could read it.
        try exec("UPDATE clips SET kind = 'mcraw', codec = NULL WHERE origin = 'mcrawmov' AND kind = 'movie'")

        // MLV rows indexed before the date fallback carry no shot_at, so they fall out of every date sort
        // and the calendar. The file date is the only date an MLV has; fill it once, idempotently.
        try exec("UPDATE clips SET shot_at = mtime WHERE kind = 'mlv' AND shot_at IS NULL AND mtime > 0")

        // Saved views. A view is the whole filter/sort state as JSON rather than a SQL fragment, so it
        // keeps working when a filter gains a field; applying one is just restoring those properties.
        try exec("""
        CREATE TABLE IF NOT EXISTS views (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL UNIQUE,
            payload TEXT NOT NULL,
            created_at REAL NOT NULL
        );
        """)

        // Indexes come after the column migrations, or an existing catalogue fails on a
        // missing column while CREATE INDEX runs.
        try exec("""
        CREATE INDEX IF NOT EXISTS idx_clips_shot_at ON clips(shot_at DESC);
        CREATE INDEX IF NOT EXISTS idx_clips_fingerprint ON clips(fingerprint);
        CREATE INDEX IF NOT EXISTS idx_clips_volume ON clips(volume);
        CREATE INDEX IF NOT EXISTS idx_clips_iso ON clips(iso);
        CREATE INDEX IF NOT EXISTS idx_clips_lens ON clips(lens_mm);
        CREATE INDEX IF NOT EXISTS idx_clips_device ON clips(device_model);
        CREATE INDEX IF NOT EXISTS idx_clips_dims ON clips(width, height);
        """)
    }

    private func columns(of table: String) -> Set<String> {
        var out = Set<String>()
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &st, nil) == SQLITE_OK else { return out }
        defer { sqlite3_finalize(st) }
        while sqlite3_step(st) == SQLITE_ROW {
            if let name = sqlite3_column_text(st, 1) { out.insert(String(cString: name)) }
        }
        return out
    }

    private func addColumnIfMissing(table: String, column: String, definition: String) throws {
        guard !columns(of: table).contains(column) else { return }
        try exec("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
    }

    // MARK: - Writes

    public struct IndexResult: Sendable {
        public var clip: Clip
        public var frames: [FrameRow]
        /// Display rotation written into a *new* row only. A movie records the track's own display matrix
        /// here (its pixels are landscape and its transform says portrait); an .mcraw leaves it at 0 and
        /// learns rotation another way. Re-indexing never overwrites it, so a learned or corrected value
        /// survives a refresh.
        public var rotation: Int = 0
    }

    /// Upserts by path. Returns the clip id.
    @discardableResult
    public func upsert(_ r: IndexResult) throws -> Int64 {
        let c = r.clip
        let sql = """
        INSERT INTO clips (path, fingerprint, volume, file_size, mtime, shot_at, container_version, num_frames,
            duration_s, fps, width, height, iso, lens_mm, aperture, exposure_ns, focus_distance,
            is_binned, cfa, orientation, device_model, camera_id, app_version, capture_mode,
            has_audio, audio_rate, audio_channels, has_gyro, has_accel, gps_lat, gps_lon, gps_alt,
            num_segments, present, indexed_at, kind, codec, color_space, transfer,
            sample_x, sample_y, frame_bytes, rotation, origin, source_app)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(path) DO UPDATE SET
            fingerprint=excluded.fingerprint, volume=excluded.volume, file_size=excluded.file_size, mtime=excluded.mtime,
            shot_at=excluded.shot_at, num_frames=excluded.num_frames, duration_s=excluded.duration_s,
            fps=excluded.fps, width=excluded.width, height=excluded.height, iso=excluded.iso,
            lens_mm=excluded.lens_mm, aperture=excluded.aperture, exposure_ns=excluded.exposure_ns,
            focus_distance=excluded.focus_distance, is_binned=excluded.is_binned, cfa=excluded.cfa,
            orientation=excluded.orientation, device_model=excluded.device_model,
            camera_id=excluded.camera_id, app_version=excluded.app_version,
            capture_mode=excluded.capture_mode, has_audio=excluded.has_audio,
            audio_rate=excluded.audio_rate, audio_channels=excluded.audio_channels,
            has_gyro=excluded.has_gyro, has_accel=excluded.has_accel, gps_lat=excluded.gps_lat,
            gps_lon=excluded.gps_lon, gps_alt=excluded.gps_alt, num_segments=excluded.num_segments,
            present=1, indexed_at=excluded.indexed_at, kind=excluded.kind, codec=excluded.codec,
            color_space=excluded.color_space, transfer=excluded.transfer,
            sample_x=excluded.sample_x, sample_y=excluded.sample_y,
            frame_bytes=excluded.frame_bytes, origin=excluded.origin, source_app=excluded.source_app
        RETURNING id;
        """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }

        var i: Int32 = 1
        func text(_ s: String?) { if let s, !s.isEmpty { sqlite3_bind_text(st, i, s, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(st, i) }; i += 1 }
        // NOT NULL columns must receive an empty string, never NULL.
        func required(_ s: String) { sqlite3_bind_text(st, i, s, -1, SQLITE_TRANSIENT); i += 1 }
        func i64(_ v: Int64?) { if let v { sqlite3_bind_int64(st, i, v) } else { sqlite3_bind_null(st, i) }; i += 1 }
        func dbl(_ v: Double?) { if let v { sqlite3_bind_double(st, i, v) } else { sqlite3_bind_null(st, i) }; i += 1 }
        func int(_ v: Int?) { if let v { sqlite3_bind_int64(st, i, Int64(v)) } else { sqlite3_bind_null(st, i) }; i += 1 }
        func boolv(_ v: Bool?) { if let v { sqlite3_bind_int(st, i, v ? 1 : 0) } else { sqlite3_bind_null(st, i) }; i += 1 }

        required(c.path); required(c.fingerprint); required(c.volume); i64(c.fileSize); dbl(c.mtime); dbl(c.shotAt)
        int(c.containerVersion); int(c.numFrames); dbl(c.durationS); dbl(c.fps)
        int(c.width); int(c.height); int(c.iso); dbl(c.lensMM); dbl(c.aperture)
        dbl(c.exposureNs); dbl(c.focusDistance); boolv(c.isBinned); text(c.cfa)
        int(c.orientation); text(c.deviceModel); text(c.cameraId); text(c.appVersion)
        text(c.captureMode); boolv(c.hasAudio); int(c.audioRate); int(c.audioChannels)
        boolv(c.hasGyro); boolv(c.hasAccel); dbl(c.gpsLat); dbl(c.gpsLon); dbl(c.gpsAlt)
        int(c.numSegments); dbl(c.indexedAt)
        required(c.kind.rawValue); text(c.codec); text(c.colorSpace); text(c.transfer)
        int(c.sampleX); int(c.sampleY); i64(c.frameBytes)
        int(r.rotation)
        required(c.origin.rawValue); text(c.sourceApp)

        guard sqlite3_step(st) == SQLITE_ROW else { throw Err.sql(String(cString: sqlite3_errmsg(db))) }
        let clipId = sqlite3_column_int64(st, 0)
        // An INSERT ... RETURNING statement stays "in progress" until it steps to DONE;
        // leaving it open makes the following BEGIN/COMMIT fail with
        // "cannot commit transaction - SQL statements in progress".
        while sqlite3_step(st) == SQLITE_ROW {}

        // Replace the frame table for this clip
        var del: OpaquePointer?
        sqlite3_prepare_v2(db, "DELETE FROM frames WHERE clip_id = ?", -1, &del, nil)
        sqlite3_bind_int64(del, 1, clipId)
        sqlite3_step(del)
        sqlite3_finalize(del)

        if !r.frames.isEmpty {
            try exec("BEGIN;")
            var ins: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO frames (clip_id, idx, ts_ns, offset) VALUES (?,?,?,?)", -1, &ins, nil)
            for f in r.frames {
                sqlite3_reset(ins)
                sqlite3_bind_int64(ins, 1, clipId)
                sqlite3_bind_int64(ins, 2, Int64(f.index))
                sqlite3_bind_int64(ins, 3, f.timestampNs)
                sqlite3_bind_int64(ins, 4, f.offset)
                sqlite3_step(ins)
            }
            sqlite3_finalize(ins)
            try exec("COMMIT;")
        }
        return clipId
    }

    public func markMissing(except paths: Set<String>, under volume: String) throws {
        let sql = "UPDATE clips SET present = 0 WHERE volume = ?"
        var st: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &st, nil)
        sqlite3_bind_text(st, 1, volume, -1, SQLITE_TRANSIENT)
        sqlite3_step(st)
        sqlite3_finalize(st)
        for p in paths {
            var s: OpaquePointer?
            sqlite3_prepare_v2(db, "UPDATE clips SET present = 1 WHERE path = ?", -1, &s, nil)
            sqlite3_bind_text(s, 1, p, -1, SQLITE_TRANSIENT)
            sqlite3_step(s)
            sqlite3_finalize(s)
        }
    }

    // MARK: - Reads

    public struct Summary: Sendable {
        public var clips = 0
        public var frames = 0
        public var totalBytes: Int64 = 0
        public var earliest: Date?
        public var latest: Date?
        public var byVolume: [(String, Int)] = []
        public var byDevice: [(String, Int)] = []
        public var byLens: [(Double, Int)] = []
        public var byResolution: [(String, Int)] = []
        public var byCFA: [(String, Int)] = []
    }

    private func scalar(_ sql: String) -> Int64 {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int64(st, 0) : 0
    }

    public func summary() -> Summary {
        var s = Summary()
        s.clips = Int(scalar("SELECT COUNT(*) FROM clips"))
        s.frames = Int(scalar("SELECT COUNT(*) FROM frames"))
        s.totalBytes = scalar("SELECT COALESCE(SUM(file_size),0) FROM clips")

        func group(_ sql: String) -> [(String, Int)] {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(st) }
            var out: [(String, Int)] = []
            while sqlite3_step(st) == SQLITE_ROW {
                let k = sqlite3_column_text(st, 0).map { String(cString: $0) } ?? "—"
                out.append((k, Int(sqlite3_column_int64(st, 1))))
            }
            return out
        }
        s.byVolume = group("SELECT COALESCE(NULLIF(volume,''),'—'), COUNT(*) FROM clips GROUP BY 1 ORDER BY 2 DESC")
        s.byDevice = group("SELECT COALESCE(NULLIF(device_model,''),'—'), COUNT(*) FROM clips GROUP BY 1 ORDER BY 2 DESC")
        s.byResolution = group("SELECT width || '×' || height, COUNT(*) FROM clips GROUP BY 1 ORDER BY 2 DESC")
        s.byCFA = group("SELECT COALESCE(NULLIF(cfa,''),'—'), COUNT(*) FROM clips GROUP BY 1 ORDER BY 2 DESC")
        s.byLens = group("SELECT printf('%.1f', lens_mm), COUNT(*) FROM clips WHERE lens_mm IS NOT NULL GROUP BY 1 ORDER BY 2 DESC")
            .compactMap { k, v in Double(k).map { ($0, v) } }

        var st: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT MIN(shot_at), MAX(shot_at) FROM clips WHERE shot_at IS NOT NULL", -1, &st, nil) == SQLITE_OK {
            if sqlite3_step(st) == SQLITE_ROW {
                if sqlite3_column_type(st, 0) != SQLITE_NULL { s.earliest = Date(timeIntervalSince1970: sqlite3_column_double(st, 0)) }
                if sqlite3_column_type(st, 1) != SQLITE_NULL { s.latest = Date(timeIntervalSince1970: sqlite3_column_double(st, 1)) }
            }
            sqlite3_finalize(st)
        }
        return s
    }

    /// Flat "drill-down" listing: any depth, filtered, newest first.
    public func find(where clause: String = "", order: String = "shot_at DESC", limit: Int = 50) throws -> [Clip] {
        let sql = """
        SELECT id, path, fingerprint, volume, file_size, mtime, shot_at, container_version, num_frames, duration_s,
               fps, width, height, iso, lens_mm, aperture, exposure_ns, focus_distance, is_binned,
               cfa, orientation, device_model, camera_id, app_version, capture_mode, has_audio,
               audio_rate, audio_channels, has_gyro, has_accel, gps_lat, gps_lon, gps_alt,
               num_segments, present, indexed_at, rating, label, tags, notes, flag,
               kind, codec, color_space, transfer, sample_x, sample_y, frame_bytes, origin, source_app
        FROM clips \(clause.isEmpty ? "" : "WHERE " + clause) ORDER BY \(order) LIMIT \(limit)
        """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }

        func s(_ c: Int32) -> String? { sqlite3_column_text(st, c).map { String(cString: $0) } }
        func d(_ c: Int32) -> Double? { sqlite3_column_type(st, c) == SQLITE_NULL ? nil : sqlite3_column_double(st, c) }
        func n(_ c: Int32) -> Int? { sqlite3_column_type(st, c) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(st, c)) }

        var out: [Clip] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append(Clip(
                id: sqlite3_column_int64(st, 0), path: s(1) ?? "", fingerprint: s(2) ?? "",
                volume: s(3) ?? "", fileSize: sqlite3_column_int64(st, 4),
                mtime: sqlite3_column_double(st, 5), shotAt: d(6),
                containerVersion: n(7) ?? 0, numFrames: n(8) ?? 0, durationS: d(9), fps: d(10),
                width: n(11) ?? 0, height: n(12) ?? 0, iso: n(13), lensMM: d(14),
                aperture: d(15), exposureNs: d(16), focusDistance: d(17),
                isBinned: n(18).map { $0 != 0 }, cfa: s(19), orientation: n(20),
                deviceModel: s(21), cameraId: s(22), appVersion: s(23), captureMode: s(24),
                hasAudio: (n(25) ?? 0) != 0, audioRate: n(26), audioChannels: n(27),
                hasGyro: (n(28) ?? 0) != 0, hasAccel: (n(29) ?? 0) != 0,
                gpsLat: d(30), gpsLon: d(31), gpsAlt: d(32), numSegments: n(33),
                present: (n(34) ?? 1) != 0, indexedAt: sqlite3_column_double(st, 35),
                rating: n(36) ?? 0, flag: n(40) ?? 0, label: s(37), tags: s(38), notes: s(39),
                kind: MediaKind(rawValue: s(41) ?? "mcraw") ?? .mcraw,
                codec: s(42), colorSpace: s(43), transfer: s(44),
                sampleX: n(45), sampleY: n(46), frameBytes: n(47).map(Int64.init),
                origin: MediaOrigin(rawValue: s(48) ?? "") ?? .motionCam, sourceApp: s(49)
            ))
        }
        return out
    }

    public struct DuplicateGroup: Sendable {
        public var fingerprint: String
        public var paths: [String]
        public var bytes: Int64
    }

    /// Groups clips that are the same recording (same fingerprint) at different paths —
    /// the same clip on two drives, or a card copy that was never deleted.
    public func duplicates(minCount: Int = 2) throws -> [DuplicateGroup] {
        var st: OpaquePointer?
        let sql = """
        SELECT fingerprint, GROUP_CONCAT(path, char(10)), SUM(file_size), COUNT(*)
        FROM clips WHERE fingerprint != '' GROUP BY fingerprint HAVING COUNT(*) >= ?
        ORDER BY SUM(file_size) DESC
        """
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("duplicates") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int(st, 1, Int32(minCount))
        var out: [DuplicateGroup] = []
        while sqlite3_step(st) == SQLITE_ROW {
            let fp = sqlite3_column_text(st, 0).map { String(cString: $0) } ?? ""
            let joined = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
            out.append(DuplicateGroup(fingerprint: fp,
                                      paths: joined.components(separatedBy: "\n"),
                                      bytes: sqlite3_column_int64(st, 2)))
        }
        return out
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Write editable annotations. Only the fields passed are touched, so setting a rating cannot clear
    /// notes. Returns the clip's fresh row.
    @discardableResult
    public func updateMeta(clipId: Int64, rating: Int? = nil, label: String?? = nil,
                           tags: String?? = nil, notes: String?? = nil,
                           flag: Int? = nil) throws -> Bool {
        var sets: [String] = []
        if rating != nil { sets.append("rating = ?") }
        if flag != nil { sets.append("flag = ?") }
        if label != nil { sets.append("label = ?") }
        if tags != nil { sets.append("tags = ?") }
        if notes != nil { sets.append("notes = ?") }
        guard !sets.isEmpty else { return false }

        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE clips SET \(sets.joined(separator: ", ")) WHERE id = ?",
                                 -1, &st, nil) == SQLITE_OK else { throw Err.prepare("update meta") }
        defer { sqlite3_finalize(st) }

        var idx: Int32 = 1
        if let r = rating { sqlite3_bind_int(st, idx, Int32(r)); idx += 1 }
        if let f = flag { sqlite3_bind_int(st, idx, Int32(f)); idx += 1 }
        if let l = label {
            if let l { sqlite3_bind_text(st, idx, l, -1, Self.transient) } else { sqlite3_bind_null(st, idx) }
            idx += 1
        }
        if let t = tags {
            if let t { sqlite3_bind_text(st, idx, t, -1, Self.transient) } else { sqlite3_bind_null(st, idx) }
            idx += 1
        }
        if let nt = notes {
            if let nt { sqlite3_bind_text(st, idx, nt, -1, Self.transient) } else { sqlite3_bind_null(st, idx) }
            idx += 1
        }
        sqlite3_bind_int64(st, idx, clipId)
        guard sqlite3_step(st) == SQLITE_DONE else { throw Err.sql("update meta") }
        return true
    }

    /// The rotation currently baked into the poster, in degrees.
    public func appliedRotation(for clipId: Int64) throws -> Int {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rotation FROM clips WHERE id = ?", -1, &st, nil) == SQLITE_OK else {
            throw Err.prepare("applied rotation")
        }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, clipId)
        guard sqlite3_step(st) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(st, 0))
    }

    /// Fix the display rotation for one clip. Pass nil to fall back to the device default.
    public func setRotationOverride(clipId: Int64, degrees: Int?) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE clips SET rotation_override = ? WHERE id = ?", -1, &st, nil) == SQLITE_OK else {
            throw Err.prepare("rotation override")
        }
        defer { sqlite3_finalize(st) }
        if let d = degrees { sqlite3_bind_int(st, 1, Int32(d)) } else { sqlite3_bind_null(st, 1) }
        sqlite3_bind_int64(st, 2, clipId)
        guard sqlite3_step(st) == SQLITE_DONE else { throw Err.sql("rotation override") }
        // Keep `rotation` in step with the override: it records what is actually baked into the poster
        // file, and PosterStore.rotate derives the next absolute angle from it. Leaving it stale made
        // every nudge after the first compute from the original angle and drift.
        if let d = degrees {
            var st2: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE clips SET rotation = ? WHERE id = ?", -1, &st2, nil) == SQLITE_OK {
                sqlite3_bind_int(st2, 1, Int32(d))
                sqlite3_bind_int64(st2, 2, clipId)
                _ = sqlite3_step(st2)
                sqlite3_finalize(st2)
            }
        }
    }

    /// Deeper drill-down: per-frame ISO/exposure trace for the timeline strip.
    public func frameTrace(clipId: Int64) throws -> [(idx: Int, ts: Int64)] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT idx, ts_ns FROM frames WHERE clip_id = ? ORDER BY idx", -1, &st, nil) == SQLITE_OK else { throw Err.prepare("frames") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, clipId)
        var out: [(Int, Int64)] = []
        while sqlite3_step(st) == SQLITE_ROW { out.append((Int(sqlite3_column_int64(st, 0)), sqlite3_column_int64(st, 1))) }
        return out
    }
}

// MARK: - Saved views (smart collections)

public struct SavedView: Sendable, Identifiable, Equatable {
    public let id: Int64
    public let name: String
    public let payload: String
    public let createdAt: Double
}

extension Catalog {
    /// A saved view is the filter/sort state serialised as JSON. Storing properties rather than a SQL
    /// fragment means a view keeps working when a filter gains a field, and applying it is just restoring
    /// those properties instead of compiling a query.
    @discardableResult
    public func saveView(name: String, payload: String) throws -> Int64 {
        var st: OpaquePointer?
        let sql = """
        INSERT INTO views (name, payload, created_at) VALUES (?, ?, ?)
        ON CONFLICT(name) DO UPDATE SET payload = excluded.payload
        RETURNING id
        """
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Err.prepare("save view") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, name, -1, Self.transient)
        sqlite3_bind_text(st, 2, payload, -1, Self.transient)
        sqlite3_bind_double(st, 3, Date().timeIntervalSince1970)
        var id: Int64 = 0
        if sqlite3_step(st) == SQLITE_ROW { id = sqlite3_column_int64(st, 0) }
        // RETURNING leaves a statement in progress; step to DONE before the caller commits anything.
        while sqlite3_step(st) == SQLITE_ROW {}
        return id
    }

    public func savedViews() throws -> [SavedView] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, name, payload, created_at FROM views ORDER BY name",
                                 -1, &st, nil) == SQLITE_OK else { throw Err.prepare("saved views") }
        defer { sqlite3_finalize(st) }
        var out: [SavedView] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append(SavedView(id: sqlite3_column_int64(st, 0),
                                 name: sqlite3_column_text(st, 1).map { String(cString: $0) } ?? "",
                                 payload: sqlite3_column_text(st, 2).map { String(cString: $0) } ?? "",
                                 createdAt: sqlite3_column_double(st, 3)))
        }
        return out
    }

    public func deleteView(id: Int64) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM views WHERE id = ?", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("delete view") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, id)
        guard sqlite3_step(st) == SQLITE_DONE else { throw Err.sql("delete view") }
    }

    /// Every tag in use, with how many clips carry it. Reads the comma-separated column rather than the
    /// normalised tables so it stays correct for rows written before those tables existed.
    public func tagCounts() throws -> [(tag: String, count: Int)] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT tags FROM clips WHERE tags IS NOT NULL AND tags <> ''",
                                 -1, &st, nil) == SQLITE_OK else { throw Err.prepare("tag counts") }
        defer { sqlite3_finalize(st) }
        var counts: [String: Int] = [:]
        while sqlite3_step(st) == SQLITE_ROW {
            guard let c = sqlite3_column_text(st, 0) else { continue }
            for tag in String(cString: c).split(separator: ",") {
                let t = tag.trimmingCharacters(in: .whitespaces).lowercased()
                if !t.isEmpty { counts[t, default: 0] += 1 }
            }
        }
        return counts.map { (tag: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
    }
}

/// Tag matching for the comma-separated column. Kept here rather than inline in the view model so the
/// rule that "a,b" must not match the tag "ab" is testable.
public enum TagList {
    public static func normalised(_ csv: String?) -> [String] {
        (csv ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    public static func contains(_ csv: String?, tag: String) -> Bool {
        normalised(csv).contains(tag.trimmingCharacters(in: .whitespaces).lowercased())
    }

    public static func adding(_ tag: String, to csv: String?) -> String? {
        let t = tag.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty, !t.contains(",") else { return csv }
        var list = normalised(csv)
        if !list.contains(t) { list.append(t) }
        return list.isEmpty ? nil : list.joined(separator: ",")
    }

    public static func removing(_ tag: String, from csv: String?) -> String? {
        let t = tag.trimmingCharacters(in: .whitespaces).lowercased()
        let list = normalised(csv).filter { $0 != t }
        return list.isEmpty ? nil : list.joined(separator: ",")
    }
}
