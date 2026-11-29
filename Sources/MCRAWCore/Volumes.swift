import Foundation

/// Which volumes the catalogue knows about are actually attached.
///
/// The catalogue is an index, not a statement about the disk in front of you: a clip row stays exactly as it
/// was when the drive was unplugged, so "play" fails with no explanation and the sidebar lists a disk that
/// is not there. This answers the one question the UI needs — is this volume present right now — without
/// stat'ing all 462 clip paths.
public enum VolumeCatalog {
    /// Names of volumes currently attached, plus the boot volume, which is not under /Volumes on current macOS.
    public static func mountedNames() -> Set<String> {
        var names = Set<String>()
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            names.formUnion(entries.filter { !$0.hasPrefix(".") })
        }
        if let boot = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName,
           !boot.isEmpty {
            names.insert(boot)
        }
        return names
    }

    /// Volume names taken from the clip paths themselves, so a name with a space or a renamed disk still
    /// resolves to the same root the indexer recorded.
    public static func root(ofVolume name: String) -> URL {
        URL(fileURLWithPath: "/Volumes").appendingPathComponent(name)
    }

    public static func isOffline(_ name: String, mounted: Set<String>) -> Bool {
        !mounted.contains(name)
    }

    /// Volumes in `all` that are attached right now. The boot volume is identified by name, which is what
    /// `mountedNames()` reports.
    public static func offline(in all: Set<String>, mounted: Set<String>) -> Set<String> {
        all.subtracting(mounted)
    }
}
