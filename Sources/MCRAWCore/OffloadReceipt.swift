import Foundation

/// A durable record of one Copy or Offload batch: which phone, which folder, and per clip where it went,
/// its size and md5, and whether the phone copy was deleted. If a disk dies or is replaced, the receipt —
/// not anyone's memory — says what should be on it.
///
/// Written to `~/.mcvault/offloads/<ISO8601>-<serial>.json` (`MCVAULT_RECEIPTS_DIR` overrides the folder)
/// and rewritten after every file, so a batch interrupted half way still has an accurate receipt.
public struct OffloadReceipt: Codable, Sendable, Equatable {
    public var version = 1
    public var createdAt: Date
    public var finishedAt: Date?
    public var serial: String
    public var model: String?
    /// The batch's phone folder: its one root, or — for a batch drawn from several — the folder above them
    /// all (`/sdcard`), with the roots themselves in `sources` and each clip's own in `sourceRoot`.
    public var source: String
    /// Every phone folder the batch drew from, when there was more than one. Absent in older receipts.
    public var sources: [String]?
    public var destination: String
    public var mode: AndroidOffload.Mode
    public var hashVerified: Bool
    public var stopped = false
    public var clips: [AndroidOffload.FileResult]

    public init(createdAt: Date = Date(), serial: String, model: String?, source: String, sources: [String]? = nil,
                destination: String, mode: AndroidOffload.Mode, hashVerified: Bool,
                clips: [AndroidOffload.FileResult] = []) {
        self.createdAt = createdAt; self.serial = serial; self.model = model; self.source = source
        self.sources = sources
        self.destination = destination; self.mode = mode; self.hashVerified = hashVerified; self.clips = clips
    }

    /// Nothing but camera-roll files. MotionCam's history does not move on because of one.
    public var isStockOnly: Bool {
        !clips.isEmpty && clips.allSatisfy { $0.sourceRoot == PhoneGallery.stockSource }
    }

    public var copied: Int { clips.filter { $0.outcome == .copied }.count }
    public var skipped: Int { clips.filter { $0.outcome == .skipped }.count }
    public var failed: Int { clips.filter { $0.outcome == .failed }.count }
    public var deleted: Int { clips.filter(\.phoneDeleted).count }
    public var bytes: Int64 { clips.filter { $0.outcome == .copied }.reduce(0) { $0 + $1.size } }

    /// Basic-format ISO 8601 in UTC (no colons, so the name is safe everywhere), then the serial with
    /// anything path-hostile replaced — a network serial is `host:port`.
    public var fileName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let safe = serial.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }
        return "\(f.string(from: createdAt))-\(String(safe)).json"
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> OffloadReceipt {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(OffloadReceipt.self, from: data)
    }
}

public enum ReceiptStore {
    public static var directory: URL {
        if let raw = getenv("MCVAULT_RECEIPTS_DIR"), let dir = String(validatingUTF8: raw), !dir.isEmpty {
            return URL(fileURLWithPath: dir)
        }
        return URL(fileURLWithPath: NSString(string: "~/.mcvault/offloads").expandingTildeInPath)
    }

    @discardableResult
    public static func write(_ receipt: OffloadReceipt, to dir: URL = directory) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(receipt.fileName)
        try receipt.encoded().write(to: url, options: .atomic)
        return url
    }

    /// Every readable receipt, newest first. An unreadable file is skipped, not fatal.
    public static func load(from dir: URL = directory) -> [(url: URL, receipt: OffloadReceipt)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url), let r = try? OffloadReceipt.decode(data) else { return nil }
                return (url, r)
            }
            .sorted { $0.receipt.createdAt > $1.receipt.createdAt }
    }

    /// The newest receipt for a phone. Keyed on serial alone: a phone's model string can change (a
    /// rename, an OS update), and two phones of the same model must never share a history.
    /// A receipt of camera-roll files alone is passed over: it says nothing about which clips were brought over,
    /// and starting "new since" from it would hide the ones that were not.
    public static func newest(for serial: String, in receipts: [OffloadReceipt]) -> OffloadReceipt? {
        receipts.filter { $0.serial == serial && !$0.isStockOnly }.max { $0.createdAt < $1.createdAt }
    }
}

/// Accumulates a batch's results and keeps the receipt file current after every file.
public final class ReceiptWriter: @unchecked Sendable {
    public private(set) var receipt: OffloadReceipt
    public let directory: URL
    public private(set) var url: URL?
    public private(set) var lastError: Error?
    private let lock = NSLock()

    public init(_ receipt: OffloadReceipt, directory: URL = ReceiptStore.directory) {
        self.receipt = receipt
        self.directory = directory
    }

    public func record(_ result: AndroidOffload.FileResult) {
        lock.lock(); defer { lock.unlock() }
        receipt.clips.append(result)
        save()
    }

    @discardableResult
    public func finish(stopped: Bool) -> URL? {
        lock.lock(); defer { lock.unlock() }
        receipt.finishedAt = Date()
        receipt.stopped = stopped
        save()
        return url
    }

    private func save() {
        do { url = try ReceiptStore.write(receipt, to: directory) } catch { lastError = error }
    }
}

// MARK: - New since last offload

extension AndroidOffload {
    public struct NewSince: Sendable, Equatable {
        public let count: Int
        public let since: Date
        /// Remote paths of the new clips, for marking rows in the browser.
        public let paths: Set<String>

        /// Public so a caller that *knows* what it holds (a fixture, a test, the snapshot harness) can stand one
        /// up without going through `OffloadReceipt`: the receipt path is for clips that were really compared.
        public init(count: Int, since: Date, paths: Set<String>) {
            self.count = count
            self.since = since
            self.paths = paths
        }
    }

    /// Clips on the phone that arrived after the newest receipt.
    ///
    /// A clip is *known* when the receipt holds a successfully copied (or already present) clip with the
    /// same name and size — so a clip whose mtime was bumped by a phone-side move is still known. A clip
    /// is *new* when it is not known and is dated at or after the batch started; one that was already on
    /// the phone then and deliberately left out of the batch is not "new since". A clip with no date
    /// counts as new rather than being silently hidden.
    ///
    /// No receipt → nil: there is nothing to be new *since*.
    public static func newSince(_ files: [RemoteFile], receipt: OffloadReceipt?) -> NewSince? {
        guard let receipt else { return nil }
        struct Key: Hashable { let name: String; let size: Int64 }
        let known = Set(receipt.clips.filter { $0.outcome != .failed }
            .map { Key(name: $0.name, size: $0.size) })
        let cutoff = Int64(receipt.createdAt.timeIntervalSince1970.rounded(.down))
        let fresh = files.filter { f in
            guard f.name.lowercased().hasSuffix(".mcraw"), !known.contains(Key(name: f.name, size: f.size)) else { return false }
            guard let m = f.mtime else { return true }
            return m >= cutoff
        }
        return NewSince(count: fresh.count, since: receipt.createdAt, paths: Set(fresh.map(\.path)))
    }
}
