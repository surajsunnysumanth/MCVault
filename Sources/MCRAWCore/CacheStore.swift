import Foundation

/// Where MCVault keeps its files, split into what can be thrown away and what cannot.
///
/// The distinction is the whole point of this type: a poster is a rendering of a frame that the app can
/// make again, so losing it costs a rescan; the catalogue, the LUTs and the move journal are the only
/// copies of something the user made or tuned, so nothing here may ever purge them.
///
/// The cache root is stored in `~/.mcvault/cache.json` rather than in `UserDefaults`, because `mcindex`
/// is a separate binary and both must agree on where the posters live.
public enum VaultPaths {
    /// `MCVAULT_HOME` overrides the data directory. Tests need a sandbox that is not the real catalogue, and
    /// a second install or a demo library is a legitimate use of the same switch.
    public static var dataRoot: URL {
        if let raw = getenv("MCVAULT_HOME"), let path = String(validatingUTF8: raw), !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        return URL(fileURLWithPath: NSString(string: "~/.mcvault").expandingTildeInPath)
    }

    /// Files that are unambiguously user data.
    public static var catalogue: URL { dataRoot.appendingPathComponent("prototype.db") }
    public static var luts: URL { dataRoot.appendingPathComponent("luts") }
    public static var moves: URL { dataRoot.appendingPathComponent("moves.json") }
    public static var offloads: URL { dataRoot.appendingPathComponent("offloads") }
    /// Sound that Resolve projects play from while their clips are mounted (see `LocalSound`).
    public static var sound: URL { dataRoot.appendingPathComponent("sound") }
    public static var magicLanternSound: URL { dataRoot.appendingPathComponent("audio") }

    struct Config: Codable { var cacheRoot: String? }

    static var configURL: URL { dataRoot.appendingPathComponent("cache.json") }

    /// The cache root, or `dataRoot` when the user has not moved it.
    public static var cacheRoot: URL {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(Config.self, from: data),
              let path = config.cacheRoot, !path.isEmpty else { return dataRoot }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    public static var isCacheRelocated: Bool { cacheRoot.standardizedFileURL != dataRoot.standardizedFileURL }

    public static var posters: URL { cacheRoot.appendingPathComponent("thumbs") }
    public static var frameDumps: URL { cacheRoot.appendingPathComponent("frame-dumps") }

    public static func posterURL(_ clipId: Int64) -> URL {
        posters.appendingPathComponent("\(clipId).jpg")
    }
}

public struct CacheReport: Sendable, Equatable {
    public var posterCount = 0
    public var posterBytes: Int64 = 0
    public var dumpCount = 0
    public var dumpBytes: Int64 = 0
    public var root: URL = VaultPaths.cacheRoot

    public var totalBytes: Int64 { posterBytes + dumpBytes }
    public var isEmpty: Bool { posterCount == 0 && dumpCount == 0 }
}

public enum CacheStore {
    /// Sizes are walked, not cached: this is a few hundred files, and a stale size readout is worse than
    /// a quarter-second wait behind a spinner.
    public static func report(root: URL = VaultPaths.cacheRoot) -> CacheReport {
        var report = CacheReport()
        report.root = root
        let fm = FileManager.default

        func walk(_ dir: URL, into count: inout Int, bytes: inout Int64) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for name in names {
                let url = dir.appendingPathComponent(name)
                guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { continue }
                if attrs[.type] as? FileAttributeType == .typeDirectory {
                    walk(url, into: &count, bytes: &bytes)
                } else {
                    count += 1
                    bytes += (attrs[.size] as? Int64) ?? 0
                }
            }
        }
        walk(VaultPaths.posters, into: &report.posterCount, bytes: &report.posterBytes)
        walk(VaultPaths.frameDumps, into: &report.dumpCount, bytes: &report.dumpBytes)
        // Early builds wrote a single dump beside the database; count it so the number matches reality.
        for legacy in ["last-frame.nv12", "last-frame.bgra"] {
            let url = VaultPaths.dataRoot.appendingPathComponent(legacy)
            if let attrs = try? fm.attributesOfItem(atPath: url.path), let size = attrs[.size] as? Int64 {
                report.dumpCount += 1
                report.dumpBytes += size
            }
        }
        return report
    }

    @discardableResult
    public static func clearPosters() -> Int {
        removeChildren(of: VaultPaths.posters, matching: nil)
    }

    @discardableResult
    public static func clearDumps() -> Int {
        var removed = removeChildren(of: VaultPaths.frameDumps, matching: nil)
        for legacy in ["last-frame.nv12", "last-frame.bgra"] {
            let url = VaultPaths.dataRoot.appendingPathComponent(legacy)
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    private static func removeChildren(of dir: URL, matching ext: String?) -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return 0 }
        var removed = 0
        for name in names where ext == nil || name.hasSuffix(ext!) {
            if (try? fm.removeItem(at: dir.appendingPathComponent(name))) != nil { removed += 1 }
        }
        return removed
    }

    public enum RelocateError: Error, CustomStringConvertible {
        case notADirectory(String)
        case notWritable(String)
        case insideDataRoot(String)

        public var description: String {
            switch self {
            case .notADirectory(let p): return "\(p) is not a folder"
            case .notWritable(let p): return "\(p) is not writable"
            case .insideDataRoot(let p):
                return "\(p) is inside ~/.mcvault — choose a folder outside it, or the cache cannot be cleared independently of the catalogue"
            }
        }
    }

    /// Point the cache at `url`, moving existing posters there so the grid does not go blank.
    ///
    /// Refuses a destination inside `~/.mcvault`: the point of relocating is to separate disposable data from
    /// the catalogue, and putting it in a subfolder of the data root defeats that.
    public static func relocate(to url: URL, migrate: Bool = true) throws -> Int {
        let fm = FileManager.default
        let target = url.standardizedFileURL
        guard target.path != VaultPaths.dataRoot.standardizedFileURL.path,
              !target.path.hasPrefix(VaultPaths.dataRoot.standardizedFileURL.path + "/") else {
            throw RelocateError.insideDataRoot(target.path)
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else {
            throw RelocateError.notADirectory(target.path)
        }
        guard fm.isWritableFile(atPath: target.path) else {
            throw RelocateError.notWritable(target.path)
        }

        var moved = 0
        if migrate {
            let source = VaultPaths.posters
            if let names = try? fm.contentsOfDirectory(atPath: source.path) {
                let dest = target.appendingPathComponent("thumbs")
                try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
                for name in names {
                    let from = source.appendingPathComponent(name)
                    let to = dest.appendingPathComponent(name)
                    if fm.fileExists(atPath: to.path) { continue }
                    if (try? fm.moveItem(at: from, to: to)) != nil { moved += 1 }
                }
            }
        }

        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let config = VaultPaths.Config(cacheRoot: target.path)
        try fm.createDirectory(at: VaultPaths.dataRoot, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(config)
        try data.write(to: VaultPaths.configURL, options: .atomic)
        return moved
    }

    /// Put the cache back beside the catalogue.
    public static func relocateToDefault(migrate: Bool = true) throws {
        guard isCacheRelocatedAvailable else { return }
        let fm = FileManager.default
        let source = VaultPaths.posters
        if migrate, let names = try? fm.contentsOfDirectory(atPath: source.path) {
            let dest = VaultPaths.dataRoot.appendingPathComponent("thumbs")
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for name in names {
                let to = dest.appendingPathComponent(name)
                if fm.fileExists(atPath: to.path) { continue }
                try? fm.moveItem(at: source.appendingPathComponent(name), to: to)
            }
        }
        try? fm.removeItem(at: VaultPaths.configURL)
    }

    private static var isCacheRelocatedAvailable: Bool { VaultPaths.isCacheRelocated }
}
