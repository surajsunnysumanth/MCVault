import Foundation

/// Where stills and graded movies are written: stills in a `Stills` folder beside the clip, movies next to it, unless
/// the owner chose a folder in Settings.
///
/// Shared through a file in the vault rather than UserDefaults, as the proxy placement is, because the window
/// and `mcindex` are separate binaries that must write to the same place.
public enum ExportLocations {
    public enum Kind: String, CaseIterable, Sendable {
        /// "dng" in the file, from when a still was only a DNG.
        case still = "dng", movie
    }

    public static var settingsURL: URL { VaultPaths.dataRoot.appendingPathComponent("exports.json") }

    static var settings: [String: Any] {
        (try? Data(contentsOf: settingsURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    static func change(_ edit: (inout [String: Any]) -> Void) {
        try? FileManager.default.createDirectory(at: VaultPaths.dataRoot, withIntermediateDirectories: true)
        var json = settings
        edit(&json)
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: settingsURL)
        }
    }

    /// The chosen folder, or nil for beside the original.
    public static func folder(for kind: Kind) -> URL? {
        guard let path = settings[kind.rawValue] as? String, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Choose a folder, or nil for beside the original.
    public static func setFolder(_ url: URL?, for kind: Kind) {
        change { $0[kind.rawValue] = url?.standardizedFileURL.path ?? "" }
    }

    /// Where an export of the clip at `clipPath` goes. The chosen folder when it can be written to (it is
    /// created if missing, so a folder on a connected drive comes back after it is emptied); otherwise beside
    /// the clip, with `fellBack` set so the caller can say why the file is not where it was asked to be.
    public static func directory(for kind: Kind, clipPath: String) -> (url: URL, fellBack: Bool) {
        var beside = URL(fileURLWithPath: clipPath).deletingLastPathComponent()
        if kind == .still { beside.appendPathComponent("Stills", isDirectory: true) }
        guard let chosen = folder(for: kind) else { return (beside, false) }
        if isUsable(chosen) { return (chosen, false) }
        return (beside, true)
    }

    /// True when the folder exists, or can be made, and takes a write.
    public static func isUsable(_ folder: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: folder.path, isDirectory: &isDir) {
            // Only make it on a volume that is there: a folder on an unplugged drive must not be recreated
            // under /Volumes on the startup disk.
            let parent = folder.deletingLastPathComponent()
            guard fm.fileExists(atPath: parent.path),
                  (try? fm.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else { return false }
            return fm.isWritableFile(atPath: folder.path)
        }
        return isDir.boolValue && fm.isWritableFile(atPath: folder.path)
    }
}
