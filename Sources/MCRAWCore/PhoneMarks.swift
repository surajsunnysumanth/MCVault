import Foundation

/// Picks and rejects made on files that are still only on a phone. The library keeps a clip's flag in its catalogue
/// row; these have none yet, so they wait in `phone-marks.json` until the clip is copied and catalogued.
///
/// A mark belongs to one path at one size on one phone: a new file that takes over an old name starts unmarked.
public struct PhoneMarks: Codable, Equatable, Sendable {
    /// Phone serial → "size|path" → 1 pick, -1 reject.
    private var phones: [String: [String: Int]] = [:]

    public init() {}

    public var isEmpty: Bool { phones.isEmpty }

    private static func key(_ path: String, _ size: Int64) -> String { "\(size)|\(path)" }

    public func flag(_ path: String, size: Int64, serial: String) -> Int { phones[serial]?[Self.key(path, size)] ?? 0 }

    /// 0 takes the mark away.
    public mutating func set(_ flag: Int, _ path: String, size: Int64, serial: String) {
        var marks = phones[serial] ?? [:]
        marks[Self.key(path, size)] = flag == 0 ? nil : flag.signum()
        phones[serial] = marks.isEmpty ? nil : marks
    }

    /// Hand over the marks of files the library now holds: `clip` names the catalogue row for "name|size".
    /// What is returned leaves this store, so each is carried over once.
    public mutating func handOver(to clip: (String) -> Int64?) -> [(id: Int64, flag: Int)] {
        var out: [(Int64, Int)] = []
        for (serial, marks) in phones {
            for (key, flag) in marks {
                guard let bar = key.firstIndex(of: "|"), let size = Int64(key[..<bar]) else { continue }
                let path = String(key[key.index(after: bar)...])
                guard let id = clip("\((path as NSString).lastPathComponent)|\(size)") else { continue }
                out.append((id, flag))
                set(0, path, size: size, serial: serial)
            }
        }
        return out
    }

    // MARK: on disk

    public static var url: URL { VaultPaths.dataRoot.appendingPathComponent("phone-marks.json") }

    public static func load(from url: URL = url) -> PhoneMarks {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PhoneMarks.self, from: $0) } ?? PhoneMarks()
    }

    public func save(to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}
