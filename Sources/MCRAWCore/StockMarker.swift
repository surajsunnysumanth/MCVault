import Foundation

extension StockCamera {

    /// The record `copy` leaves in each day folder it writes into: `.mcvault-stock.json`, naming every file it
    /// put there (or found there at its MediaStore size) with what MediaStore said about it.
    ///
    /// Stock media now shares the destination's ordinary day folders with MotionCam's clips, so neither the
    /// folder (`20260314/`) nor the extension (`.jpg`, `.mp4`, a phone `.mov`) can say what a file is. The
    /// marker does: a file is stock when — and only when — its own folder's marker lists its name at its
    /// current size. Anything else in that folder, whatever it is called, is not stock, and an ordinary scan
    /// still never picks up a photo or a phone movie at all.
    ///
    /// Hidden (a dot file, skipped by the scanner and by Finder), small, rewritten atomically, and only ever
    /// added to. The MediaStore facts it carries let a later re-index (or a Trash restore) keep the owner app
    /// and capture time without asking the phone again.
    public enum Marker {
        public static let fileName = ".mcvault-stock.json"

        struct Entry: Codable, Equatable {
            var size: Int64
            var remotePath: String
            var displayName: String
            var kind: Kind
            var mime: String
            var owner: String?
            var ownerConfident: Bool
            /// Milliseconds since 1970, as MediaStore keeps it.
            var capturedMs: Int64?
            var duration: Double?
            var width: Int
            var height: Int
            var orientation: Int?
            var mediaStoreId: Int64?

            init(_ item: StockItem) {
                size = item.size; remotePath = item.remotePath; displayName = item.displayName; kind = item.kind
                mime = item.mime; owner = item.ownerPackage; ownerConfident = item.ownerConfident
                capturedMs = item.captureDate.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
                duration = item.duration; width = item.width; height = item.height
                orientation = item.orientation; mediaStoreId = item.mediaStoreId
            }

            var item: StockItem {
                StockItem(remotePath: remotePath, displayName: displayName, size: size,
                          captureDate: capturedMs.map { Date(timeIntervalSince1970: Double($0) / 1000) },
                          duration: duration, width: width, height: height, orientation: orientation, mime: mime,
                          ownerPackage: owner, kind: kind, ownerConfident: ownerConfident, mediaStoreId: mediaStoreId)
            }
        }

        struct Document: Codable {
            var version = 1
            /// Keyed by the file's name in this folder.
            var files: [String: Entry] = [:]
        }

        static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

        // A scan asks once per DirectLog-named movie; the marker is read once per folder per change.
        private static let lock = NSLock()
        nonisolated(unsafe) private static var cache: [String: (stamp: Date, files: [String: Entry])] = [:]

        static func load(_ folder: URL) -> [String: Entry] {
            let marker = url(in: folder)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: marker.path),
                  let stamp = attrs[.modificationDate] as? Date else { return [:] }
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            lock.lock()
            if let hit = cache[folder.path], hit.stamp == stamp { lock.unlock(); return hit.files }
            lock.unlock()
            // A marker is a few hundred bytes a file; one far beyond that is not one `copy` wrote.
            guard size < 16_000_000, let data = try? Data(contentsOf: marker),
                  let doc = try? JSONDecoder().decode(Document.self, from: data) else { return [:] }
            lock.lock(); cache[folder.path] = (stamp, doc.files); lock.unlock()
            return doc.files
        }

        /// Add (or refresh) `item` as the file at `file`, in `file`'s own folder.
        public static func record(_ item: StockItem, at file: URL) throws {
            let folder = file.deletingLastPathComponent()
            let marker = url(in: folder)
            lock.lock(); defer { lock.unlock() }
            var doc = Document()
            if let data = try? Data(contentsOf: marker) {
                // An unreadable marker is not silently replaced: it may be listing files this copy did not make.
                guard let existing = try? JSONDecoder().decode(Document.self, from: data) else {
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: marker.path])
                }
                doc = existing
            }
            var entry = Entry(item)
            // What is on disk is what the marker vouches for.
            if let onDisk = AndroidOffload.localSize(file) { entry.size = onDisk }
            doc.files[file.lastPathComponent] = entry
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(doc).write(to: marker, options: .atomic)
            cache[folder.path] = nil
        }

        /// What the marker says about the file at `path` — nil unless its folder's marker lists this name at the
        /// file's current size. A file that has since been replaced by a different one is not vouched for.
        public static func item(forFile path: String) -> StockItem? {
            let url = URL(fileURLWithPath: (path as NSString).standardizingPath)
            guard let entry = load(url.deletingLastPathComponent())[url.lastPathComponent],
                  let size = AndroidOffload.localSize(url), size == entry.size else { return nil }
            return entry.item
        }

        /// Every file the marker in `folder` vouches for, by name.
        public static func listed(in folder: URL) -> [String] {
            load(folder).keys.filter { item(forFile: folder.appendingPathComponent($0).path) != nil }.sorted()
        }
    }
}
