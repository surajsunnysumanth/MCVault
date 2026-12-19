import Foundation

/// The phone's own camera roll — what the stock camera app (Samsung Camera, Pixel Camera, …) wrote to
/// `DCIM/Camera` — read from Android's MediaStore, and copied or offloaded. An iPhone's camera roll is read by
/// `IPhoneRoll` and shares everything here after the listing.
///
/// This is deliberately a separate source from the MotionCam roots (`AndroidOffload`):
///
/// - items are identified by MediaStore metadata — owner package, bucket, MIME, duration and dimensions —
///   not by file extension or folder guessing. `com.motioncam.pro` is never accepted, and MotionCam's own
///   predicate (`AndroidOffload.isRecording`) is not used here, nor is this used there;
/// - `copy` in Offload mode deletes a phone file only through `AndroidOffload.decide`, the same table the other
///   cameras use: a fresh pull of that very file, its size and MD5 matched, and the copy in place;
/// - `copy` pulls each file to a hidden `.part` sibling in the destination's
///   ordinary day folder (`<destination>/<yyyyMMdd>/`, the same `DateFolderOrganiser` rule MotionCam offloads
///   use, dated by MediaStore), checks the size against MediaStore, renames it into place and records it in
///   that folder's stock marker (`Marker`);
/// - the phone page lists these items beside MotionCam's (as `RemoteEntry`s carrying their `StockItem`), but
///   they never count as MotionCam clips and never enter a MotionCam transfer.
///   Cataloguing is `StockCamera.index`, run by the app after a copy.
///
/// `content query` prints `Row: N key=value, key=value, …`, which is not a machine format: a file name may
/// contain `, ` or `=`. `parseContentQuery` reads it against the projection that was asked for, and a row it
/// cannot read makes the whole listing an error rather than a shorter list that looks complete.
public enum StockCamera {

    // MARK: model

    public enum Kind: String, Sendable, Codable, CaseIterable {
        case video, still
    }

    public struct StockItem: Sendable, Equatable, Hashable, Identifiable {
        /// `_data`: the absolute phone path, which is also what `adb pull` takes.
        public let remotePath: String
        public let displayName: String
        public let size: Int64
        /// From `datetaken` (milliseconds, UTC); `date_added` (seconds) when the phone left it empty.
        public let captureDate: Date?
        /// Seconds; video only.
        public let duration: TimeInterval?
        public let width: Int
        public let height: Int
        /// Display rotation in degrees (`orientation`), when MediaStore has one.
        public let orientation: Int?
        public let mime: String
        public let ownerPackage: String?
        public let kind: Kind
        /// False when the phone did not say which app wrote the file (Android 9 and older, or a file MediaStore
        /// has no owner for). It is accepted on its `DCIM/Camera` path alone, and the UI says so.
        public let ownerConfident: Bool
        public let mediaStoreId: Int64?

        public var id: String { remotePath }

        public init(remotePath: String, displayName: String, size: Int64, captureDate: Date?,
                    duration: TimeInterval?, width: Int, height: Int, orientation: Int?, mime: String,
                    ownerPackage: String?, kind: Kind, ownerConfident: Bool, mediaStoreId: Int64? = nil) {
            self.remotePath = remotePath; self.displayName = displayName; self.size = size
            self.captureDate = captureDate; self.duration = duration; self.width = width; self.height = height
            self.orientation = orientation; self.mime = mime; self.ownerPackage = ownerPackage; self.kind = kind
            self.ownerConfident = ownerConfident; self.mediaStoreId = mediaStoreId
        }

        /// Portrait as it will be shown: a 90°/270° rotation swaps the stored dimensions.
        public var isPortrait: Bool {
            let turned = (orientation ?? 0) % 180 != 0
            return turned ? width > height : height > width
        }
    }

    /// Why a MediaStore row was left out. Counted, so the UI can say "16 from other apps were left out"
    /// instead of leaving the person to wonder where their screenshots went.
    public enum Exclusion: String, Sendable, CaseIterable {
        case pending, trashed, notCameraFolder, motionCam, otherApp, notMedia, noDimensions, noDuration
        /// An iPhone's only (`IPhoneRoll`).
        case screenshot, livePhotoMovie
    }

    public struct Listing: Sendable, Equatable {
        public var items: [StockItem] = []
        public var excluded: [Exclusion: Int] = [:]
        /// The phone could not say who owns its media (`owner_package_name`) or where it sits
        /// (`relative_path`): Android 9 or older. Items are then accepted on their `DCIM/Camera` path and
        /// marked `ownerConfident == false`.
        public var degraded = false
        /// MediaStore columns this phone does not have, as found by asking.
        public var missingColumns: [String] = []
        /// An iPhone with iCloud Photos: what it keeps only in iCloud is not on it to be listed.
        public var someInCloud = false
        public init() {}

        public var videos: Int { items.filter { $0.kind == .video }.count }
        public var stills: Int { items.filter { $0.kind == .still }.count }
    }

    public enum Failure: Error, CustomStringConvertible, Equatable {
        /// `content` is missing or refused to run on this phone.
        case unavailable(String)
        /// The provider answered with an error (not an unknown column, which is handled).
        case queryFailed(String)
        /// The answer could not be read as rows; nothing is returned rather than a partial list.
        case malformed(String)
        /// A column the listing cannot do without is missing on this phone.
        case unsupported(String)

        public var description: String {
            switch self {
            case .unavailable(let d): return "MediaStore is not reachable over adb on this phone: \(d)"
            case .queryFailed(let d): return "MediaStore refused the query: \(d)"
            case .malformed(let d): return "MediaStore's answer could not be read, so nothing is listed: \(d)"
            case .unsupported(let d): return "This phone's MediaStore lacks \(d), so its camera roll cannot be listed safely"
            }
        }
    }

    // MARK: owner packages

    /// The stock camera apps whose files count. Configurable per call; this is the default.
    public static let defaultCameraPackages: Set<String> = [
        "com.sec.android.app.camera",          // Samsung Camera
        "com.google.android.GoogleCamera",     // Pixel Camera
        "com.android.camera",                  // AOSP, Xiaomi, many OEM builds
        "com.android.camera2",
        "com.oplus.camera",                    // OPPO / OnePlus (ColorOS)
        "com.oneplus.camera",
        "com.huawei.camera",
        "com.hihonor.camera",
        "com.motorola.camera3",
        "com.motorola.camera2",
        "com.sonyericsson.android.camera",     // Sony
        "com.asus.camera",
        "com.lge.camera",
        "com.nothing.camera",
        "com.mediatek.camera",
        "org.codeaurora.snapcam",
    ]

    /// Never a stock-camera item, whatever folder it is in.
    public static func isMotionCam(_ package: String) -> Bool {
        let p = package.lowercased()
        return p == "com.motioncam.pro" || p.hasPrefix("com.motioncam")
    }

    /// The owner as the UI names it.
    public static func ownerLabel(_ package: String?) -> String {
        guard let package, !package.isEmpty else { return "Unknown app" }
        switch package {
        case "com.sec.android.app.camera": return "Samsung Camera"
        case IPhoneRoll.owner: return "iPhone Camera"
        case "com.google.android.GoogleCamera": return "Pixel Camera"
        case "com.android.camera", "com.android.camera2", "com.mediatek.camera", "org.codeaurora.snapcam": return "Camera"
        case "com.oplus.camera", "com.oneplus.camera": return "OnePlus Camera"
        case "com.huawei.camera": return "Huawei Camera"
        case "com.hihonor.camera": return "Honor Camera"
        case "com.motorola.camera2", "com.motorola.camera3": return "Moto Camera"
        case "com.sonyericsson.android.camera": return "Sony Camera"
        case "com.asus.camera": return "ASUS Camera"
        case "com.lge.camera": return "LG Camera"
        case "com.nothing.camera": return "Nothing Camera"
        default: return package
        }
    }

    // MARK: projection

    public enum Collection: String, Sendable, CaseIterable {
        case video, images
        public var uri: String { "content://media/external/\(rawValue)/media" }
    }

    /// Numbers first, free text last. A number cannot contain `, key=`, so the only places a row can be
    /// ambiguous are among the last four, and there `_data` ending in `/<display_name>` decides it.
    public static let projection = [
        "_id", "mime_type", "duration", "datetaken", "date_added", "_size", "width", "height", "orientation",
        "is_pending", "is_trashed", "owner_package_name", "relative_path", "bucket_display_name",
        "display_name", "_data",
    ]

    /// Without these the listing would not be honest, so their absence is an error rather than a fallback.
    static func required(_ collection: Collection) -> Set<String> {
        collection == .video ? ["_data", "mime_type", "_size", "width", "height", "duration"]
                             : ["_data", "mime_type", "_size", "width", "height"]
    }

    static let numericColumns: Set<String> = [
        "_id", "duration", "datetaken", "date_added", "_size", "width", "height", "orientation",
        "is_pending", "is_trashed",
    ]

    // MARK: parsing (pure)

    /// `content query` output → one dictionary per row, keyed by the projection's column names. `NULL`
    /// values are absent from the dictionary.
    ///
    /// Throws `.malformed` when any row cannot be read against the projection, and `.queryFailed` /
    /// `.unavailable` when the output is an error message rather than rows. "No result found." is an empty
    /// answer, not an error.
    public static func parseContentQuery(_ output: String, projection: [String]) throws -> [[String: String]] {
        let text = output.replacingOccurrences(of: "\r\n", with: "\n")
        var bodies: [String] = []
        var preamble: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let body = rowBody(line) {
                bodies.append(body)
            } else if !bodies.isEmpty {
                // A newline inside a value (a name can hold one): it belongs to the row above.
                if line.isEmpty { continue }
                bodies[bodies.count - 1] += "\n" + line
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                preamble.append(line)
            }
        }
        if bodies.isEmpty {
            let said = preamble.joined(separator: "\n")
            if said.contains("No result found") { return [] }
            if let problem = errorText(said) { throw classify(problem) }
            if said.isEmpty { throw Failure.malformed("empty answer (no rows and no \"No result found.\")") }
            throw Failure.malformed(String(said.prefix(200)))
        }
        if let problem = errorText(preamble.joined(separator: "\n")) { throw classify(problem) }
        return try bodies.enumerated().map { index, body in
            guard let row = parseRow(body, projection: projection) else {
                throw Failure.malformed("row \(index) does not match the projection: \(String(body.prefix(160)))")
            }
            return row
        }
    }

    /// The text after `Row: N ` when `line` starts a row.
    private static func rowBody(_ line: String) -> String? {
        guard line.hasPrefix("Row: ") else { return nil }
        let rest = line.dropFirst(5)
        guard let space = rest.firstIndex(of: " "), Int(rest[rest.startIndex ..< space]) != nil else {
            // `Row: 0` with nothing after it: a row with no columns, which no projection produces.
            return Int(rest) != nil ? "" : nil
        }
        return String(rest[rest.index(after: space)...])
    }

    private static func errorText(_ s: String) -> String? {
        let markers = ["Error while accessing provider", "Exception", "not found", "inaccessible",
                       "Permission Denial", "Unknown URI", "Usage: content"]
        guard markers.contains(where: { s.contains($0) }) else { return nil }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func classify(_ problem: String) -> Failure {
        if problem.contains("content: not found") || problem.contains("inaccessible")
            || problem.contains("Usage: content") {
            return .unavailable(String(problem.prefix(200)))
        }
        return .queryFailed(String(problem.prefix(300)))
    }

    /// The column named in an "Invalid column X" error, if that is what the provider said.
    public static func invalidColumn(in output: String) -> String? {
        guard let range = output.range(of: "Invalid column ") else { return nil }
        let name = output[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        return name.isEmpty ? nil : String(name)
    }

    /// One row body against the projection. The columns are tried in the order asked for, then — in case a
    /// provider ever returns them in another order — in the order they appear. Every way of splitting the
    /// row is considered (each `, key=` that could end a value), and the first that passes `rowIsConsistent`
    /// wins; a row with no consistent reading is nil.
    static func parseRow(_ body: String, projection: [String]) -> [String: String]? {
        guard !projection.isEmpty else { return nil }
        if let row = split(body, keys: projection) { return row }
        // Another order: by where each key first appears.
        let positions: [(String, String.Index)] = projection.compactMap { key in
            if body.hasPrefix(key + "=") { return (key, body.startIndex) }
            return body.range(of: ", " + key + "=").map { (key, $0.lowerBound) }
        }
        guard positions.count == projection.count else { return nil }
        let reordered = positions.sorted { $0.1 < $1.1 }.map(\.0)
        return reordered == projection ? nil : split(body, keys: reordered)
    }

    private static func split(_ body: String, keys: [String]) -> [String: String]? {
        guard body.hasPrefix(keys[0] + "=") else { return nil }
        var budget = 256   // a row with that many plausible splits is not one to guess at
        var values: [String] = []
        func walk(_ rest: Substring, _ index: Int) -> [String: String]? {
            budget -= 1
            guard budget > 0 else { return nil }
            if index == keys.count - 1 {
                var row: [String: String] = [:]
                for (k, v) in zip(keys, values + [String(rest)]) where v != "NULL" { row[k] = v }
                return rowIsConsistent(row, keys: keys, raw: values + [String(rest)]) ? row : nil
            }
            let delimiter = ", " + keys[index + 1] + "="
            var search = rest.startIndex
            while let hit = rest.range(of: delimiter, range: search ..< rest.endIndex) {
                values.append(String(rest[rest.startIndex ..< hit.lowerBound]))
                if let row = walk(rest[hit.upperBound...], index + 1) { return row }
                values.removeLast()
                search = rest.index(after: hit.lowerBound)
            }
            return nil
        }
        return walk(body.dropFirst(keys[0].count + 1), 0)
    }

    /// What a real MediaStore row always satisfies: numbers are numbers (or NULL), and the path ends with
    /// the display name and sits under the relative path.
    static func rowIsConsistent(_ row: [String: String], keys: [String], raw: [String]) -> Bool {
        for (k, v) in zip(keys, raw) where numericColumns.contains(k) && v != "NULL" {
            if Int64(v) == nil { return false }
        }
        if let data = row["_data"] {
            if let name = row["display_name"], !data.hasSuffix("/" + name) { return false }
            if let rel = row["relative_path"], !rel.isEmpty {
                let r = rel.hasSuffix("/") ? rel : rel + "/"
                if !data.lowercased().contains("/" + r.lowercased()) { return false }
            }
        }
        return true
    }

    // MARK: filtering (pure)

    public enum Decision: Equatable, Sendable {
        case accept(StockItem)
        case exclude(Exclusion)
    }

    /// Is `path` (a `relative_path`) the stock camera's folder? `DCIM/Camera` and `DCIM/Camera/`, in any case;
    /// not `DCIM/Camera/Raw`, not `DCIM/Screenshots`, not `Pictures/Camera`.
    public static func isCameraRelativePath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return trimmed.compare("DCIM/Camera", options: .caseInsensitive) == .orderedSame
    }

    /// Without `relative_path` (Android 9 and older): the file's own folder is `…/DCIM/Camera`, or MediaStore
    /// calls its bucket `Camera` and it is under a `DCIM` folder.
    public static func isCameraDataPath(_ data: String, bucket: String?) -> Bool {
        let parent = (data as NSString).deletingLastPathComponent.lowercased()
        if parent.hasSuffix("/dcim/camera") { return true }
        if let bucket, bucket.compare("Camera", options: .caseInsensitive) == .orderedSame,
           data.lowercased().contains("/dcim/") { return true }
        return false
    }

    /// One MediaStore row → accepted item or the reason it was left out. `ownerColumn` says whether the
    /// query could ask for `owner_package_name` at all.
    public static func decide(_ row: [String: String], collection: Collection,
                              packages: Set<String> = defaultCameraPackages,
                              ownerColumn: Bool = true) -> Decision {
        func int(_ k: String) -> Int64? { row[k].flatMap { Int64($0) } }
        if (int("is_pending") ?? 0) != 0 { return .exclude(.pending) }
        if (int("is_trashed") ?? 0) != 0 { return .exclude(.trashed) }

        guard let data = row["_data"], !data.isEmpty else { return .exclude(.notCameraFolder) }
        let inCamera: Bool
        if let rel = row["relative_path"] {
            inCamera = isCameraRelativePath(rel)
        } else {
            inCamera = isCameraDataPath(data, bucket: row["bucket_display_name"])
        }

        let owner = row["owner_package_name"].flatMap { $0.isEmpty ? nil : $0 }
        // MotionCam first: it is never stock media, even in DCIM/Camera.
        if let owner, isMotionCam(owner) { return .exclude(.motionCam) }
        guard inCamera else { return .exclude(.notCameraFolder) }
        if let owner, !packages.contains(owner) { return .exclude(.otherApp) }

        let mime = (row["mime_type"] ?? "").lowercased()
        let kind: Kind
        switch collection {
        case .video:
            guard mime.hasPrefix("video/") else { return .exclude(.notMedia) }
            kind = .video
        case .images:
            guard mime.hasPrefix("image/") else { return .exclude(.notMedia) }
            kind = .still
        }
        let width = Int(int("width") ?? 0), height = Int(int("height") ?? 0)
        guard width > 0, height > 0 else { return .exclude(.noDimensions) }
        var duration: TimeInterval?
        if kind == .video {
            guard let ms = int("duration"), ms > 0 else { return .exclude(.noDuration) }
            duration = Double(ms) / 1000
        }

        let date: Date? = {
            if let ms = int("datetaken"), ms > 0 { return Date(timeIntervalSince1970: Double(ms) / 1000) }
            if let s = int("date_added"), s > 0 { return Date(timeIntervalSince1970: Double(s)) }
            return nil
        }()
        let name = row["display_name"].flatMap { $0.isEmpty ? nil : $0 } ?? (data as NSString).lastPathComponent
        let item = StockItem(remotePath: data, displayName: name, size: int("_size") ?? 0, captureDate: date,
                             duration: duration, width: width, height: height,
                             orientation: int("orientation").map(Int.init), mime: mime, ownerPackage: owner,
                             kind: kind, ownerConfident: owner != nil && ownerColumn,
                             mediaStoreId: int("_id"))
        return .accept(item)
    }

    /// Rows from both collections → the listing: accepted items sorted by capture date (undated last, then
    /// by name), exact remote paths once, and a count per reason for the rest.
    public static func assemble(_ rows: [(Collection, [String: String])], packages: Set<String> = defaultCameraPackages,
                                ownerColumn: Bool = true) -> Listing {
        var listing = Listing()
        var seen = Set<String>()
        for (collection, row) in rows {
            switch decide(row, collection: collection, packages: packages, ownerColumn: ownerColumn) {
            case .accept(let item):
                if seen.insert(item.remotePath).inserted { listing.items.append(item) }
            case .exclude(let why):
                listing.excluded[why, default: 0] += 1
            }
        }
        listing.items.sort { a, b in
            switch (a.captureDate, b.captureDate) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.displayName < b.displayName
            }
        }
        return listing
    }

    // MARK: querying the phone

    /// The `content query` line for one collection, quoted for the phone's `sh`. `2>&1` because `content`
    /// prints a provider error to stderr and still exits 0.
    static func queryCommand(_ collection: Collection, projection: [String]) -> String {
        let q = AndroidOffload.shQuote
        let whereClause = projection.contains("relative_path")
            ? "relative_path LIKE 'DCIM/Camera%'"
            : "_data LIKE '%/DCIM/Camera/%'"
        return "content query --uri \(q(collection.uri)) --projection \(q(projection.joined(separator: ":")))"
            + " --where \(q(whereClause)) 2>&1"
    }

    /// Ask one collection, dropping any column the phone says it does not have and asking again. Returns the
    /// rows and the projection that worked.
    static func query(_ collection: Collection, serial: String?, timeout: TimeInterval,
                      runner: (String) throws -> String) throws -> (rows: [[String: String]], projection: [String]) {
        var columns = projection
        for _ in 0 ..< projection.count {
            let output: String
            do { output = try runner(queryCommand(collection, projection: columns)) }
            catch let e as AndroidOffload.Failure {
                if case .command(_, let detail) = e {
                    if let bad = invalidColumn(in: detail), columns.contains(bad) {
                        columns.removeAll { $0 == bad }
                        try checkRequired(collection, columns, dropped: bad)
                        continue
                    }
                    throw classify(detail)
                }
                throw e
            }
            // Only an answer with no rows is an error message; a file name may say anything.
            let hasRows = output.hasPrefix("Row: ") || output.contains("\nRow: ")
            if !hasRows, let bad = invalidColumn(in: output), columns.contains(bad) {
                columns.removeAll { $0 == bad }
                try checkRequired(collection, columns, dropped: bad)
                continue
            }
            return (try parseContentQuery(output, projection: columns), columns)
        }
        throw Failure.malformed("the provider kept rejecting columns")
    }

    private static func checkRequired(_ collection: Collection, _ columns: [String], dropped: String) throws {
        if required(collection).contains(dropped) { throw Failure.unsupported("the `\(dropped)` column") }
    }

    /// Both collections, video first. Off the main thread; each query gets `timeout` seconds.
    public static func list(serial: String?, packages: Set<String> = defaultCameraPackages,
                            timeout: TimeInterval = 90) throws -> Listing {
        if let serial, IPhone.isIPhone(serial) { return try IPhoneRoll.list(serial: serial) }
        return try list(packages: packages, timeout: timeout) { line in
            try AndroidOffload.shell(line, serial: serial, timeout: timeout)
        }
    }

    /// The same with the phone replaced by `runner` (a shell line in, its output out), for tests.
    public static func list(packages: Set<String> = defaultCameraPackages, timeout: TimeInterval = 90,
                            runner: (String) throws -> String) throws -> Listing {
        var rows: [(Collection, [String: String])] = []
        var missing = Set<String>()
        for collection in [Collection.video, .images] {
            let answer = try query(collection, serial: nil, timeout: timeout, runner: runner)
            missing.formUnion(Set(projection).subtracting(answer.projection))
            rows += answer.rows.map { (collection, $0) }
        }
        let ownerColumn = !missing.contains("owner_package_name")
        var listing = assemble(rows, packages: packages, ownerColumn: ownerColumn)
        listing.missingColumns = projection.filter(missing.contains)
        listing.degraded = missing.contains("owner_package_name") || missing.contains("relative_path")
        return listing
    }

    // MARK: copying

    public struct CopyResult: Sendable, Equatable {
        public enum Outcome: String, Sendable, Codable { case copied, skipped, failed }
        public let remotePath: String
        public let localPath: String?
        public let bytes: Int64
        public let outcome: Outcome
        public var note: String?
        /// Offload only: the hash both sides agreed on, and whether the phone's file was then removed.
        public var md5: String?
        public var phoneDeleted = false
        public init(remotePath: String, localPath: String?, bytes: Int64, outcome: Outcome, note: String? = nil,
                    md5: String? = nil, phoneDeleted: Bool = false) {
            self.remotePath = remotePath; self.localPath = localPath; self.bytes = bytes
            self.outcome = outcome; self.note = note; self.md5 = md5; self.phoneDeleted = phoneDeleted
        }
    }

    public struct CopyReport: Sendable, Equatable {
        public var results: [CopyResult] = []
        public var copied = 0
        public var skipped = 0
        public var failed = 0
        /// Files removed from the phone (Offload only).
        public var deleted = 0
        /// Bytes actually pulled (skipped files moved nothing).
        public var bytes: Int64 = 0
        public var stopped = false
        public init() {}
    }

    /// The folder Phase A/B copied into (`<destination>/Stock/<day>/`). Nothing is written there any more —
    /// stock media files into the destination's ordinary day folders — but files already under it are still
    /// recognised as stock, so rows catalogued from there keep their meaning.
    public static let legacyFolderName = "Stock"

    /// The folder for media with no capture day, no date in its name and no file date.
    public static let undatedFolder = "Undated"

    /// `yyyyMMdd`: the capture day in the Mac's calendar (MediaStore `datetaken`, which `decide` already falls
    /// back to `date_added` for), else the date in the name (`20261206_101010.jpg`), else `Undated`.
    public static func dayFolder(for item: StockItem, timeZone: TimeZone = .current) -> String {
        if let date = item.captureDate,
           let day = DateFolderOrganiser.folderName(forTimestamp: date.timeIntervalSince1970, timeZone: timeZone) {
            return day
        }
        return DateFolderOrganiser.folderName(forFileName: item.displayName) ?? undatedFolder
    }

    /// A display name that cannot climb out of its folder. nil when nothing usable is left.
    public static func safeFileName(_ item: StockItem) -> String? {
        for candidate in [item.displayName, (item.remotePath as NSString).lastPathComponent] {
            let name = candidate.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, name != ".", name != "..", !name.hasPrefix(".") { return name }
        }
        return nil
    }

    /// The folder `item` files into under the organiser's root: its day, resolved by `DateFolderOrganiser` —
    /// so a day that already has a project folder (`20260314 - Coast/`) keeps collecting, exactly as a
    /// MotionCam offload does — or `Undated`.
    public static func relativeFolder(for item: StockItem, organiser: inout DateFolderOrganiser,
                                      timeZone: TimeZone = .current) -> String {
        let day = dayFolder(for: item, timeZone: timeZone)
        return day == undatedFolder ? undatedFolder : organiser.relativePath(forDay: day)
    }

    /// Where `item` lands under `destination`: `<destination>/<yyyyMMdd>/<name>` (or the day's project
    /// folder), or `<destination>/Undated/<name>`. The same day folders MotionCam offloads use; never a
    /// separate `Stock/` root.
    public static func target(for item: StockItem, in destination: URL, timeZone: TimeZone = .current) -> URL? {
        var organiser = DateFolderOrganiser(root: destination)
        return target(for: item, in: destination, organiser: &organiser, timeZone: timeZone)
    }

    /// The same with an organiser that has already listed the destination, for a batch.
    public static func target(for item: StockItem, in destination: URL, organiser: inout DateFolderOrganiser,
                              timeZone: TimeZone = .current) -> URL? {
        guard let name = safeFileName(item) else { return nil }
        return destination
            .appendingPathComponent(relativeFolder(for: item, organiser: &organiser, timeZone: timeZone), isDirectory: true)
            .appendingPathComponent(name)
    }

    /// What a batch will write: items already present at their MediaStore size cost nothing in Copy mode;
    /// Offload pulls them again to verify them, one at a time, so the largest of them is enough.
    public static func bytesNeeded(_ items: [StockItem], destination: URL, mode: AndroidOffload.Mode = .copy) -> Int64 {
        var organiser = DateFolderOrganiser(root: destination)
        var needed: Int64 = 0, largestPresent: Int64 = 0
        for item in items {
            guard let t = target(for: item, in: destination, organiser: &organiser) else { continue }
            if AndroidOffload.localSize(t) == item.size { largestPresent = max(largestPresent, item.size) }
            else { needed += item.size }
        }
        return needed + (mode == .offload ? largestPresent : 0)
    }

    /// Copy each item to `<destination>/<day>/<name>`. In Copy mode the phone is never written to.
    ///
    /// In Offload mode nothing already on disk is trusted: every item is pulled afresh and its MD5 compared with
    /// the phone's, and only then is that one phone file removed (see `offloadOne`).
    ///
    /// Each file is pulled to `.<name>.mcvault-part` beside its target, its size checked against MediaStore's,
    /// and only then renamed into place, so a file at its final name is always complete. A same-size file
    /// already there is skipped; a different file with that name is left alone and the item fails, said
    /// out loud. `shouldStop` is polled between files, never mid-file.
    ///
    /// Every file that lands (or was already there at its size) is recorded in its day folder's stock
    /// marker (`.mcvault-stock.json`, see `Marker`): that, not the folder's name or the file's extension, is
    /// what lets the library tell this file apart from the MotionCam clips beside it.
    public static func copy(_ items: [StockItem], to destination: URL, serial: String?,
                            mode: AndroidOffload.Mode = .copy,
                            progress: ((Int, Int, Int64) -> Void)? = nil,
                            shouldStop: (() -> Bool)? = nil,
                            fileStarted: ((Int, URL) -> Void)? = nil,
                            fileFinished: ((Int, CopyResult) -> Void)? = nil) -> CopyReport {
        var report = CopyReport()
        let fm = FileManager.default
        var claimed = Set<String>()
        var seen = Set<String>()
        var done: Int64 = 0
        var organiser = DateFolderOrganiser(root: destination)

        /// The marker is what makes the file a stock row later; a copy whose marker cannot be written still
        /// landed, and is still catalogued from this batch's own facts, but the note says so.
        func marked(_ r: CopyResult, _ item: StockItem) -> CopyResult {
            guard let local = r.localPath else { return r }
            do { try Marker.record(item, at: URL(fileURLWithPath: local)); return r }
            catch {
                return CopyResult(remotePath: r.remotePath, localPath: r.localPath, bytes: r.bytes, outcome: r.outcome,
                                  note: [r.note, "stock marker not written: \(error)"].compactMap { $0 }.joined(separator: "; "))
            }
        }

        for (index, item) in items.enumerated() {
            if shouldStop?() == true { report.stopped = true; break }
            defer { progress?(index + 1, items.count, done) }

            func finish(_ r: CopyResult) {
                switch r.outcome {
                case .copied: report.copied += 1; report.bytes += r.bytes; done += r.bytes
                case .skipped: report.skipped += 1; done += item.size
                case .failed: report.failed += 1
                }
                if r.phoneDeleted { report.deleted += 1 }
                report.results.append(r)
                fileFinished?(index, r)
            }

            guard seen.insert(item.remotePath).inserted else {
                finish(CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .skipped,
                                  note: "listed twice; copied once"))
                continue
            }
            guard let target = target(for: item, in: destination, organiser: &organiser) else {
                finish(CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .failed,
                                  note: "no usable file name"))
                continue
            }
            let key = target.path.precomposedStringWithCanonicalMapping.lowercased()
            guard claimed.insert(key).inserted else {
                finish(CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .failed,
                                  note: "another item in this batch lands on the same name"))
                continue
            }
            if mode == .offload {
                finish(offloadOne(item, to: target, serial: serial) { fileStarted?(index, $0) })
                continue
            }
            if let existing = AndroidOffload.localSize(target) {
                finish(existing == item.size
                       ? marked(CopyResult(remotePath: item.remotePath, localPath: target.path, bytes: 0, outcome: .skipped,
                                           note: "already on disk"), item)
                       : CopyResult(remotePath: item.remotePath, localPath: target.path, bytes: 0, outcome: .failed,
                                    note: "a different file with this name is already on disk; left alone"))
                continue
            }

            let part = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).mcvault-part")
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: part)
                fileStarted?(index, part)
                try AndroidOffload.pull(item.remotePath, to: part, size: item.size, serial: serial)
                let got = AndroidOffload.localSize(part) ?? -1
                guard got == item.size else {
                    try? fm.removeItem(at: part)
                    finish(CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .failed,
                                      note: "copied \(max(0, got)) of \(item.size) bytes"))
                    continue
                }
                try fm.moveItem(at: part, to: target)
                finish(marked(CopyResult(remotePath: item.remotePath, localPath: target.path, bytes: item.size,
                                         outcome: .copied), item))
            } catch {
                try? fm.removeItem(at: part)
                finish(CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .failed,
                                  note: "\(error)"))
            }
        }
        return report
    }

    /// One item of an Offload: pull, check size and MD5 against the phone, store, record its stock marker, and
    /// only then remove the phone's file. Every way out before the last step leaves the phone as it was.
    private static func offloadOne(_ item: StockItem, to target: URL, serial: String?,
                                   started: (URL) -> Void) -> CopyResult {
        typealias A = AndroidOffload
        let fm = FileManager.default
        let part = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).mcvault-part")
        defer { try? fm.removeItem(at: part) }
        let existing = A.localSize(target)
        var evidence = A.Evidence(expectedSize: item.size, pull: .skippedExisting)
        var hash: String?
        var identical = false
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: part)
            started(part)
            try A.pull(item.remotePath, to: part, size: item.size, serial: serial)
            evidence.pull = .pulled(localSize: A.localSize(part) ?? -1)
        } catch {
            evidence.pull = .failed("\(error)")
        }
        if case .pulled(let got) = evidence.pull, got == item.size {
            (evidence.hash, hash) = A.checkHash(remote: A.RemoteFile(path: item.remotePath, size: item.size, mtime: nil),
                                                local: part, serial: serial)
            if existing != nil {
                // The same bytes already on disk stand; anything else with this name is left alone.
                if existing == item.size, let hash, A.md5(target) == hash { identical = true }
                else { evidence.conflict = true }
            }
        }
        if A.decide(mode: .offload, requireHash: true, evidence).outcome == .copied, !identical {
            do { try fm.moveItem(at: part, to: target) } catch { evidence.stored = false }
        }
        let verdict = A.decide(mode: .offload, requireHash: true, evidence)
        guard verdict.outcome == .copied, verdict.deletePhoneCopy else {
            return CopyResult(remotePath: item.remotePath, localPath: nil, bytes: 0, outcome: .failed,
                              note: verdict.note, md5: hash)
        }
        var result = CopyResult(remotePath: item.remotePath, localPath: target.path, bytes: item.size, outcome: .copied,
                                note: identical ? "already on disk; identical to the phone copy" : nil, md5: hash)
        // The marker carries what MediaStore knew (who shot it, when), and that goes with the phone's file.
        do { try Marker.record(item, at: target) } catch {
            result.note = "copied and verified, but kept on the phone: stock marker not written: \(error)"
            return result
        }
        if let serial, IPhone.isIPhone(serial) {
            do {
                if try IPhoneRoll.hasOtherParts(item.remotePath, serial: serial) {
                    result.note = "copied, and kept on the iPhone: deleting it would also delete its Live Photo motion or its edits, which are not copied"
                } else {
                    try A.removeFromIPhone(A.RemoteFile(path: item.remotePath, size: item.size, mtime: nil), serial: serial)
                    result.phoneDeleted = true
                }
            } catch { result.note = "copied and verified, but the phone copy could not be removed: \(error)" }
            return result
        }
        do {
            let q = A.shQuote(item.remotePath)
            // `rm -f` exits 0 for a name it never found, so ask whether the file is really gone.
            _ = try A.shell("rm -f \(q) && [ ! -e \(q) ]", serial: serial, timeout: 30)
            result.phoneDeleted = true
        } catch {
            result.note = "copied and verified, but the phone copy could not be removed: \(error)"
        }
        return result
    }
}
