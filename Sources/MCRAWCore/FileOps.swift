import Foundation
import Darwin

/// File-level operations that a library of media actually needs: put a clip in the Trash, put it back, and
/// rename a folder without losing track of what is inside it.
///
/// Trash is the safe default and remembers where each file went. Permanent deletion is a separate explicit
/// operation; it removes only named regular files and never recursively deletes a directory.
///
/// The two filesystem steps are separated from the catalogue's bookkeeping on purpose: this type moves files
/// and reports what happened, and the caller updates its rows. The trash step is injectable so tests can watch
/// it without writing to the owner's real Trash.
public enum FileOps {

    /// One file that was (or was meant to be) moved, and where it went.
    public struct Moved: Sendable, Equatable {
        public let source: URL
        public let destination: URL?
        public let error: String?

        public var ok: Bool { destination != nil }
        public init(source: URL, destination: URL?, error: String?) {
            self.source = source
            self.destination = destination
            self.error = error
        }
    }

    public struct Failure: Error, CustomStringConvertible {
        public let reason: String
        public var description: String { reason }
    }

    // MARK: - Trash

    /// The Finder's Trash. On an external volume this is `<volume>/.Trashes/<uid>`, which is why the returned
    /// URL matters: it is the only way back.
    public static func toSystemTrash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let destination = resulting as URL? else {
            throw Failure(reason: "the Trash did not say where \(url.lastPathComponent) went")
        }
        return destination
    }

    /// Move each file to the Trash. A failure on one does not stop the others: the report says which.
    public static func trash(_ urls: [URL],
                             using move: (URL) throws -> URL = FileOps.toSystemTrash) -> [Moved] {
        urls.map { url in
            do { return Moved(source: url, destination: try move(url), error: nil) }
            catch { return Moved(source: url, destination: nil, error: "\(error)") }
        }
    }

    /// Put trashed files back where they came from. Sources are re-made if the folder went too.
    public static func restore(_ moved: [Moved]) -> [Moved] {
        let fm = FileManager.default
        return moved.compactMap { item -> Moved? in
            guard let from = item.destination else { return nil }
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: from.path, isDirectory: &isDirectory) else {
                return Moved(source: from, destination: nil,
                             error: "\(from.lastPathComponent) is no longer in the Trash")
            }
            let to = item.source
            let parent = to.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            // Never overwrite: a file that reappeared at the old path is somebody else's now.
            guard !fm.fileExists(atPath: to.path) else {
                return Moved(source: from, destination: nil,
                             error: "\(to.lastPathComponent) already exists at its old path")
            }
            do {
                try fm.moveItem(at: from, to: to)
                return Moved(source: from, destination: to, error: nil)
            } catch {
                return Moved(source: from, destination: nil, error: "\(error)")
            }
        }
    }

    // MARK: - Permanent deletion

    public struct Deleted: Sendable {
        public let source: URL
        public let bytes: Int64
        public let error: String?
        public var ok: Bool { error == nil }
    }

    public struct Identity: Sendable, Equatable {
        let device: UInt64
        let inode: UInt64
        let bytes: Int64
        let modified: Date
    }

    /// Capture identity at confirmation time; a missing/non-regular file has no deletion authority.
    public static func identity(of url: URL) throws -> Identity {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else {
            throw Failure(reason: "only identifiable regular files can be permanently deleted")
        }
        return Identity(device: device.uint64Value, inode: inode.uint64Value,
                        bytes: size.int64Value, modified: modified)
    }

    public static func identities(for urls: [URL]) -> [URL: Identity] {
        urls.reduce(into: [:]) { result, url in
            result[url] = try? identity(of: url)
        }
    }

    /// Remove only the explicit regular files. Never recurse into folders or follow symbolic links.
    /// Bytes are logical file sizes, not a guarantee about free space (snapshots/clones may retain blocks).
    public static func deletePermanently(_ urls: [URL], expected: [URL: Identity]? = nil) -> [Deleted] {
        urls.map { url in
            do {
                let current = try identity(of: url)
                if let expected, expected[url] != current {
                    throw Failure(reason: "file changed or was unavailable when confirmation opened; review it again")
                }
                let bytes = current.bytes
                // unlink cannot recursively remove a directory, even if the path changes after validation.
                guard url.path.withCString({ Darwin.unlink($0) }) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                return Deleted(source: url, bytes: bytes, error: nil)
            } catch {
                return Deleted(source: url, bytes: 0, error: "\(error)")
            }
        }
    }

    // MARK: - Rename

    /// Is `name` something a Mac file system will accept as one component?
    public static func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return false }
        return trimmed.count <= 255 && !trimmed.contains("/") && !trimmed.contains(":")
    }

    /// Rename a file or folder in place and return its new URL.
    ///
    /// The extension is kept when the new name does not carry one: renaming `261129_172301_VIDEO_117mm.mov` to
    /// `Take 3` gives `Take 3.mov`, because a movie without `.mov` stops being a movie to everything else —
    /// the catalogue's own DirectLog recognition included.
    public static func rename(_ url: URL, to name: String) throws -> URL {
        guard isValidName(name) else {
            throw Failure(reason: "“\(name)” cannot be a file name: no slashes or colons, and not empty")
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var target = trimmed
        let extensionOf = url.pathExtension
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        if !isFolder, !extensionOf.isEmpty, (trimmed as NSString).pathExtension.isEmpty {
            target = "\(trimmed).\(extensionOf)"
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(target)
        guard destination.standardizedFileURL != url.standardizedFileURL else { return url }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw Failure(reason: "“\(target)” already exists in that folder")
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// The path rewrite a folder rename implies: every path under `folder` moves under `newFolder`.
    ///
    /// Returned as old → new rather than applied, so the caller can do it in one catalogue transaction and
    /// report it. Paths outside the folder are not in the map: a sibling with a similar prefix (`…/20261129x`)
    /// must not be swept up by a string match, so the prefix test includes the separator.
    public static func rewrittenPaths(afterRenaming folder: String, to newFolder: String,
                                      among paths: [String]) -> [String: String] {
        let old = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let new = newFolder.hasSuffix("/") ? String(newFolder.dropLast()) : newFolder
        guard old != new else { return [:] }
        var map: [String: String] = [:]
        for path in paths {
            if path == old { map[path] = new; continue }
            let prefix = old + "/"
            guard path.hasPrefix(prefix) else { continue }
            map[path] = new + "/" + String(path.dropFirst(prefix.count))
        }
        return map
    }
}
