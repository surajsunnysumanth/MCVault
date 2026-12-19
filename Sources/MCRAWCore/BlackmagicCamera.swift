import Foundation

/// Footage from Blackmagic Design's Camera app for phones.
///
/// The app writes ordinary `.mp4`/`.mov` files named `<camera><reel>_<MMDDhhmm>_C<clip>` into
/// `DCIM/Blackmagic Camera`, and describes them thoroughly in their metadata. That makes it the opposite of
/// DirectLog: the name says nothing about colour, and the metadata is what to believe. The stream's own
/// colour tags are still wrong (a Samsung Log file claims a `bt709` transfer and, one tag over, `HLG`).
///
/// Blackmagic's cinema cameras and Resolve's renders use the same file names, so on a disk the name only makes
/// a file a candidate; the metadata decides (`isRecording(at:)`).
public enum BlackmagicCamera {
    static let keyPrefix = "com.blackmagic-design."

    // MARK: names

    private static let shape = try! NSRegularExpression(
        pattern: #"^.+_(\d{2})(\d{2})(\d{2})(\d{2})_C\d{3,4}(?:\D.*)?\.(?:mp4|mov)$"#, options: [.caseInsensitive])

    /// Month, day, hour and minute from the name. It carries no year.
    static func stamp(_ filename: String) -> (month: Int, day: Int, hour: Int, minute: Int)? {
        let range = NSRange(filename.startIndex..., in: filename)
        guard let m = shape.firstMatch(in: filename, range: range) else { return nil }
        let n = (1 ... 4).compactMap { Range(m.range(at: $0), in: filename).flatMap { Int(filename[$0]) } }
        guard n.count == 4, (1 ... 12).contains(n[0]), (1 ... 31).contains(n[1]), n[2] < 24, n[3] < 60 else { return nil }
        return (n[0], n[1], n[2], n[3])
    }

    public static func recognise(filename: String) -> Bool { stamp(filename) != nil }

    /// A recognised name that is not in a `Proxy` folder: the app and Resolve both put small copies there
    /// under the original's name.
    public static func recognise(path: String) -> Bool {
        let p = path as NSString
        let folder = (p.deletingLastPathComponent as NSString).lastPathComponent
        return folder.caseInsensitiveCompare("Proxy") != .orderedSame && recognise(filename: p.lastPathComponent)
    }

    /// When the name says the clip was shot. The year is the one that puts it at or before `seconds` (the
    /// file's own date), so a December clip copied in January stays in December.
    public static func date(forFileName name: String, writtenAt seconds: TimeInterval,
                            calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard seconds > 0, let s = stamp(name) else { return nil }
        let written = Date(timeIntervalSince1970: seconds)
        let year = calendar.component(.year, from: written)
        for y in [year + 1, year, year - 1] {
            let parts = DateComponents(year: y, month: s.month, day: s.day, hour: s.hour, minute: s.minute)
            // A day of slack: the phone may have been in another time zone.
            guard let d = calendar.date(from: parts), calendar.component(.day, from: d) == s.day,
                  d <= written.addingTimeInterval(86400) else { continue }
            return d
        }
        return nil
    }

    /// The `yyyyMMdd` folder for a clip known by name and file date only.
    public static func day(forFileName name: String, writtenAt seconds: TimeInterval) -> String? {
        date(forFileName: name, writtenAt: seconds)
            .flatMap { DateFolderOrganiser.folderName(forTimestamp: $0.timeIntervalSince1970) }
    }

    // MARK: metadata

    /// Did the app write this file? Reads only the movie header, so a scan can ask without starting ffprobe.
    public static func isRecording(at url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let end = (try? fh.seekToEnd()) ?? 0
        var at: UInt64 = 0
        while at + 16 <= end {
            guard (try? fh.seek(toOffset: at)) != nil, let head = try? fh.read(upToCount: 16), head.count == 16 else { return false }
            func big(_ r: Range<Int>) -> UInt64 { head[r].reduce(0) { $0 << 8 | UInt64($1) } }
            var size = big(0 ..< 4)
            if size == 1 { size = big(8 ..< 16) } else if size == 0 { size = end - at }
            guard size >= 8 else { return false }
            if head[4 ..< 8].elementsEqual("moov".utf8) {
                try? fh.seek(toOffset: at)
                guard let moov = try? fh.read(upToCount: Int(min(size, end - at, 64 << 20))) else { return false }
                return moov.range(of: Data(keyPrefix.utf8)) != nil
            }
            guard size <= end - at else { return false }
            at += size
        }
        return false
    }

    static func isRecording(tags: [String: String]) -> Bool { tags.keys.contains { $0.hasPrefix(keyPrefix) } }

    /// The colour the file says it was recorded in.
    ///
    /// The app calls every phone maker's own log "Vendor Log HDR". Samsung's also leaves Samsung's marker, with
    /// the gamut. Another maker's is named after the maker and left as recorded: each has its own curve.
    static func colour(tags: [String: String]) -> DirectLog.Recording {
        func tag(_ k: String) -> String? { tags[keyPrefix + "camera." + k] }
        let maker = tag("manufacturer") ?? ""
        let gamma = tag("gamma") ?? ""
        let standard = tag("video.colorStandard").flatMap { DirectLog.firstMatch(in: $0.lowercased(), table: DirectLog.spaces)?.name }

        if let mark = tags["com.samsung.android.logvideo"] {
            let gamut = mark.range(of: "gamut=").map { String(mark[$0.upperBound...].prefix { $0 != "," && $0 != " " }) }
            let named = gamut.map { g in DirectLog.firstMatch(in: g.lowercased(), table: DirectLog.spaces)?.name ?? g }
            return .init(colorSpace: named ?? standard, transfer: "Samsung Log", transferToken: gamma)
        }
        if let known = DirectLog.firstMatch(in: gamma.lowercased(), table: DirectLog.transfers) {
            return .init(colorSpace: standard, transfer: known.name, transferToken: gamma)
        }
        if gamma.range(of: #"\blog\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let name = maker.isEmpty ? gamma : maker.prefix(1).uppercased() + maker.dropFirst() + " Log"
            return .init(colorSpace: standard, transfer: name, transferToken: gamma)
        }
        // Not a log: what the encoder was told is then the truth.
        let encoder = tag("video.colorTransfer").flatMap { DirectLog.firstMatch(in: $0.lowercased(), table: DirectLog.transfers)?.name }
        return .init(colorSpace: standard, transfer: gamma.isEmpty ? encoder : gamma, transferToken: gamma)
    }

    /// The first number in a tag: `f1.7` → 1.7, `172.8°` → 172.8.
    private static func number(_ s: String?) -> Double? {
        s?.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression).flatMap { Double(s![$0]) }
    }

    /// Build the catalogue row. Throws for a file the app did not write.
    public static func indexOne(url: URL) throws -> Catalog.IndexResult {
        let facts = try DirectLog.probe(url: url)
        let tags = facts.tags
        guard isRecording(tags: tags) else { throw DirectLog.Err.probe(url.lastPathComponent) }
        func tag(_ k: String) -> String? { tags[keyPrefix + "camera." + k] }

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let recorded = (tag("dateRecorded") ?? tags["com.apple.quicktime.creationdate"]).flatMap(parseDate)
            ?? date(forFileName: url.lastPathComponent, writtenAt: mtime)
        let colour = colour(tags: tags)
        // `samsung SM-S938B 22mm`: maker, model, lens.
        let lens = tag("lensType") ?? tags["com.apple.quicktime.model"]
        let focal = lens.flatMap { l in l.range(of: #"\d+(?:\.\d+)?(?=\s?mm\b)"#, options: .regularExpression).flatMap { Double(l[$0]) } }
        var model = (tags["com.apple.quicktime.model"] ?? lens)?
            .replacingOccurrences(of: #"\s*\d+(?:\.\d+)?\s?mm\b.*$"#, with: "", options: .regularExpression)
        if let m = model, let maker = tag("manufacturer"), m.lowercased().hasPrefix(maker.lowercased() + " ") {
            model = String(m.dropFirst(maker.count + 1))
        }
        // `1 / 50.0`
        let shutter = tags[keyPrefix + "shutterSpeed"]?.split(separator: "/").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let exposure = shutter.flatMap { $0.count == 2 && $0[1] > 0 ? $0[0] / $0[1] * 1e9 : nil }

        var clip = Clip(path: url.path, fingerprint: "", volume: Scanner.volumeName(for: url.path),
                        fileSize: (attrs[.size] as? NSNumber)?.int64Value ?? 0, mtime: mtime,
                        shotAt: recorded?.timeIntervalSince1970, containerVersion: 0, numFrames: facts.frames,
                        // The sound runs a little past the picture; the picture is the clip.
                        durationS: facts.fps.flatMap { $0 > 0 && facts.frames > 0 ? Double(facts.frames) / $0 : nil } ?? facts.durationS,
                        fps: facts.fps, width: facts.width, height: facts.height,
                        hasAudio: (facts.audioChannels ?? 0) > 0, audioRate: facts.audioRate, audioChannels: facts.audioChannels,
                        hasGyro: false, hasAccel: false, present: true, indexedAt: Date().timeIntervalSince1970,
                        kind: .movie, codec: facts.codec, colorSpace: colour.colorSpace ?? facts.taggedSpace,
                        transfer: colour.transfer)
        clip.origin = .blackmagicCamera
        clip.iso = number(tag("iso")).map { Int($0) }
        clip.aperture = number(tag("aperture"))
        clip.exposureNs = exposure
        clip.lensMM = focal
        clip.deviceModel = model
        clip.cameraId = tag("cameraId")
        clip.appVersion = tags["com.apple.quicktime.software"]
        return Catalog.IndexResult(clip: clip, frames: [], rotation: facts.rotation)
    }

    /// `2026-11-24T09:58:57+0530`
    static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
