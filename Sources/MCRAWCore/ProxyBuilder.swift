import Foundation

/// The two things a proxy can be, and why they are different products rather than settings.
public enum ProxyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The app's own look: developed, contrasty, ready to hand to someone. This is the bake an owner can
    /// push straight to socials with no grade.
    case postReady = "post"
    /// Developed like the original it stands in for, so toggling proxy/raw in Resolve does not jump and a
    /// grade made on the proxy lands on the raw.
    case matchRaw = "raw"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .postReady: "Ready to post"
        case .matchRaw: "Matches the raw"
        }
    }

    public var blurb: String {
        switch self {
        case .postReady:
            "The app's own look, baked in. Grades already, so it is deliverable as-is — but it will jump against the raw."
        case .matchRaw:
            "Decoded from the DNG frames the way Resolve develops them. Toggling proxy/raw stays put, and a grade made here transfers to the original."
        }
    }
}

/// Where the baked file itself lives.
///
/// Beside the footage by default: a proxy is a property of the shot, so it should travel with the shot —
/// to another machine, into an edit, back from a card — rather than sit in a vault on whichever boot disk
/// happened to bake it. The central store stays as the fallback for a read-only volume.
public enum ProxyStorage: String, Codable, CaseIterable, Identifiable, Sendable {
    case beside
    case central

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .beside: "Next to the footage"
        case .central: "In the vault folder"
        }
    }

    public var blurb: String {
        switch self {
        case .beside: "A Proxies folder beside the .mcraw, so the proxy travels with the shot."
        case .central: "~/.mcvault/proxies — keep the source volume free of generated files."
        }
    }
}

public struct ProxyArtifact: Codable, Sendable {
    public var clipID: Int64
    public var mode: ProxyMode
    public var bytes: Int64
    public var frames: Int
    public var rotation: Int
    public var seconds: Double
    public var bakedAt: Date
    public var path: String
}

public enum ProxyBuilderError: LocalizedError {
    case notMounted(String)
    case engineFailed(String)
    case bakeFailed(String)
    case lostFrames(found: Int, expected: Int)

    public var errorDescription: String? {
        switch self {
        case let .notMounted(stem): "\(stem) is not mounted — the frames have to be readable to bake from them"
        case let .engineFailed(stem): "the engine could not export \(stem)"
        case let .bakeFailed(reason): "bake failed: \(reason)"
        case let .lostFrames(found, expected): "kept \(found) of \(expected) frames"
        }
    }
}

/// Bakes a proxy and publishes it for Resolve. Lives in the core because the window and the CLI must run
/// exactly the same recipe — a CLI-only path is how a feature ends up "shipped" and invisible in the app.
public enum ProxyBuilder {

    // MARK: paths

    /// The app's data folder. Via `VaultPaths`, so `MCVAULT_HOME` moves the proxy store with the catalogue —
    /// until this pointed at `~/.mcvault` directly, a demo or second install scanned the real store and its
    /// Proxies column was simply empty.
    public static var vault: URL { VaultPaths.dataRoot }
    public static var store: URL { vault.appendingPathComponent("proxies", isDirectory: true) }
    public static var handoff: URL { vault.appendingPathComponent("resolve", isDirectory: true) }
    public static var published: URL { handoff.appendingPathComponent("proxies", isDirectory: true) }
    public static var engineExports: URL {
        URL(fileURLWithPath: NSString(string: "~/mcraw4vulkan/exported_proxies").expandingTildeInPath)
    }

    public static func stem(of clip: Clip) -> String {
        URL(fileURLWithPath: clip.path).deletingPathExtension().lastPathComponent
    }

    public static func fingerprint(of clip: Clip) -> String {
        clip.fingerprint.isEmpty ? "clip-\(clip.id)" : clip.fingerprint
    }

    public static func storeDirectory(for clip: Clip) -> URL {
        ProxySpec.storeDirectory(root: store, fingerprint: fingerprint(of: clip))
    }

    /// The published movie Resolve links to, for a clip, whether or not it exists.
    public static func publishedURL(for clip: Clip) -> URL {
        published.appendingPathComponent(ProxySpec.publishName(stem: stem(of: clip)))
    }

    // MARK: where the file goes

    public static var settingsURL: URL { vault.appendingPathComponent("proxies.json") }

    /// Beside the footage unless the owner says otherwise. Shared through a file rather than
    /// UserDefaults because the CLI and the window are separate binaries that must agree.
    public static func storage() -> ProxyStorage {
        guard let data = try? Data(contentsOf: settingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["storage"] as? String,
              let parsed = ProxyStorage(rawValue: raw) else { return .beside }
        return parsed
    }

    public static func setStorage(_ storage: ProxyStorage) {
        mergeSettings(["storage": storage.rawValue])
    }

    /// The raw bake's codec, shared the same way (and for the same reason) as the placement: the CLI
    /// and the window bake through this, so they must agree about what a "raw" proxy is.
    public static func codec() -> RawProxyBaker.Codec {
        guard let data = try? Data(contentsOf: settingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["codec"] as? String,
              let parsed = RawProxyBaker.Codec(rawValue: raw) else { return .proRes422LT }
        return parsed
    }

    public static func setCodec(_ codec: RawProxyBaker.Codec) {
        mergeSettings(["codec": codec.rawValue])
    }

    /// One key at a time, without dropping the others: writing the whole file is how a codec choice
    /// silently reset the placement (or the reverse).
    private static func mergeSettings(_ values: [String: Any]) {
        try? FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        var json = (try? Data(contentsOf: settingsURL))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        for (key, value) in values { json[key] = value }
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: settingsURL)
        }
    }

    /// `Proxies/` beside the `.mcraw`, or nil when that volume will not take a write — a card can be
    /// read-only, and a proxy that cannot sit beside the shot must still be bakeable.
    public static func besideDirectory(for clip: Clip) -> URL? {
        let folder = URL(fileURLWithPath: clip.path).deletingLastPathComponent()
            .appendingPathComponent("Proxies", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) {
            return fm.isWritableFile(atPath: folder.path) ? folder : nil
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            return nil
        }
    }

    // MARK: state

    /// What has already been baked, read from the store so the UI can show it without a bake.
    public static func artifact(for clip: Clip) -> ProxyArtifact? {
        let manifest = storeDirectory(for: clip).appendingPathComponent("proxy.json")
        guard let data = try? Data(contentsOf: manifest),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let recorded = (json["path"] as? String).map { URL(fileURLWithPath: $0) }
        let file = recorded ?? publishedURL(for: clip)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let mode = ProxyMode(rawValue: (json["develop"] as? String) ?? "post") ?? .postReady
        return ProxyArtifact(clipID: clip.id,
                             mode: mode,
                             bytes: (json["bytes"] as? NSNumber)?.int64Value ?? 0,
                             frames: (json["frames"] as? NSNumber)?.intValue ?? 0,
                             rotation: (json["rotation"] as? NSNumber)?.intValue ?? 0,
                             seconds: 0,
                             bakedAt: (json["baked_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                                 ?? .distantPast,
                             path: file.path)
    }

    // MARK: bake

    /// Bake `clip` in `mode` and publish it. `progress` is called with a 0…1 fraction and a short status.
    public static func build(clip: Clip,
                             catalog: Catalog,
                             mode: ProxyMode,
                             codec: RawProxyBaker.Codec,
                             look: URL? = nil,
                             lookRange: ProxySpec.LookRange = .full,
                             storage requestedStorage: ProxyStorage? = nil,
                             progress: @escaping @Sendable (Double, String) -> Void) throws -> ProxyArtifact
    {
        let stem = stem(of: clip)
        // A proxy is a development of raw frames. A still has none and a stock-camera movie is already an
        // ordinary edit-ready file, so there is nothing to bake for either.
        guard clip.kind != .still, !clip.isStock else {
            throw ProxyBuilderError.bakeFailed("\(stem) is stock camera media; there are no raw frames to bake a proxy from")
        }
        guard Toolkit.ffmpeg.isInstalled else { throw ProxyBuilderError.bakeFailed(Toolkit.needsFFmpeg) }
        let storage = requestedStorage ?? Self.storage()
        let rotated = (try? catalog.appliedRotation(for: clip.id)) ?? 0
        let dir = storeDirectory(for: clip)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let started = Date()

        switch mode {
        case .matchRaw:
            // The raw frames must be readable: this bake decodes the original rather than the engine's Log
            // export, which is the whole point — but it means a proxy cannot be built from an unmounted clip.
            guard let mount = try MountRegistry.list(catalog: catalog)
                .first(where: { $0.clipID == clip.id && $0.live }) else {
                throw ProxyBuilderError.notMounted(stem)
            }
            progress(0.02, "Decoding \(clip.numFrames) raw frames")
            let raw = dir.appendingPathComponent("developing.mov")
            let encoded = try RawProxyBaker.encode(mount: mount.mountPoint, to: raw,
                                                   fps: (clip.fps ?? 24) > 0 ? (clip.fps ?? 24) : 24,
                                                   rotation: rotated, codec: codec) { done, total in
                progress(0.05 + 0.75 * Double(done) / Double(max(total, 1)), "Developing \(done)/\(total)")
            }
            progress(0.85, "Tagging and muxing audio")
            let final = dir.appendingPathComponent("publishing.mov")
            let wav = mount.mountPoint.appendingPathComponent(stem + ".wav")
            var args = ["-y", "-loglevel", "error", "-i", raw.path]
            let hasAudio = FileManager.default.fileExists(atPath: wav.path)
            if hasAudio { args += ["-i", wav.path, "-map", "0:v:0", "-map", "1:a:0", "-c:a", "pcm_s16le", "-shortest"] }
            args += ["-c:v", "copy", "-movflags", "+faststart"] + ProxySpec.colourTags + [final.path]
            guard run(tool("ffmpeg"), args) else { throw ProxyBuilderError.bakeFailed("tagging pass") }
            try? FileManager.default.removeItem(at: raw)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(ProxySpec.publishName(stem: stem)))
            try FileManager.default.moveItem(at: final, to: dir.appendingPathComponent(ProxySpec.publishName(stem: stem)))
            writeManifest(dir, clip: clip, rotation: rotated, mode: mode, look: nil,
                          lookRange: .full, bytes: bytes(dir.appendingPathComponent(ProxySpec.publishName(stem: stem))),
                          frames: encoded.frames, codec: codec.rawValue,
                          note: "ImageIO raw decode, sRGB-encoded, bt709 tags, \(codec.title)")
            return try finish(dir, clip: clip, catalog: catalog, mode: mode, rotation: rotated,
                          started: started, frames: encoded.frames, storage: storage, progress: progress)

        case .postReady:
            let export = engineExports.appendingPathComponent("\(stem)_prores_proxy_bt2020_applelog.mov")
            let sidecar = export.deletingPathExtension().appendingPathExtension("json")
            // The engine's export folder is shared by every clip on the machine, so an existing file is
            // only usable once its sidecar proves it is this clip's. Otherwise re-export over it.
            var reusable = FileManager.default.fileExists(atPath: export.path)
            if reusable, let data = try? Data(contentsOf: sidecar) {
                reusable = ProxySpec.SourceClaim.parse(data)?
                    .matches(clipPath: clip.path, fileSize: clip.fileSize, frameCount: clip.numFrames) ?? false
            } else if reusable {
                reusable = false
            }
            if !reusable {
                progress(0.05, "Encoding with the engine")
                guard run(tool("mcraw4vulkan"), ["pipe", "--export-proxy", clip.path]) else {
                    throw ProxyBuilderError.engineFailed(stem)
                }
                if let data = try? Data(contentsOf: sidecar),
                   let claim = ProxySpec.SourceClaim.parse(data),
                   !claim.matches(clipPath: clip.path, fileSize: clip.fileSize, frameCount: clip.numFrames) {
                    throw ProxyBuilderError.bakeFailed("the engine's export belongs to another clip")
                }
            }
            progress(0.45, "Baking the look")
            // "Ready to post" means the app's own look is part of the product, not an optional extra:
            // without it this bakes flat Apple Log (measured mean 107 against the look's 65).
            let defaultLook = ColourLUT.standardURL()
            let bakeLook = (look ?? defaultLook).map { ProxySpec.domainMappedLook($0, range: lookRange) }
            let chain = ProxySpec.bakeFilter(rotation: rotated, lookURL: bakeLook)
            let tmp = dir.appendingPathComponent("baking.mov")
            guard run(tool("ffmpeg"), ["-y", "-loglevel", "error", "-i", export.path, "-vf", chain, "-an",
                                       "-c:v", "prores_videotoolbox", "-profile:v", "0", "-allow_sw", "1",
                                       tmp.path]) else { throw ProxyBuilderError.bakeFailed("look pass") }
            progress(0.85, "Tagging")
            let tagged = dir.appendingPathComponent("tagged.mov")
            guard run(tool("ffmpeg"), ["-y", "-loglevel", "error", "-i", tmp.path, "-c", "copy"]
                + ProxySpec.colourTags + [tagged.path]) else { throw ProxyBuilderError.bakeFailed("tagging pass") }
            let target = dir.appendingPathComponent(ProxySpec.publishName(stem: stem))
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: tagged, to: target)
            try? FileManager.default.removeItem(at: tmp)
            let frames = fileFrames(target) ?? 0
            guard frames == clip.numFrames else {
                throw ProxyBuilderError.lostFrames(found: frames, expected: clip.numFrames)
            }
            writeManifest(dir, clip: clip, rotation: rotated, mode: mode, look: look ?? defaultLook, lookRange: lookRange,
                          bytes: bytes(target), frames: frames, codec: "",
                          note: "engine Log export + look chain")
            return try finish(dir, clip: clip, catalog: catalog, mode: mode, rotation: rotated,
                          started: started, frames: frames, storage: storage, progress: progress)
        }
    }

    private static func finish(_ dir: URL, clip: Clip, catalog: Catalog, mode: ProxyMode, rotation: Int,
                               started: Date, frames: Int, storage: ProxyStorage,
                               progress: @escaping @Sendable (Double, String) -> Void) throws -> ProxyArtifact
    {
        progress(0.92, "Publishing for Resolve")
        var file = dir.appendingPathComponent(ProxySpec.publishName(stem: stem(of: clip)))
        var placement = ProxyStorage.central
        if storage == .beside, let folder = besideDirectory(for: clip) {
            let dest = folder.appendingPathComponent(file.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.moveItem(at: file, to: dest)
            } catch {
                // Different volume: copy, prove the copy, then drop the one in the vault.
                if (try? FileManager.default.copyItem(at: file, to: dest)) != nil, bytes(dest) == bytes(file) {
                    try? FileManager.default.removeItem(at: file)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                }
            }
            if FileManager.default.fileExists(atPath: dest.path) {
                file = dest
                placement = .beside
            }
        }
        // Record where it actually went: the panel shows it, and `clean` looks it up rather than guessing.
        recordPlacement(dir, path: file.path, storage: placement)
        try publish(clip: clip, from: file, catalog: catalog)
        progress(1, "Done")
        return ProxyArtifact(clipID: clip.id, mode: mode, bytes: bytes(file), frames: frames,
                             rotation: rotation, seconds: Date().timeIntervalSince(started),
                             bakedAt: Date(), path: file.path)
    }

    /// Link the movie into the handoff folder and rebuild the frame-symlink folder when it no longer
    /// resolves — a re-mount can land on a new directory name and orphan every link built against the old.
    public static func publish(clip: Clip, from file: URL, catalog: Catalog) throws {
        let fm = FileManager.default
        try? fm.createDirectory(at: published, withIntermediateDirectories: true)
        let link = publishedURL(for: clip)
        if fm.fileExists(atPath: link.path) { try? fm.removeItem(at: link) }
        // Hard link when the proxy is on this volume; a symlink when it lives beside footage on another
        // disk — copying would put a second 700 MB file on the boot volume and make "beside the source"
        // pointless. Resolve already follows symlinks for the DNG hand-off folders.
        if !hardLink(file, to: link), (try? fm.createSymbolicLink(at: link, withDestinationURL: file)) == nil {
            try? fm.copyItem(at: file, to: link)
        }

        guard let mount = try MountRegistry.list(catalog: catalog)
            .first(where: { $0.clipID == clip.id && $0.live }) else { return }
        let seq = handoff.appendingPathComponent(stem(of: clip), isDirectory: true)
        let stale: Bool = {
            guard let entries = try? fm.contentsOfDirectory(at: seq, includingPropertiesForKeys: nil),
                  let first = entries.first(where: { $0.pathExtension == "dng" }) else { return true }
            return !fm.fileExists(atPath: first.path)
        }()
        if stale {
            try? fm.removeItem(at: seq)
            try? fm.createDirectory(at: seq, withIntermediateDirectories: true)
            for entry in (try? fm.contentsOfDirectory(at: mount.mountPoint, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.createSymbolicLink(at: seq.appendingPathComponent(entry.lastPathComponent),
                                           withDestinationURL: entry)
            }
        }
    }

    // MARK: helpers

    private static func writeManifest(_ dir: URL, clip: Clip, rotation: Int, mode: ProxyMode, look: URL?,
                                      lookRange: ProxySpec.LookRange, bytes: Int64, frames: Int,
                                      codec: String, note: String)
    {
        let body: [String: Any] = [
            "clip_id": clip.id,
            "source": clip.path,
            "fingerprint": clip.fingerprint,
            "frames": frames,
            "rotation": rotation,
            "develop": mode.rawValue,
            "codec": codec,
            "look": look?.lastPathComponent ?? "",
            "look_range": look == nil ? "" : (lookRange == .full ? "full" : "video"),
            "bytes": bytes,
            "colour": "bt709",
            "recipe": note,
            "baked_at": ISO8601DateFormatter().string(from: Date()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("proxy.json"))
        }
    }

    /// Merge the placement into the manifest so a second read knows where the movie actually is.
    private static func recordPlacement(_ dir: URL, path: String, storage: ProxyStorage) {
        let manifest = dir.appendingPathComponent("proxy.json")
        var json = (try? Data(contentsOf: manifest))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        json["path"] = path
        json["storage"] = storage.rawValue
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: manifest)
        }
    }

    private static func bytes(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
    }

    private static func fileFrames(_ url: URL) -> Int? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool("ffprobe"))
        p.arguments = ["-v", "error", "-select_streams", "v:0", "-count_packets",
                       "-show_entries", "stream=nb_read_packets", "-of", "csv=p=0", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func tool(_ name: String) -> String {
        // The decoder in use, which is normally the one inside the app.
        name == "mcraw4vulkan" ? LiveFrameSource.mcraw4vulkan : Tool.locate(name)
    }

    private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static func hardLink(_ from: URL, to dest: URL) -> Bool {
        from.path.withCString { src in dest.path.withCString { dst in link(src, dst) == 0 } }
    }

    /// Which clips have a proxy on disk right now — one store scan, not a stat per clip.
    public static func proxiedClipIDs() -> Set<Int64> {
        var ids = Set<Int64>()
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(atPath: store.path)) ?? []
        for name in dirs {
            let manifest = store.appendingPathComponent(name).appendingPathComponent("proxy.json")
            guard let data = try? Data(contentsOf: manifest),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = (json["clip_id"] as? NSNumber)?.int64Value,
                  let path = json["path"] as? String,
                  fm.fileExists(atPath: path) else { continue }
            ids.insert(id)
        }
        return ids
    }

    /// Delete a clip's proxy and its record. The source footage is never touched, and the DNG hand-off
    /// folder stays: it belongs to the mount, not to the proxy.
    public static func remove(for clip: Clip) {
        let fm = FileManager.default
        let dir = storeDirectory(for: clip)
        if let data = try? Data(contentsOf: dir.appendingPathComponent("proxy.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let path = json["path"] as? String,
           path.contains("/Proxies/") || path.hasPrefix(store.path) {
            try? fm.removeItem(atPath: path)
        }
        try? fm.removeItem(at: dir)
        try? fm.removeItem(at: publishedURL(for: clip))
    }
}
