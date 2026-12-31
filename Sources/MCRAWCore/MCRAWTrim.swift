import CryptoKit
import Foundation

/// Copies part of a `.mcraw`, or of one inside a MotionCam MOV, into a new, smaller `.mcraw`.
///
/// Nothing is decoded: each frame's picture and details, and the gyro readings, are the recording's own bytes. Only the sound
/// is cut inside a block, on a sample, so that it starts with the first frame as it did before. The recording is only read.
/// A file holding a block this does not know is refused rather than copied without it.
///
/// Blocks after the container's metadata, in any order: 2 picture + 3 its details; 5 sound + 6 its time; 9 gyro, 13
/// accelerometer; then the indexes 4 sound, 8 gyro, 12 accelerometer; then the frame table and its trailer.
public enum MCRAWTrim {
    public enum Failure: LocalizedError, Equatable {
        case range, unknownBlock(UInt32), layout(String), exists, cancelled, mismatch(String)
        public var errorDescription: String? {
            switch self {
            case .range: "The marked part is outside the clip."
            case .unknownBlock(let t): "This recording holds data MCVault does not know (type \(t)), so it was not trimmed."
            case .layout(let what): "This recording is laid out in a way MCVault cannot trim: \(what)."
            case .exists: "A file with that name is already there."
            case .cancelled: "Trimming was stopped."
            case .mismatch(let what): "The trimmed copy did not match the recording (\(what)), so it was removed."
            }
        }
    }

    public struct Outcome: Sendable, Equatable {
        public let frames: Int
        public let originalBytes, bytes: Int64
    }

    /// An open file and where the recording starts in it. Every position here counts from there.
    struct Source {
        let handle: FileHandle, base: Int64
        init(_ url: URL, _ box: MCRAWContainer) throws { handle = try FileHandle(forReadingFrom: url); base = box.base }
        func seek(_ at: Int64) throws { try handle.seek(toOffset: UInt64(base + at)) }
        func next(_ n: Int) throws -> Data? { try handle.read(upToCount: n) }
        func close() { try? handle.close() }
    }
    struct Block { let type: UInt32; let at: Int64; let size: Int64; var body: Int64 { at + 8 } }
    /// Sensor readings this far outside the part stay, so stabilisation has something to lean on at both ends.
    static let sensorMargin: Int64 = 100_000_000

    /// Writes frames `range` (counted in time order, as MCVault shows them) of `source` to `destination`, reads the copy back
    /// and compares it. `progress` runs from 0 to 1 and returns false to stop. Leaves nothing behind when it fails.
    public static func trim(_ source: URL, to destination: URL, frames range: ClosedRange<Int>,
                            progress: (Double) -> Bool = { _ in true }) throws -> Outcome {
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        let part = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).partial-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteNoPermission) }
        var kept = false
        defer { if !kept { try? FileManager.default.removeItem(at: part) } }

        let box = try MCRAWContainer.parse(url: source)
        guard range.lowerBound >= 0, range.upperBound < box.frameCount else { throw Failure.range }
        let input = try Source(source, box), output = try FileHandle(forWritingTo: part)
        defer { input.close(); try? output.close() }
        let (meta, blocks) = try walk(input, box)

        let first = box.offsets[range.lowerBound].timestampNs, last = box.offsets[range.upperBound].timestampNs
        let sound = try soundCut(input, box, blocks, range)
        let wanted = Dictionary(uniqueKeysWithValues: box.offsets[range].map { ($0.offset, $0.timestampNs) })
        let total = Double(blocks.filter { wanted[$0.at] != nil }.reduce(0) { $0 + $1.size }) * 2
        var done = 0.0, at: Int64 = 0

        func put(_ d: Data) throws { try output.write(contentsOf: d); at += Int64(d.count) }
        func copy(_ from: Int64, _ count: Int64) throws -> Data {
            var hash = SHA256(), left = count
            try input.seek(from)
            while left > 0 {
                guard let d = try input.next(Int(min(left, 8 << 20))), !d.isEmpty else { throw Failure.layout("it ends early") }
                hash.update(data: d); try put(d); left -= Int64(d.count); done += Double(d.count)
                guard progress(min(done / max(total, 1), 1)) else { throw Failure.cancelled }
            }
            return Data(hash.finalize())
        }

        _ = try copy(0, meta); done = 0
        var table: [(Int64, Int64)] = [], sums: [Int64: Data] = [:]
        var sounds: [(Int64, Int64)] = [], gyro: [(Int64, Int64)] = [], accel: [(Int64, Int64)] = []
        var i = 0
        while i < blocks.count {
            let b = blocks[i]
            switch b.type {
            case 2:
                if let time = wanted[b.at] {
                    let start = at, details = blocks[i + 1]
                    sums[time] = try copy(b.at, 16 + b.size + details.size)
                    table.append((start, time))
                }
                i += 2
            case 5:
                if let cut = sound?.pieces[b.at] {
                    sounds.append((at, cut.time))
                    try put(header(5, cut.bytes.count))
                    _ = try copy(b.body + Int64(cut.bytes.lowerBound), Int64(cut.bytes.count))
                    try put(header(6, 8) + int(cut.time))
                }
                i += 2
            case 9, 13:
                let times = try sensorTimes(input, b)
                if times.upperBound >= first - sensorMargin, times.lowerBound <= last + sensorMargin {
                    if b.type == 9 { gyro.append((at, times.lowerBound)) } else { accel.append((at, times.lowerBound)) }
                    _ = try copy(b.at, 8 + b.size)
                }
                i += 1
            case 4:
                let was = try read(input, b.body, 16), zero = try b.size < 32 || int64(read(input, b.body + 24, 8), 0) == 0
                var d = Data(was); d.replaceSubrange(0 ..< 4, with: int(Int32(sounds.count)))
                if let old = sound?.firstTime, int64(was, 8) == old, let new = sounds.first?.1 { d.replaceSubrange(8 ..< 16, with: int(new)) }
                for s in sounds { d += int(s.0) + int(zero ? 0 : s.1) }
                try put(header(4, d.count) + d); i += 1
            case 8, 12:
                let list = b.type == 8 ? gyro : accel
                var d = try read(input, b.body, 4) + int(Int32(list.count))
                for s in list { d += int(s.0) + int(s.1) }
                try put(header(b.type, d.count) + d); i += 1
            default: throw Failure.unknownBlock(b.type)
            }
        }
        let start = at
        for row in table { try put(int(row.0) + int(row.1)) }
        try put(header(0, 16) + int(MCRAWContainer.indexMagic) + int(Int32(table.count)) + int(start))
        try output.synchronize()

        // Read it all back from the disk before anyone relies on it.
        let copyBox = try MCRAWContainer.parse(url: part)
        guard copyBox.offsets.map(\.timestampNs) == box.offsets[range].map(\.timestampNs) else { throw Failure.mismatch("its frames") }
        let check = try Source(part, copyBox)
        defer { check.close() }
        let (_, copied) = try walk(check, copyBox)
        for (n, b) in copied.enumerated() where b.type == 2 {
            guard let time = copyBox.offsets.first(where: { $0.offset == b.at })?.timestampNs else { throw Failure.mismatch("its table") }
            var hash = SHA256(), left = 16 + b.size + copied[n + 1].size
            try check.seek(b.at)
            while left > 0, let d = try check.next(Int(min(left, 8 << 20))), !d.isEmpty {
                hash.update(data: d); left -= Int64(d.count); done += Double(d.count)
                guard progress(min(done / max(total, 1), 1)) else { throw Failure.cancelled }
            }
            guard Data(hash.finalize()) == sums[time] else { throw Failure.mismatch("a frame") }
        }
        // It was shot when the recording was, not today.
        let was = try FileManager.default.attributesOfItem(atPath: source.resolvingSymlinksInPath().path)
        try? FileManager.default.setAttributes(was.filter { $0.key == .creationDate || $0.key == .modificationDate }, ofItemAtPath: part.path)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.exists }
        try FileManager.default.moveItem(at: part, to: destination)
        kept = true
        return Outcome(frames: table.count, originalBytes: box.fileSize, bytes: at)
    }

    /// What a recording's parts weigh, read without its pictures. Throws for one that `trim` would refuse for its layout.
    public struct Survey: Sendable, Equatable {
        public let fileBytes: Int64
        /// Each frame with its details, in time order.
        public let frameBytes: [Int64]

        /// About how large those frames would be as a file: their own bytes, and their share of sound and motion.
        public func bytes(_ range: ClosedRange<Int>) -> Int64 {
            guard !frameBytes.isEmpty else { return 0 }
            let r = range.clamped(to: 0 ... frameBytes.count - 1), rest = fileBytes - frameBytes.reduce(0, +)
            return frameBytes[r].reduce(0, +) + Int64(Double(rest) * Double(r.count) / Double(frameBytes.count))
        }
    }

    public static func survey(_ source: URL) throws -> Survey {
        let box = try MCRAWContainer.parse(url: source), f = try Source(source, box)
        defer { f.close() }
        let (_, blocks) = try walk(f, box)
        var sizes: [Int64: Int64] = [:]
        for (i, b) in blocks.enumerated() where b.type == 2 { sizes[b.at] = 16 + b.size + blocks[i + 1].size }
        return Survey(fileBytes: box.fileSize, frameBytes: box.offsets.map { sizes[$0.offset] ?? 0 })
    }

    /// A free name beside `source`: `VIDEO_trim.mcraw`, then `VIDEO_trim_2.mcraw`, also for `VIDEO_MCRAW.mov`. `taken` are names about to be used.
    public static func destination(for source: URL, taken: Set<String> = []) -> URL {
        let folder = source.deletingLastPathComponent()
        let stem = MotionCamMovie.rawStem(filename: source.lastPathComponent) ?? source.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let url = folder.appendingPathComponent(stem + (n == 1 ? "_trim" : "_trim_\(n)") + ".mcraw")
            if !taken.contains(url.path), !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// Where the container's metadata ends, and every block between it and the frame table.
    static func walk(_ f: Source, _ box: MCRAWContainer) throws -> (Int64, [Block]) {
        let trailer = try read(f, box.fileSize - 24, 24), end = int64(trailer, 16)
        guard end + Int64(box.frameCount) * 16 + 24 == box.fileSize else { throw Failure.layout("something follows its frame table") }
        let start = 16 + Int64(int32(try read(f, 8, 8), 4))
        var at = start, blocks: [Block] = []
        while at < end {
            let h = try read(f, at, 8), b = Block(type: int32(h, 0), at: at, size: Int64(int32(h, 4)))
            guard [2, 3, 4, 5, 6, 8, 9, 12, 13].contains(b.type) else { throw Failure.unknownBlock(b.type) }
            guard b.body + b.size <= end else { throw Failure.layout("a block runs past its end") }
            blocks.append(b); at = b.body + b.size
        }
        guard at == end else { throw Failure.layout("its blocks do not add up") }
        for (i, b) in blocks.enumerated() {
            let next = i + 1 < blocks.count ? blocks[i + 1].type : 0, before = i > 0 ? blocks[i - 1].type : 0
            if b.type == 2 && next != 3 || b.type == 3 && before != 2 { throw Failure.layout("a frame without its details") }
            if b.type == 5 && next != 6 || b.type == 6 && (before != 5 || b.size != 8) { throw Failure.layout("sound without its time") }
        }
        guard Set(blocks.filter { $0.type == 2 }.map(\.at)) == Set(box.offsets.map(\.offset)) else {
            throw Failure.layout("its table and its frames differ")
        }
        return (start, blocks)
    }

    private struct SoundCut { var firstTime: Int64; var pieces: [Int64: (bytes: Range<Int>, time: Int64)] = [:] }

    /// The bytes of each sound block that go with `range`, counted in samples from the first frame, as every reader plays it.
    private static func soundCut(_ f: Source, _ box: MCRAWContainer, _ blocks: [Block], _ range: ClosedRange<Int>) throws -> SoundCut? {
        let chunks = blocks.indices.filter { blocks[$0].type == 5 }
        guard let one = chunks.first else { return nil }
        guard let rate = box.extraData["audioSampleRate"] as? Int, let channels = box.extraData["audioChannels"] as? Int,
              rate > 0, channels > 0 else { throw Failure.layout("its sound has no format") }
        let step = channels * 2, zero = box.offsets[0].timestampNs
        func sample(_ time: Int64) -> Int { Int((Double(time - zero) / 1e9 * Double(rate)).rounded()) }
        let from = sample(box.offsets[range.lowerBound].timestampNs)
        let through = range.upperBound + 1 < box.frameCount ? sample(box.offsets[range.upperBound + 1].timestampNs) : Int.max
        var cut = SoundCut(firstTime: int64(try read(f, blocks[one + 1].body, 8), 0)), at = 0
        for i in chunks {
            let n = Int(blocks[i].size) / step, a = max(from - at, 0), b = min(through - at, n)
            guard Int(blocks[i].size) % step == 0 else { throw Failure.layout("its sound is not 16-bit") }
            if a < b {
                let time = int64(try read(f, blocks[i + 1].body, 8), 0)
                cut.pieces[blocks[i].at] = (a * step ..< b * step, time + Int64(Double(a) / Double(rate) * 1e9))
            }
            at += n
        }
        return cut
    }

    /// `{ 1, count }` then `{ time, three floats, padding }` for each reading.
    private static func sensorTimes(_ f: Source, _ b: Block) throws -> ClosedRange<Int64> {
        let head = try read(f, b.body, 8), n = Int64(int32(head, 4))
        guard int32(head, 0) == 1, n > 0, 8 + n * 24 == b.size else { throw Failure.layout("its motion readings") }
        let a = int64(try read(f, b.body + 8, 8), 0), z = int64(try read(f, b.body + 8 + (n - 1) * 24, 8), 0)
        guard a <= z else { throw Failure.layout("its motion readings are out of order") }
        return a ... z
    }

    private static func read(_ f: Source, _ at: Int64, _ n: Int) throws -> Data {
        guard at >= 0 else { throw Failure.layout("it is too short") }
        try f.seek(at)
        guard let d = try f.next(n), d.count == n else { throw Failure.layout("it ends early") }
        return Data(d)
    }
    private static func int64(_ d: Data, _ at: Int) -> Int64 { d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Int64.self) } }
    private static func int32(_ d: Data, _ at: Int) -> UInt32 { d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) } }
    private static func int<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    private static func header(_ type: UInt32, _ size: Int) -> Data { int(type) + int(UInt32(size)) }
}

extension Catalog {
    /// Adds `copy`, a trimmed part of `source` or the same recording in another file, with what was set on the recording: rating, flag, label, tags, notes, turn
    /// and grade. `marks` are its own, counted in its own frames.
    @discardableResult
    public func addCopy(_ copy: URL, of source: Clip, marks: ClipMarks = ClipMarks()) throws -> Int64 {
        let new = try Scanner.indexOne(url: copy), id = try upsert(new)
        if let kept = try annotations(clipId: source.id) { try setAnnotations(kept, clipId: id) }
        guard !new.clip.fingerprint.isEmpty else { return id }
        if !source.gradeKey.isEmpty, let grade = try grade(fingerprint: source.gradeKey) {
            try setGrade(grade, fingerprint: new.clip.fingerprint)
        }
        if !marks.isEmpty { try setClipMarks(marks, fingerprint: new.clip.fingerprint) }
        return id
    }
}
