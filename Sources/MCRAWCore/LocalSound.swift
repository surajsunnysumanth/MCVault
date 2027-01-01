import Foundation

/// The sound of mounted clips that were sent to Resolve, copied to the Mac's own disk for Resolve to play.
///
/// Once the DNG drive has been mounted again with Resolve open, Resolve shows the sound on it as online and cannot
/// decode it: a silent timeline. The picture recovers. So Resolve gets a copy, which is there for as long as the clip is
/// mounted. Unmounting deletes it and keeps its empty folder, and the next mount puts it back under the same path, where
/// the project looks for it.
public enum LocalSound {
    /// A send makes a copy while the app may be looking for ones to delete.
    private static let lock = NSLock()

    /// The path of the copy, made if needed. The sound on the drive when it cannot be copied. The folder names the
    /// recording, so another one never takes its place.
    static func copy(_ sound: String, mount: String, mtime: Double, in store: URL = VaultPaths.sound) -> String {
        lock.lock(); defer { lock.unlock() }
        let bytes = size(sound)
        guard bytes > 0 else { return sound }
        let folder = store.appendingPathComponent("\(mount)-\(Int(mtime))-\(bytes)", isDirectory: true)
        return fill(folder, from: sound, bytes: bytes) ?? sound
    }

    /// Deletes the copies of clips that are no longer mounted. After a mount, `restore` puts back those of clips that are again.
    /// `clips` names the clips of Magic Lantern copies made before there was a note beside them.
    public static func settle(restore: Bool, clips: [Int64: String] = [:]) {
        settle(in: VaultPaths.sound, restore: restore) {
            let points = MountRegistry.liveMountPoints()
            // A drive that is there but lists nothing is busy or hung, not empty.
            return points.isEmpty && LibraryMount.isMounted() ? nil : points
        }
        settleMagicLantern(in: VaultPaths.magicLanternSound, restore: restore, clips: clips, mounts: MLVMounts.list, make: extract)
    }

    static func settle(in store: URL, restore: Bool = true, mounted: () -> [URL]?) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(atPath: store.path)) ?? []).compactMap { name in
            parts(name).map { (folder: store.appendingPathComponent(name, isDirectory: true), mount: $0.mount, bytes: $0.bytes) }
        }
        guard !folders.isEmpty, let points = mounted() else { return }
        let live = Dictionary(points.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        for (folder, mount, bytes) in folders {
            let files = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if let point = live[mount] {
                guard restore, !files.contains(where: { $0.hasSuffix(".wav") }), let stem = MountRegistry.stem(fromMountPoint: point),
                      let sound = MLVMounts.sequence(root: point.path, stem: stem)?.audio, size(sound) == bytes else { continue }
                _ = fill(folder, from: sound, bytes: bytes)
            } else {
                for file in files where file.hasSuffix(".wav") || file.hasSuffix(".part") {
                    try? fm.removeItem(at: folder.appendingPathComponent(file))
                }
            }
        }
    }

    /// `251213_170130_EotE_117mm__30ddfed2b5-1798740713-4568142`: the clip's folder on the drive, its date and the size of its sound.
    static func parts(_ name: String) -> (mount: String, bytes: Int)? {
        let p = name.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count >= 3, let bytes = Int(p[p.count - 1]), Int(p[p.count - 2]) != nil else { return nil }
        let mount = p.dropLast(2).joined(separator: "-")
        return mount.contains("__") ? (mount, bytes) : nil
    }

    // MARK: - Magic Lantern

    /// A fresh WAV for an MLV, independent of whatever a live mount is serving: one made by an older helper keeps its
    /// old, short WAV until it is restarted. The name carries the clip's date and the helper's build time, so an update or
    /// a re-recorded clip refreshes. A note beside it (`.clip`) says which clip it is of, and stays when the WAV goes.
    static func magicLantern(_ clip: Clip) -> String? {
        guard let helper = MLV.helperURL() else { return nil }
        let built = ((try? FileManager.default.attributesOfItem(atPath: helper.path))?[.modificationDate] as? Date)
            .map { Int($0.timeIntervalSince1970) } ?? 0
        return magicLantern(clip, built: built, in: VaultPaths.magicLanternSound, make: extract)
    }

    static func magicLantern(_ clip: Clip, built: Int, in store: URL, make: (_ clip: String, _ out: String) -> Void) -> String? {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let out = store.appendingPathComponent("\(clip.id)-\(Int(clip.mtime))-\(built).wav")
        if size(out.path) <= 44 { make(clip.path, out.path) }
        guard size(out.path) > 44 else { return nil }
        try? Data(clip.path.utf8).write(to: note(out), options: .atomic)
        return out.path
    }

    static func settleMagicLantern(in store: URL, restore: Bool, clips: [Int64: String], mounts: () -> [MLVMounts.Mount],
                                   make: (_ clip: String, _ out: String) -> Void) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let names = Set(((try? fm.contentsOfDirectory(atPath: store.path)) ?? [])
            .filter { $0.hasSuffix(".wav") || $0.hasSuffix(".clip") }.map { ($0 as NSString).deletingPathExtension })
        guard !names.isEmpty else { return }
        let live = mounts()
        for name in names {
            let wav = store.appendingPathComponent(name + ".wav"), parts = name.split(separator: "-")
            guard parts.count == 3, let id = Int64(parts[0]), let mtime = Int(parts[1]) else { continue }
            let noted = try? String(contentsOf: note(wav), encoding: .utf8)
            // Without its clip it could not be put back, and a project may be using it.
            guard let path = noted ?? clips[id] else { continue }
            let folder = (path as NSString).deletingLastPathComponent, stem = LibraryMount.stem(path)
            if live.contains(where: { $0.folder == folder && $0.stems.contains { $0.caseInsensitiveCompare(stem) == .orderedSame } }) {
                guard restore, size(wav.path) <= 44,
                      let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                      Int(date.timeIntervalSince1970) == mtime else { continue }
                make(path, wav.path)
            } else if fm.fileExists(atPath: wav.path) {
                if noted == nil { guard (try? Data(path.utf8).write(to: note(wav), options: .atomic)) != nil else { continue } }
                try? fm.removeItem(at: wav)
            }
        }
    }

    private static func note(_ wav: URL) -> URL { wav.deletingPathExtension().appendingPathExtension("clip") }

    private static func extract(_ clip: String, to out: String) {
        guard let helper = MLV.helperURL() else { return }
        _ = Tool.run(helper.path, ["wav", clip, "--out", out], timeout: 120)
    }

    private static func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    private static func fill(_ folder: URL, from sound: String, bytes: Int) -> String? {
        let fm = FileManager.default, out = folder.appendingPathComponent((sound as NSString).lastPathComponent)
        if size(out.path) == bytes { return out.path }
        let part = folder.appendingPathComponent(".\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: part) }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // Contents only: the drive is read-only, and the copy must not be.
            guard fm.createFile(atPath: part.path, contents: nil) else { return nil }
            let from = try FileHandle(forReadingFrom: URL(fileURLWithPath: sound)), to = try FileHandle(forWritingTo: part)
            defer { try? from.close(); try? to.close() }
            while let piece = try from.read(upToCount: 1 << 20), !piece.isEmpty { try to.write(contentsOf: piece) }
            guard size(part.path) == bytes else { return nil }
            _ = try fm.replaceItemAt(out, withItemAt: part)
            return out.path
        } catch { return nil }
    }
}
