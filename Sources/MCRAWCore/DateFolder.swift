import Foundation

/// Where an incoming clip lands: one folder per shooting day, named from the six digits that
/// start its file name.
///
///     260622_143012_VIDEO_23mm.mcraw  →  20260622/
///
/// The six digits are not taken on faith. They have to parse as a real calendar day, so a name
/// that merely starts with six digits — `123456_…`, `999999_…`, `260230_…` — falls through to
/// whatever layout the caller already had, rather than being filed under a folder whose name
/// asserts a date that does not exist.
///
/// A project already on disk for that day keeps collecting it: with `20260221 - Immersive
/// Experience` beside the folder being written into, that folder wins over a bare `20260221`.
/// Guessing between two projects that share a day would be worse than making a plain date folder,
/// so more than one match is not guessed at.
///
/// The organiser lists its root once and remembers what it chose per day, so a batch of a hundred
/// clips from three days costs one directory listing and three decisions, not a hundred stat calls.
public struct DateFolderOrganiser {
    private let root: URL
    private let children: [String]
    private var chosen: [String: String] = [:]

    public init(root: URL, fileManager: FileManager = .default) {
        self.root = root
        let names = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        self.children = names
            .filter { !$0.hasPrefix(".") }
            .filter {
                var isDirectory: ObjCBool = false
                let exists = fileManager.fileExists(atPath: root.appendingPathComponent($0).path,
                                                    isDirectory: &isDirectory)
                return exists && isDirectory.boolValue
            }
            .sorted()
    }

    /// The path of `fileName` relative to this organiser's root, or `nil` when the name carries no
    /// date and the caller's own layout should stand.
    ///
    /// The folder is not created here — callers already create the parent of whatever they write.
    public mutating func relativePath(forFileName fileName: String) -> String? {
        guard let day = DateFolderOrganiser.folderName(forFileName: fileName) else { return nil }
        return relativePath(forDay: day)
    }

    /// The folder a `yyyyMMdd` day files into under this root: the day itself, or the one project folder
    /// already there for it. For media whose day does not come from its name — the phone's own camera
    /// roll is dated by MediaStore — so it is filed by exactly the same rule as a MotionCam clip.
    public mutating func relativePath(forDay day: String) -> String {
        if let remembered = chosen[day] { return remembered }

        let pick: String
        if children.contains(day) {
            pick = day
        } else {
            let matching = children.filter { $0.hasPrefix(day) }
            pick = matching.count == 1 ? matching[0] : day
        }
        chosen[day] = pick
        return pick
    }

    /// The folder name a file name belongs to: `260622_143012_VIDEO_23mm.mcraw` → `20260622`, and
    /// `20260627_201120_1x_awg3_logC3.mov` (a DirectLog recording) → `20260627`.
    ///
    /// Two leading stamps are in use: six digits `yyMMdd` from RAW video, eight `yyyyMMdd` from DirectLog.
    /// Reading only six filed every DirectLog movie loose beside the dated folders — the same fault the move
    /// path had for offloads — so both are accepted, and only a real calendar day survives the round trip.
    /// `nil` when the name carries no date at all.
    public static func folderName(forFileName fileName: String) -> String? {
        let head = String(fileName.prefix(8))
        // Eight first, then six: a DirectLog name is `yyyyMMdd`, and a RAW name is `yyMMdd` possibly
        // followed by more digits (`2606220_…`), which the six-digit parse has always accepted.
        if head.count == 8, head.allSatisfy({ $0.isNumber }), let day = day(from: head, format: "yyyyMMdd") {
            return day
        }
        let six = String(fileName.prefix(6))
        guard six.count == 6, six.allSatisfy({ $0.isNumber }) else { return nil }
        return day(from: six, format: "yyMMdd")
    }

    /// The folder name for a capture/import timestamp, in the machine's own calendar. An .MLV name is
    /// `M04-0029`, with no date in it, so its shooting day has to come from the file's date instead.
    public static func folderName(forTimestamp seconds: TimeInterval,
                                  timeZone: TimeZone = .current) -> String? {
        guard seconds > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    /// Parse a stamp and return the `yyyyMMdd` folder name, or nil unless the round trip agrees — some ICU
    /// versions roll Feb 30 forward to March 1, so only a round trip proves the folder says what the file says.
    private static func day(from digits: String, format: String) -> String? {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = format
        parser.isLenient = false
        guard let day = parser.date(from: digits), parser.string(from: day) == digits else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: day)
    }
}

/// Files loose clips at a folder's root into the dated subfolders the rest of the library uses.
///
/// The offload path has filed by shooting day since it was written, but a *move* into the archive did
/// not — so clips offloaded correctly into `20261128/` and then moved to the vault landed loose beside
/// the dated folders, which is what the owner saw. This is the repair, and the rule moves into
/// `MoveNaming` so a move cannot drift from an offload again.
public enum DateFiler {
    public struct Plan: Equatable {
        public let from: URL
        public let to: URL
        /// A file already sits at the destination; the plan reports it rather than clobbering.
        public let collides: Bool
    }

    /// What `file(root:)` would do, without touching anything. Only files at the root are considered:
    /// anything already inside a folder was filed by someone, and that is respected.
    public static func plan(root: URL, fileManager: FileManager = .default) -> [Plan] {
        let entries = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                            options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { url -> Plan? in
            // DirectLog movies are loose clips in exactly the same way; the rule is about the date in the
            // name, not about the container.
            switch url.pathExtension.lowercased() {
            case "mcraw", "mlv": break
            case "mov" where DirectLog.recognise(filename: url.lastPathComponent) != nil: break
            case "mov", "mp4":
                guard BlackmagicCamera.recognise(path: url.path), BlackmagicCamera.isRecording(at: url) else { return nil }
            default: return nil
            }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap(\.contentModificationDate)?.timeIntervalSince1970 ?? 0
            guard let day = DateFolderOrganiser.folderName(forFileName: url.lastPathComponent)
                    ?? BlackmagicCamera.day(forFileName: url.lastPathComponent, writtenAt: mtime)
                    ?? DateFolderOrganiser.folderName(forTimestamp: mtime) else { return nil }
            let folder = root.appendingPathComponent(day, isDirectory: true)
            let to = folder.appendingPathComponent(url.lastPathComponent)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: folder.path, isDirectory: &isDir), !isDir.boolValue { return nil }
            return Plan(from: url, to: to, collides: fileManager.fileExists(atPath: to.path))
        }
        .sorted { $0.from.lastPathComponent < $1.from.lastPathComponent }
    }

    /// Moves each planned file, creating the day folder, and returns what actually moved. Catalogue rows
    /// follow the file when a catalogue is given, so the id — and its poster, tags and rating — stays put.
    @discardableResult
    public static func file(root: URL, catalog: Catalog? = nil,
                            fileManager: FileManager = .default) throws -> [Plan] {
        var moved: [Plan] = []
        for step in plan(root: root, fileManager: fileManager) {
            guard !step.collides else { continue }
            try fileManager.createDirectory(at: step.to.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try fileManager.moveItem(at: step.from, to: step.to)
            let size = (try? step.to.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let mtime = (try? step.to.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap(\.contentModificationDate).map { Int64($0.timeIntervalSince1970) } ?? 0
            if let catalog, let rowId = try? catalog.rowId(atPath: step.from.path) {
                try? catalog.relocate(clipId: rowId, to: step.to.path,
                                      volume: Scanner.volumeName(for: step.to.path),
                                      fileSize: size, mtime: Double(mtime))
            }
            moved.append(step)
        }
        return moved
    }
}
