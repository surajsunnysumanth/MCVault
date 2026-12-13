import Foundation

/// Where DNG stills and graded movies are written: next to the original clip (the default), or a folder the
/// owner chose in Settings.
///
/// Shared through a file in the vault rather than UserDefaults, as the proxy placement is, because the window
/// and `mcindex` are separate binaries that must write to the same place.
public enum ExportLocations {
    public enum Kind: String, CaseIterable, Sendable {
        case dng, movie
    }

    public static var settingsURL: URL { VaultPaths.dataRoot.appendingPathComponent("exports.json") }

    /// The chosen folder, or nil for "next to the original".
    public static func folder(for kind: Kind) -> URL? {
        guard let data = try? Data(contentsOf: settingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = json[kind.rawValue] as? String, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Choose a folder, or nil to go back to next to the original.
    public static func setFolder(_ url: URL?, for kind: Kind) {
        try? FileManager.default.createDirectory(at: VaultPaths.dataRoot, withIntermediateDirectories: true)
        var json = (try? Data(contentsOf: settingsURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        json[kind.rawValue] = url?.standardizedFileURL.path ?? ""
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: settingsURL)
        }
    }

    /// Where an export of the clip at `clipPath` goes. The chosen folder when it can be written to (it is
    /// created if missing, so a folder on a connected drive comes back after it is emptied); otherwise next
    /// to the clip, with `fellBack` set so the caller can say why the file is not where it was asked to be.
    public static func directory(for kind: Kind, clipPath: String) -> (url: URL, fellBack: Bool) {
        let beside = URL(fileURLWithPath: clipPath).deletingLastPathComponent()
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
