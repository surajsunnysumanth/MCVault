import Foundation

/// A phone can keep MotionCam recordings in more than one place at once: a current build writes DirectLog
/// movies to `DCIM/MotionCam` while an older install (or the owner's own setting) left `.mcraw` containers in
/// `Documents/MotionCam`. Taking the first folder that exists hid the other one completely — the phone page
/// showed 7 clips of 29, and nothing on screen said a second folder existed.
///
/// So a phone has a list of roots, in priority order, and everything that reads the phone reads all of them:
/// the listing for "new since" and the sidebar counts, the browser's combined view, and the transfer, which
/// files each clip relative to its own root and records that root in the receipt.
extension AndroidOffload {
    /// Every candidate folder that holds anything, in priority order. One root nested inside another is
    /// listed once (as the outer one), so no file can appear twice.
    public static func discoverSources(serial: String? = nil,
                                       candidates: [String]? = nil) -> [String] {
        var found: [String] = []
        for candidate in (candidates ?? (IPhone.isIPhone(serial) ? IPhone.roots : candidateSources)).map(trimSlash) {
            if found.contains(where: { isUnder(candidate, root: $0) || isUnder($0, root: candidate) }) { continue }
            if let entries = try? listFolder(candidate, serial: serial), !entries.isEmpty {
                found.append(candidate)
            }
        }
        return found
    }

    /// `path` is `root` or inside it. A plain prefix test would put `/sdcard/MotionCamera` under
    /// `/sdcard/MotionCam`.
    public static func isUnder(_ path: String, root: String) -> Bool {
        let p = trimSlash(path), r = trimSlash(root)
        return p == r || p.hasPrefix(r == "/" ? "/" : r + "/")
    }

    /// The root a remote path belongs to: the deepest of `roots` that contains it.
    public static func sourceRoot(for path: String, in roots: [String]) -> String? {
        roots.map(trimSlash).filter { isUnder(path, root: $0) }.max { $0.count < $1.count }
    }

    /// `path` relative to its own root (no leading slash). A path under none of `roots` falls back to the
    /// old single-source rule — strip `fallback` when it is a prefix — so a caller that passes one `source`
    /// gets exactly the layout it always got.
    public static func relativePath(_ path: String, roots: [String], fallback: String) -> String {
        var relative = path
        if let root = sourceRoot(for: path, in: roots) {
            relative = String(path.dropFirst(root.count))
        } else {
            let base = trimSlash(fallback)
            if relative.hasPrefix(base) { relative = String(relative.dropFirst(base.count)) }
        }
        return relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// What a root is called where space is short: the folder that distinguishes it. `DCIM/MotionCam` →
    /// `DCIM`, `Documents/MotionCam` → `DOCUMENTS`, `/sdcard/MotionCam` → `MOTIONCAM`.
    public static func sourceLabel(_ root: String) -> String { sourceName(root).uppercased() }

    /// The same, in ordinary case, for breadcrumbs and the sidebar: `DCIM`, `Documents`, `MotionCam`.
    public static func sourceName(_ root: String) -> String {
        let r = trimSlash(root)
        let last = (r as NSString).lastPathComponent
        let parent = ((r as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let storage = ["sdcard", "0", "primary", "emulated", "self", "iPhone", ""]
        if last.caseInsensitiveCompare("MotionCam") == .orderedSame, !storage.contains(parent) { return parent }
        return last.isEmpty ? r : last
    }

    /// What each root is called beside the others. MotionCam's folders are told apart by where they are
    /// (`DCIM`, `Documents`), which says nothing once another app's folder in DCIM is listed too: then they
    /// carry the app's name, with the place only when MotionCam has several.
    public static func sourceName(_ root: String, among roots: [String]) -> String {
        func isBlackmagic(_ r: String) -> Bool { (trimSlash(r) as NSString).lastPathComponent == "Blackmagic Camera" }
        if isBlackmagic(root) { return "Blackmagic" }
        guard roots.contains(where: isBlackmagic) else { return sourceName(root) }
        let name = sourceName(root)
        if roots.filter({ !isBlackmagic($0) }).count < 2 || name == "MotionCam" { return "MotionCam" }
        return "MotionCam \(name)"
    }

    /// The deepest folder holding every root: `/sdcard` for `DCIM/MotionCam` and `Documents/MotionCam`.
    public static func commonParent(_ roots: [String]) -> String {
        let parts = roots.map { trimSlash($0).split(separator: "/").map(String.init) }
        guard var common = parts.first else { return "/" }
        for p in parts.dropFirst() { common = Array(zip(common, p).prefix { $0 == $1 }.map(\.0)) }
        return "/" + common.joined(separator: "/")
    }

    /// The roots a batch of files actually draws from, in the order of `roots`.
    public static func roots(of files: [RemoteFile], in roots: [String]) -> [String] {
        let used = Set(files.compactMap { sourceRoot(for: $0.path, in: roots) })
        return roots.map(trimSlash).filter(used.contains)
    }

    /// What a receipt calls the batch's source: its one root, or the folder above all of them.
    public static func batchSource(_ files: [RemoteFile], roots: [String], fallback: String) -> String {
        let used = self.roots(of: files, in: roots)
        if used.count == 1 { return used[0] }
        if used.count > 1 { return commonParent(used) }
        return trimSlash(fallback)
    }

    /// Every recording under every root, recursively, and the roots that could not be read. One root
    /// failing — unplugged mid-way, renamed, emptied and removed by an offload — leaves the others listed.
    public struct RootsListing: Sendable, Equatable {
        public var files: [RemoteFile] = []
        /// Root → the phone's message.
        public var failures: [String: String] = [:]
        public init(files: [RemoteFile] = [], failures: [String: String] = [:]) {
            self.files = files; self.failures = failures
        }
    }

    public static func list(roots: [String], serial: String? = nil, timeout: TimeInterval? = nil) -> RootsListing {
        var out = RootsListing()
        var seen = Set<String>()
        for root in roots.map(trimSlash) {
            do {
                for f in try list(source: root, serial: serial, timeout: timeout) where seen.insert(f.path).inserted {
                    out.files.append(f)
                }
            } catch Failure.nothingFound {
                continue        // an empty root is empty, not broken
            } catch {
                out.failures[root] = "\(error)"
            }
        }
        return out
    }

    /// The top level of several folders as one listing (the browser's combined view), and the folders that
    /// could not be read.
    public struct FoldersListing: Sendable, Equatable {
        public var entries: [RemoteEntry] = []
        public var failures: [String: String] = [:]
        public init(entries: [RemoteEntry] = [], failures: [String: String] = [:]) {
            self.entries = entries; self.failures = failures
        }
    }

    public static func listFolders(_ dirs: [String], serial: String?, timeout: TimeInterval = 20) -> FoldersListing {
        var out = FoldersListing()
        var seen = Set<String>()
        for dir in dirs.map(trimSlash) {
            do {
                for e in try listFolder(dir, serial: serial, timeout: timeout) where seen.insert(e.path).inserted {
                    out.entries.append(e)
                }
            } catch {
                out.failures[dir] = "\(error)"
            }
        }
        return out
    }
}
