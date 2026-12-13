import Foundation

/// Export a single frame as a DNG.
///
/// The DNG is not synthesised here: `mcraw4vulkan dng` already publishes every frame of a clip as a
/// 16-bit Bayer DNG carrying the container's own metadata (CFA pattern, black/white levels, colour
/// matrices, as-shot neutral, exposure), which is exactly the file a stills workflow wants to hand to
/// Lightroom or Resolve's Camera RAW tab. So this mounts, copies the frame, and unmounts if it was the
/// one that mounted.
///
/// Mounting costs ~2.3 s for a 206-frame clip; the copy is a file copy. That is a fair price for a file
/// that is byte-identical to what the mounter produces, and it keeps us out of the business of writing
/// DNG tags correctly.
public enum DNGExport {
    public enum Failure: Error, CustomStringConvertible {
        case noFrames(String)
        case noSuchFrame(Int, Int)
        case writeFailed(String)

        public var description: String {
            switch self {
            case .noFrames(let p): return "no DNG frames appeared for \(p)"
            case .noSuchFrame(let i, let n): return "frame \(i) is outside 1...\(n)"
            case .writeFailed(let m): return m
            }
        }
    }

    /// Frame numbers on the mount are 1-based and zero-padded, e.g. `251213_172429_EotE_117mm_0042.dng`.
    /// Sorting by name is therefore chronological.
    public static func frames(in mountPoint: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: mountPoint, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "dng" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Export `frame` (1-based) of the clip, returning the destination file.
    public static func export(clipID: Int64, path: String, frame: Int,
                              destination: URL? = nil, catalog: Catalog? = nil) throws -> URL {
        let wasMounted = (try? MountRegistry.list(catalog: catalog))?
            .contains { $0.clipPath == path } ?? false

        let mounted = try MountRegistry.mount(clipID: clipID, path: path)
        defer {
            // Leave the user's mount state as we found it: a clip that was already mounted stays mounted.
            // Unmounting by clip path as a second attempt, because unmounting by mount point fails when
            // the engine reports several stale records - which is how a failed export used to leave a
            // mount behind.
            if !wasMounted {
                // By clip path, once: the mount-point form had to be retried and its failures were invisible.
                _ = MountRegistry.unmountReport(clipPath: path)
                // Unmounting leaves the mountpoint directory behind, which the sidebar then reports as
                // STALE. Only an empty directory is removed: a live mount still contains frames.
                let point = mounted.mountPoint
                for _ in 0 ..< 12 {
                    guard FileManager.default.fileExists(atPath: point.path) else { break }
                    if let items = try? FileManager.default.contentsOfDirectory(atPath: point.path),
                       !items.isEmpty { break }
                    try? FileManager.default.removeItem(at: point)
                    if !FileManager.default.fileExists(atPath: point.path) { break }
                    usleep(100_000)
                }
            }
        }

        let all = frames(in: mounted.mountPoint)
        guard !all.isEmpty else { throw Failure.noFrames(mounted.mountPoint.path) }
        guard frame >= 1, frame <= all.count else { throw Failure.noSuchFrame(frame, all.count) }

        let source = all[frame - 1]
        let stem = mounted.mountPoint.lastPathComponent.components(separatedBy: "__").first
            ?? source.deletingPathExtension().lastPathComponent
        let target = destination ?? defaultDestination(clipPath: path, name: "\(stem)_\(String(format: "%04d", frame))")

        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: target.path) { try? FileManager.default.removeItem(at: target) }
        do {
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            throw Failure.writeFailed("\(target.path): \(error.localizedDescription)")
        }
        return target
    }

    /// The folder chosen in Settings, else next to the clip, because that is where a photographer looks for
    /// it. Falls back to ~/Pictures/MCVault DNG when the volume is read-only (dataless cloud folders refuse
    /// writes).
    static func defaultDestination(clipPath: String, name: String) -> URL {
        let folder = ExportLocations.directory(for: .dng, clipPath: clipPath).url
        if FileManager.default.isWritableFile(atPath: folder.path) {
            return folder.appendingPathComponent(name + ".dng")
        }
        let fallback = URL(fileURLWithPath: NSString(string: "~/Pictures/MCVault DNG").expandingTildeInPath)
        return fallback.appendingPathComponent(name + ".dng")
    }
}
