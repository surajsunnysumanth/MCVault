import Foundation

/// Which drives hold the same footage, and how much of each drive is footage found nowhere else.
///
/// Two rows are the same footage when their fingerprints agree. A movie or a photograph has no fingerprint,
/// so those agree on file name and size, the same rule the phone page uses for "already in the library".
public struct ClipPlaces: Sendable {
    public struct Usage: Equatable, Sendable {
        /// Clips that are on this drive alone, and clips that another drive in the library holds too.
        public var ownCount = 0, sharedCount = 0
        public var ownBytes: Int64 = 0, sharedBytes: Int64 = 0
        /// The other drives, the one sharing most clips first.
        public var partners: [String] = []
    }

    private var otherVolumes: [Int64: [String]] = [:]
    private var usages: [String: Usage] = [:]
    /// Only for recordings on more than one drive: which recording a row is, and the rows of each.
    private var recording: [Int64: Int] = [:]
    private var rows: [[(id: Int64, volume: String)]] = []

    public init() {}

    /// Rows whose file is gone are not a copy of anything, so they are left out.
    public init(clips: [Clip]) {
        var groups: [String: [Clip]] = [:]
        for c in clips where c.present { groups[Self.key(c), default: []].append(c) }
        var partnerCounts: [String: [String: Int]] = [:]
        for group in groups.values {
            let volumes = Set(group.map(\.volume))
            if volumes.count > 1 {
                for c in group { recording[c.id] = rows.count }
                rows.append(group.map { ($0.id, $0.volume) })
            }
            for c in group {
                let others = volumes.subtracting([c.volume]).sorted()
                var u = usages[c.volume] ?? Usage()
                if others.isEmpty {
                    u.ownCount += 1; u.ownBytes += c.fileSize
                } else {
                    u.sharedCount += 1; u.sharedBytes += c.fileSize
                    otherVolumes[c.id] = others
                    for o in others { partnerCounts[c.volume, default: [:]][o, default: 0] += 1 }
                }
                usages[c.volume] = u
            }
        }
        for (volume, counts) in partnerCounts {
            usages[volume]?.partners = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        }
    }

    static func key(_ c: Clip) -> String {
        c.fingerprint.isEmpty ? "n|\((c.path as NSString).lastPathComponent)|\(c.fileSize)" : "f|" + c.fingerprint
    }

    /// The other drives that hold this clip; empty when this is the only copy.
    public func others(_ clip: Int64) -> [String] { otherVolumes[clip] ?? [] }

    /// The rows of the same recording on other drives. A second copy on the same drive is not one of them.
    public func copies(_ clip: Int64) -> [Int64] {
        guard let index = recording[clip], let own = rows[index].first(where: { $0.id == clip })?.volume else { return [] }
        return rows[index].filter { $0.volume != own }.map(\.id)
    }

    /// `clips` with each recording from one drive only: a connected one if there is one, then one whose row is
    /// marked, then the one catalogued first. The order is kept.
    public func oncePerRecording(_ clips: [Clip], offline: Set<String>) -> [Clip] {
        guard !recording.isEmpty else { return clips }
        func rank(_ c: Clip) -> (Int, Int, Int64) {
            let marked = c.rating > 0 || c.flag != 0 || [c.label, c.tags, c.notes].contains { !($0 ?? "").isEmpty }
            return (offline.contains(c.volume) ? 1 : 0, marked ? 0 : 1, c.id)
        }
        var best: [Int: Clip] = [:]
        for c in clips {
            guard let index = recording[c.id] else { continue }
            if let held = best[index], rank(held) < rank(c) { continue }
            best[index] = c
        }
        return clips.filter { c in recording[c.id].map { best[$0]?.volume == c.volume } ?? true }
    }

    public func usage(_ volume: String) -> Usage { usages[volume] ?? Usage() }
}

/// How full a drive is.
public struct DriveSpace: Equatable, Sendable {
    public var total: Int64
    public var free: Int64
    /// A card in a reader, rather than a disk.
    public var removable: Bool

    public init(total: Int64, free: Int64, removable: Bool = false) {
        self.total = total; self.free = free; self.removable = removable
    }

    /// Under a tenth left.
    public var isLow: Bool { total > 0 && Double(free) < Double(total) * 0.1 }

    /// Asks the file system; nil when the drive is not attached. This can wait on a slow disk: keep it off
    /// the main thread.
    public static func read(volume name: String) -> DriveSpace? {
        let root = VolumeCatalog.root(ofVolume: name).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: root.path),
              let v = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                         .volumeAvailableCapacityForImportantUsageKey,
                                                         .volumeIsRemovableKey]),
              let total = v.volumeTotalCapacity, total > 0 else { return nil }
        // The "important usage" figure is the one Finder shows, but only the startup disk reports it.
        let important = v.volumeAvailableCapacityForImportantUsage ?? 0
        return DriveSpace(total: Int64(total), free: max(important, Int64(v.volumeAvailableCapacity ?? 0)),
                          removable: v.volumeIsRemovable ?? false)
    }

    /// Splits `columns` lamps between shares of the whole. A share that is not nothing gets at least
    /// `minimum` lamps, so a few clips on a huge drive still show; what is left over is free space.
    public static func lamps(_ shares: [Double], columns: Int, minimum: Int = 2) -> [Int] {
        var left = max(0, columns)
        return shares.map { share in
            guard share > 0 else { return 0 }
            let n = min(left, max(minimum, Int((share * Double(columns)).rounded())))
            left -= n
            return n
        }
    }
}
