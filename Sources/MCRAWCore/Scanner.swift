import Foundation

public struct ScanProgress: Sendable {
    public var completed: Int
    public var total: Int
    public var current: String
}

public enum Scanner {
    /// Recursively finds `.mcraw` files. Follows directory symlinks but not file symlinks,
    /// and skips package descendants other than the ones we care about.
    public static func discover(roots: [URL]) -> [URL] {
        var found: [URL] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .nameKey]
        for root in roots {
            guard let en = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let url as URL in en {
                switch url.pathExtension.lowercased() {
                case "mcraw":
                    found.append(url)
                case "mlv":
                    found.append(url)
                case "mov":
                    // Only MotionCam's DirectLog recordings: the same drives hold project proxies and
                    // renders as .mov, and a shot catalogue is not a media library. A movie the stock source
                    // copied into a day folder (its stock marker lists it) is the phone camera's, never
                    // DirectLog, whatever its name says; it is catalogued by `StockCamera.index`, not by a scan.
                    // Photos and phone .mp4s are never discovered at all, marker or not.
                    if DirectLog.recognise(filename: url.lastPathComponent) != nil,
                       !StockCamera.isStockPath(url.path) { found.append(url); continue }
                    fallthrough
                case "mp4":
                    // The Blackmagic Camera app. Its cinema cameras and Resolve's renders share the naming, so
                    // the few files named this way are asked what wrote them.
                    if BlackmagicCamera.recognise(path: url.path), !StockCamera.isStockPath(url.path),
                       BlackmagicCamera.isRecording(at: url) { found.append(url) }
                default:
                    break
                }
            }
        }
        return found
    }

    /// Volume label: `/Volumes/SEAGATESSD/...` → `SEAGATESSD`; cloud storage paths keep their provider name.
    public static func volumeName(for path: String) -> String {
        if path.hasPrefix("/Volumes/") {
            let rest = path.dropFirst("/Volumes/".count)
            return String(rest.split(separator: "/").first ?? "Volumes")
        }
        if path.contains("/Library/CloudStorage/") {
            let parts = path.split(separator: "/")
            if let i = parts.firstIndex(of: "CloudStorage"), i + 1 < parts.count {
                let p = String(parts[i + 1])
                return p.split(separator: "-").first.map(String.init) ?? p
            }
        }
        return "Macintosh HD"
    }

    /// One file's row. A file the stock marker vouches for (or under the legacy `Stock/<day>/`) with a photo or
    /// video extension is a stock row (a Trash restore, say); `discover` never hands such a file to a scan.
    public static func indexOne(url: URL) throws -> Catalog.IndexResult {
        if StockCamera.isStockPath(url.path), StockCamera.mediaKind(forExtension: url.pathExtension) != nil {
            return try StockCamera.indexResult(url: url, item: nil, device: nil)
        }
        let ext = url.pathExtension.lowercased()
        if ext == "mp4" || (ext == "mov" && DirectLog.recognise(filename: url.lastPathComponent) == nil) {
            return try BlackmagicCamera.indexOne(url: url)
        }
        if ext == "mov" { return try DirectLog.indexOne(url: url) }
        if url.pathExtension.lowercased() == "mlv" { return try MLV.indexOne(url: url) }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let c = try MCRAWContainer.parse(handle: fh, size: size)

        let first = try c.frameMetadata(at: 0, handle: fh)
        let mid = try c.frameMetadata(at: 0.5, handle: fh)

        let extra = c.extraData
        let pp = c.postProcess
        let appMeta = pp["metadata"] as? [String: String] ?? [:]
        let appVersion: String? = {
            guard let major = appMeta["version.major"] else { return nil }
            let minor = appMeta["version.minor"] ?? "0"
            let build = appMeta["version.build"] ?? "0"
            return "\(major).\(minor).\(build)"
        }()

        let lens = c.doubleArray("focalLengths")?.first
        let aperture = c.doubleArray("apertures")?.first
        let gpsLat = pp["gpsLatitude"] as? Double
        let gpsLon = pp["gpsLongitude"] as? Double
        // MotionCam writes 0/0 when location is disabled.
        let hasGPS = (gpsLat ?? 0) != 0 && (gpsLon ?? 0) != 0

        let clip = Clip(
            path: url.path,
            fingerprint: c.fingerprint,
            volume: volumeName(for: url.path),
            fileSize: size,
            mtime: mtime,
            shotAt: FilenameTimestamp.parse(url.lastPathComponent)?.timeIntervalSince1970,
            containerVersion: Int(c.containerVersion),
            numFrames: c.frameCount,
            durationS: c.durationSeconds,
            fps: c.medianFrameRate,
            width: first?.width ?? 0,
            height: first?.height ?? 0,
            iso: first?.iso,
            lensMM: lens,
            aperture: aperture,
            exposureNs: first?.exposureTimeNs,
            focusDistance: first?.focusDistance,
            isBinned: first?.isBinned,
            cfa: c.string("sensorArrangment"),
            orientation: (c.metadata["sensorOrientation"] as? Int),
            deviceModel: c.deviceModel,
            cameraId: c.cameraId,
            appVersion: appVersion,
            captureMode: pp["captureMode"] as? String,
            hasAudio: (extra["audioChannels"] as? Int ?? 0) > 0,
            audioRate: extra["audioSampleRate"] as? Int,
            audioChannels: extra["audioChannels"] as? Int,
            hasGyro: false,   // set from the container tail in a later pass
            hasAccel: false,
            gpsLat: hasGPS ? gpsLat : nil,
            gpsLon: hasGPS ? gpsLon : nil,
            gpsAlt: hasGPS ? (pp["gpsAltitude"] as? Double) : nil,
            numSegments: c.metadata["numSegments"] as? Int,
            present: true,
            indexedAt: Date().timeIntervalSince1970
        )

        _ = mid // second sample reserved for exposure-variation metrics
        let frames = c.offsets.enumerated().map { i, o in
            FrameRow(index: i, timestampNs: o.timestampNs, offset: o.offset)
        }
        return Catalog.IndexResult(clip: clip, frames: frames)
    }

    /// Indexes every clip found under `roots`, writing to `catalog`. Parsing runs in parallel;
    /// sqlite writes stay on the calling thread because a single connection is not thread-safe.
    public static func scan(roots: [URL], catalog: Catalog, progress: (@Sendable (ScanProgress) -> Void)? = nil) -> (ok: Int, failed: [(String, String)], seconds: Double) {
        let t0 = Date()
        let files = discover(roots: roots)
        var ok = 0
        var failed: [(String, String)] = []
        var done = 0

        // Bounded parallelism: header parsing is seek-heavy, so too many concurrent readers
        // on a spinning disk or an SMB share will make things worse, not better.
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 6
        let lock = NSLock()
        var results: [Catalog.IndexResult] = []

        for url in files {
            queue.addOperation {
                do {
                    let r = try indexOne(url: url)
                    lock.lock(); results.append(r); done += 1
                    let d = done
                    lock.unlock()
                    progress?(ScanProgress(completed: d, total: files.count, current: url.lastPathComponent))
                } catch {
                    lock.lock(); failed.append((url.path, "\(error)")); done += 1
                    let d = done
                    lock.unlock()
                    progress?(ScanProgress(completed: d, total: files.count, current: url.lastPathComponent))
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()

        var newPaths: [String] = []
        for r in results {
            let isNew = (try? catalog.rowId(atPath: r.clip.path)) == nil
            do { try catalog.upsert(r); ok += 1; if isNew { newPaths.append(r.clip.path) } }
            catch { failed.append((r.clip.path, "\(error)")) }
        }
        // Files moved outside the app keep their annotations and poster: the old row adopts the new path.
        _ = try? catalog.adoptMovedFiles(newPaths: newPaths)
        return (ok, failed, Date().timeIntervalSince(t0))
    }
}
