import Foundation

/// The posters made before 0.9.0, when RAW clips got a muted rendering and log movies the flat recording, that are
/// still to be made again in Rec.709. A list beside the posters, so it survives quitting and goes with the cache.
public struct PosterRefresh {
    public private(set) var pending: Set<Int64>
    private let file: URL

    /// The first time, every clip in `candidates` that has a poster is pending.
    public init(posters: URL, candidates: @autoclosure () -> [Int64]) {
        file = posters.appendingPathComponent(".rec709-pending")
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            pending = Set(text.split(separator: "\n").compactMap { Int64($0) })
        } else {
            pending = Set(candidates().filter {
                FileManager.default.fileExists(atPath: PosterStore.posterURL(clipId: $0, thumbsDir: posters).path)
            })
            try? FileManager.default.createDirectory(at: posters, withIntermediateDirectories: true)
            save()
        }
    }

    public mutating func done(_ id: Int64) {
        if pending.remove(id) != nil { save() }
    }

    private func save() {
        try? pending.map(String.init).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
