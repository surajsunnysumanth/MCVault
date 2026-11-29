import Foundation
import MCRAWCore

/// `mcindex proxy generate|status|publish|clean` — the real generator, replacing the throwaway
/// `proxy stage` experiment.
///
/// Everything here is headless, which is how the owner verifies without opening a window. The rules it
/// implements are in `ProxySpec` and the evidence for them is `docs/PROXY-FINDINGS.md`.
enum ProxyCommand {

    static let engine = "/usr/local/bin/mcraw4vulkan"

    static func run(_ args: [String], catalog: Catalog) throws {
        guard let verb = args.first else {
            print(usage); exit(2)
        }
        switch verb {
        case "generate": try generate(Array(args.dropFirst()), catalog: catalog)
        case "status":   try status(Array(args.dropFirst()), catalog: catalog)
        case "publish":  try publish(Array(args.dropFirst()), catalog: catalog)
        case "clean":    try clean(Array(args.dropFirst()), catalog: catalog)
        case "develop":  try build(Array(args.dropFirst()) + ["--mode", "raw"], catalog: catalog)
        case "build":    try build(Array(args.dropFirst()), catalog: catalog)
        case "where":
            let rest = Array(args.dropFirst())
            if let raw = rest.first, let parsed = ProxyStorage(rawValue: raw) {
                ProxyBuilder.setStorage(parsed)
                print("proxies are written \(parsed.rawValue) (\(parsed.title.lowercased()))")
            } else {
                let current = ProxyBuilder.storage()
                print("proxies are written \(current.rawValue) (\(current.title.lowercased())) — set with: mcindex proxy where beside|central")
            }
        case "codec":
            let rest = Array(args.dropFirst())
            if let raw = rest.first, let parsed = RawProxyBaker.Codec(rawValue: raw) {
                ProxyBuilder.setCodec(parsed)
                print("raw bakes are written as \(parsed.title)")
            } else {
                let current = ProxyBuilder.codec()
                let options = RawProxyBaker.Codec.allCases.map(\.rawValue).joined(separator: "|")
                print("raw bakes are written as \(current.title) — set with: mcindex proxy codec \(options)")
            }
        default:
            print(usage); exit(2)
        }
    }

    /// `proxy build <clipId>... [--mode post|raw]` — the shared path. Both the window and the CLI come
    /// through `ProxyBuilder`, so a proxy baked from the app is byte-for-byte the recipe the CLI verifies.
    private static func build(_ args: [String], catalog: Catalog) throws {
        var mode = ProxyMode.postReady
        if let index = args.firstIndex(of: "--mode"), args.indices.contains(index + 1),
           let parsed = ProxyMode(rawValue: args[index + 1]) {
            mode = parsed
        }
        var storage: ProxyStorage?
        if let index = args.firstIndex(of: "--where"), args.indices.contains(index + 1),
           let parsed = ProxyStorage(rawValue: args[index + 1]) {
            storage = parsed
        }
        // The raw bake's codec. LT by default; `--codec 422|lt|proxy` for one bake without changing
        // the shared setting.
        var codec = ProxyBuilder.codec()
        if let index = args.firstIndex(of: "--codec"), args.indices.contains(index + 1),
           let parsed = RawProxyBaker.Codec(rawValue: args[index + 1]) {
            codec = parsed
        }
        let ids = args.compactMap { Int64($0) }
        guard !ids.isEmpty else {
            print("usage: mcindex proxy build <clipId>... [--mode post|raw] [--where beside|central] [--codec 422|lt|proxy]")
            exit(2)
        }
        var made = 0, failed = 0
        for id in ids {
            guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
                print("✗ no clip \(id)"); failed += 1; continue
            }
            let stem = URL(fileURLWithPath: clip.path).deletingPathExtension().lastPathComponent
            do {
                let artifact = try ProxyBuilder.build(clip: clip, catalog: catalog, mode: mode,
                                                      codec: codec, storage: storage) { _, status in
                    print("  … \(status)")
                }
                let size = ByteCountFormatter.string(fromByteCount: artifact.bytes, countStyle: .file)
                print("✓ \(stem): \(mode.rawValue)\(mode == .matchRaw ? " · \(codec.title)" : ""), "
                      + "\(artifact.frames) frames, \(artifact.rotation)°, "
                      + "\(size), \(String(format: "%.1f s", artifact.seconds))")
                print("  → \(artifact.path)")
                made += 1
            } catch {
                print("✗ \(stem): \(error.localizedDescription)")
                failed += 1
            }
        }
        print("\nbaked \(made), failed \(failed)")
        if failed > 0 { exit(1) }
    }

    private static let usage = """
    usage: mcindex proxy <generate|status|publish|clean> [args]

      generate <clipId>... [--force] [--no-look] [--look <file.cube>] [--look-range full|video]
                                                   bake a Resolve proxy (a LUT exported from
                                                   Resolve expects --look-range video): rotation + the app's look, tagged
                                                   Rec.709, stored by fingerprint and published as <stem>.mov
      status  [--all]                              what has a proxy, where it is, and whether it is stale
      publish [<clipId>...]                        rebuild ~/.mcvault/resolve (sequences + proxies) in place
      clean   [--dry-run]                          remove proxies whose source fingerprint is gone
      build   <clipId>... [--mode post|raw] [--where beside|central] [--codec 422|lt|proxy]
      where   [beside|central]                     where the next bake lands
      codec   [422|lt|proxy]                       the raw bake's codec (ProRes 422 LT by default)
    """

    // MARK: paths

    static var vault: URL {
        URL(fileURLWithPath: NSString(string: "~/.mcvault").expandingTildeInPath)
    }
    static var store: URL { vault.appendingPathComponent("proxies", isDirectory: true) }
    static var handoff: URL { vault.appendingPathComponent("resolve", isDirectory: true) }
    static var published: URL { handoff.appendingPathComponent("proxies", isDirectory: true) }
    static var engineExports: URL {
        URL(fileURLWithPath: NSString(string: "~/mcraw4vulkan/exported_proxies").expandingTildeInPath)
    }

    // MARK: generate

    private static func generate(_ args: [String], catalog: Catalog) throws {
        let ids = args.compactMap { Int64($0) }
        let force = args.contains("--force")
        let noLook = args.contains("--no-look")
        /// `--look <file.cube>` bakes any cube instead of the app's playback look — e.g. a CST exported
        /// from Resolve, so the proxy and the raw grade agree by construction.
        let customLook: URL? = {
            guard let i = args.firstIndex(of: "--look"), i + 1 < args.count else { return nil }
            let url = URL(fileURLWithPath: NSString(string: args[i + 1]).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else {
                print("✗ --look: no cube at \(url.path)"); exit(2)
            }
            return url
        }()
        guard !ids.isEmpty else { print(usage); exit(2) }

        let fm = FileManager.default
        let lookRange: ProxySpec.LookRange = {
            guard let i = args.firstIndex(of: "--look-range"), i + 1 < args.count,
                  let r = ProxySpec.LookRange(rawValue: args[i + 1]) else { return .full }
            return r
        }()
        let look = noLook ? nil : (customLook ?? ColourLUT.standardURL())
        if !noLook, look == nil {
            print("! no look cube in ~/.mcvault/luts — baking rotation only")
        }

        var made = 0, skipped = 0, failed = 0
        for id in ids {
            guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
                print("✗ \(id): not in the catalogue"); failed += 1; continue
            }
            let clipURL = URL(fileURLWithPath: clip.path)
            let stem = clipURL.deletingPathExtension().lastPathComponent

            guard fm.fileExists(atPath: clip.path) else {
                print("✗ \(stem): source not readable (\(clip.volume) is not connected)")
                failed += 1; continue
            }

            let dir = ProxySpec.storeDirectory(root: store, fingerprint: fingerprint(of: clip))
            let target = dir.appendingPathComponent(ProxySpec.publishName(stem: stem))
            let manifest = dir.appendingPathComponent("proxy.json")

            if !force, fm.fileExists(atPath: target.path), upToDate(manifest: manifest, rotation: rotation(of: clip, catalog)) {
                print("· \(stem): already baked"); skipped += 1
                try publishOne(clip: clip, stem: stem, from: target, catalog: catalog)
                continue
            }

            // 1. The engine's own export: needed once, and it skips by existence, so it is cheap to ask
            //    for every time and expensive only when it must encode.
            let engineProxy = engineExports
                .appendingPathComponent("\(stem)_prores_proxy_bt2020_applelog.mov")
            let engineSidecar = engineProxy.deletingPathExtension().appendingPathExtension("json")
            if !fm.fileExists(atPath: engineProxy.path) {
                print("… \(stem): encoding with mcraw4vulkan (~6 s per 3.7 s clip)")
                guard runEngine([ "pipe", "--export-proxy", clip.path ]) else {
                    print("✗ \(stem): mcraw4vulkan failed"); failed += 1; continue
                }
            }

            // 2. Prove the proxy belongs to this clip before adopting it. The engine's folder is shared by
            //    every clip on the machine, and shared stems are already a hazard in the mount registry.
            if let data = try? Data(contentsOf: engineSidecar) {
                guard let claim = ProxySpec.SourceClaim.parse(data) else {
                    print("✗ \(stem): unreadable sidecar — refusing to adopt an unidentified proxy")
                    failed += 1; continue
                }
                guard claim.matches(clipPath: clip.path, fileSize: clip.fileSize, frameCount: clip.numFrames) else {
                    print("""
                    ✗ \(stem): the proxy in the export folder belongs to something else
                        claims \(claim.basename), \(claim.bytes) bytes, \(claim.frames) frames
                        catalogue says \(clip.fileSize) bytes, \(clip.numFrames) frames
                    """)
                    failed += 1; continue
                }
            } else {
                print("✗ \(stem): no sidecar beside the proxy — refusing to adopt it unverified")
                failed += 1; continue
            }

            // 3. Bake: rotation (Clip Attributes cannot reach a proxy) and the look (a clip has one colour
            //    interpretation, so the proxy has to arrive correct on its own), tagged Rec.709.
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let tmp = dir.appendingPathComponent("baking.mov")
            // A Resolve-exported cube is re-sampled onto the domain `lut3d` is handed, because the range
            // cannot survive filter negotiation (see ProxySpec.LookRange). The manifest still records the
            // look the owner asked for, not the derived table.
            let bakeLook = look.map { ProxySpec.domainMappedLook($0, range: lookRange) }
            let chain = ProxySpec.bakeFilter(rotation: rotation(of: clip, catalog), lookURL: bakeLook)
            let ok = runFFmpeg(["-y", "-loglevel", "error", "-i", engineProxy.path,
                                "-vf", chain, "-an",
                                "-c:v", "prores_videotoolbox", "-profile:v", "0", "-allow_sw", "1",
                                tmp.path])
            // The colour tags cannot be written in the encoding pass: VideoToolbox's ProRes muxer
            // overwrites two of the three (measured — primaries survived, transfer and matrix did not).
            // A copy pass stamps all four correctly and costs a fraction of a second.
            let tagged = dir.appendingPathComponent("tagged.mov")
            let taggedOK = ok && runFFmpeg(["-y", "-loglevel", "error", "-i", tmp.path,
                                            "-c", "copy"] + ProxySpec.colourTags + [tagged.path])
            let frames = taggedOK ? fileFrames(tagged) : nil
            guard taggedOK, frames == clip.numFrames else {
                print("✗ \(stem): bake failed or lost frames (\(frames ?? -1) of \(clip.numFrames))")
                try? fm.removeItem(at: tmp); try? fm.removeItem(at: tagged)
                failed += 1; continue
            }
            // Atomic publish: a half-written bake must never look like a finished proxy.
            try? fm.removeItem(at: target)
            try fm.moveItem(at: tagged, to: target)
            try? fm.removeItem(at: tmp)
            writeManifest(manifest, clip: clip, rotation: rotation(of: clip, catalog), look: look,
                          lookRange: lookRange, bytes: fileBytes(target))
            print("✓ \(stem): \(rotation(of: clip, catalog))° baked, look \(look?.lastPathComponent ?? "none"), "
                  + "\(byteString(fileBytes(target)))")
            made += 1
            try publishOne(clip: clip, stem: stem, from: target, catalog: catalog)
        }

        try? fm.createDirectory(at: published, withIntermediateDirectories: true)
        print("""

        baked \(made), already there \(skipped), failed \(failed)
        in Resolve: import ~/.mcvault/resolve/ into the Media Pool, select the clips,
                    right-click → Link Proxy Media → \(published.path)
        """)
    }

    // MARK: publish

    /// The two halves of the handoff: a stable-named link to the proxy, and a folder of symlinks to the
    /// mounted frames so Resolve imports one clip per sequence. Paths are stable by design — Resolve
    /// remembers every path it imported, and the mount's `__<hash>` is not something to expose to it.
    private static func publishOne(clip: Clip, stem: String, from proxy: URL, catalog: Catalog) throws {
        let fm = FileManager.default
        try? fm.createDirectory(at: published, withIntermediateDirectories: true)
        let link = published.appendingPathComponent(ProxySpec.publishName(stem: stem))
        // Always refresh: a re-bake replaces the store file with a new inode, so an existing handoff
        // link would keep serving the old bytes while `proxy.json` claims the new look (measured — the
        // toggle test in Resolve was showing a bake two looks stale).
        if fm.fileExists(atPath: link.path) { try? fm.removeItem(at: link) }
        if !hardLink(proxy, to: link) { try? fm.copyItem(at: proxy, to: link) }

        guard let mount = try MountRegistry.list(catalog: catalog)
            .first(where: { $0.clipID == clip.id && $0.live }) else { return }
        let seq = handoff.appendingPathComponent(stem, isDirectory: true)
        // Rebuild when the folder is missing *or* its links no longer resolve: re-mounting the engine
        // can land on a new directory name, which silently orphans every link built against the old one.
        let stale: Bool = {
            guard let entries = try? fm.contentsOfDirectory(at: seq, includingPropertiesForKeys: nil),
                  let first = entries.first(where: { $0.pathExtension == "dng" }) else { return true }
            return !fm.fileExists(atPath: first.path)
        }()
        if stale {
            try? fm.removeItem(at: seq)
            try? fm.createDirectory(at: seq, withIntermediateDirectories: true)
            for file in (try? fm.contentsOfDirectory(at: mount.mountPoint, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.createSymbolicLink(at: seq.appendingPathComponent(file.lastPathComponent),
                                           withDestinationURL: file)
            }
        }
    }

    private static func publish(_ args: [String], catalog: Catalog) throws {
        let ids = args.compactMap { Int64($0) }
        let clips = try ids.isEmpty ? catalog.find(where: "", order: "id", limit: 100_000)
                                    : ids.compactMap { try catalog.find(where: "id = \($0)", limit: 1).first }
        var n = 0
        for clip in clips {
            // Ask the manifest where the movie is rather than assuming the vault: since proxies default to
            // a Proxies/ folder beside the footage, the store usually holds only proxy.json.
            guard let artifact = ProxyBuilder.artifact(for: clip) else { continue }
            try ProxyBuilder.publish(clip: clip, from: URL(fileURLWithPath: artifact.path), catalog: catalog)
            n += 1
        }
        print("published \(n) → \(handoff.path)")
    }

    // MARK: status / clean

    private static func status(_ args: [String], catalog: Catalog) throws {
        let all = args.contains("--all")
        let clips = try catalog.find(where: "", order: "id", limit: 100_000)
        var ready = 0, missing = 0, stale = 0
        for clip in clips {
            let stem = URL(fileURLWithPath: clip.path).deletingPathExtension().lastPathComponent
            let dir = ProxySpec.storeDirectory(root: store, fingerprint: fingerprint(of: clip))
            // The movie may sit beside the footage now, so trust the recorded path over the store.
            let file = ProxyBuilder.artifact(for: clip).map { URL(fileURLWithPath: $0.path) }
                ?? dir.appendingPathComponent(ProxySpec.publishName(stem: stem))
            let exists = FileManager.default.fileExists(atPath: file.path)
            if exists {
                if upToDate(manifest: dir.appendingPathComponent("proxy.json"), rotation: rotation(of: clip, catalog)) {
                    ready += 1
                } else {
                    stale += 1
                    if all { print("~ \(stem): rotation or look changed since it was baked") }
                }
            } else {
                missing += 1
                if all { print("· \(stem): no proxy") }
            }
        }
        let rotations = Dictionary(grouping: clips, by: { rotation(of: $0, catalog) })
            .map { "\($0.key)°: \($0.value.count)" }.sorted()
        print("""

        proxies ready \(ready), stale \(stale), none \(missing)   (of \(clips.count) clips)
        rotation groups for Resolve Clip Attributes → \(rotations.joined(separator: " · "))
        """)
    }

    private static func clean(_ args: [String], catalog: Catalog) throws {
        let dry = args.contains("--dry-run")
        let live = Set(try catalog.find(where: "", order: "id", limit: 100_000).map { fingerprint(of: $0) })
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: store.path) else {
            print("nothing stored"); return
        }
        var removed = 0
        for name in dirs where !live.contains(name) {
            let path = store.appendingPathComponent(name)
            // A proxy now usually lives beside the footage, so deleting only the vault folder would
            // orphan hundreds of megabytes on the card. Remove the recorded file too — but only inside a
            // Proxies folder, so a bad manifest can never delete something the owner made.
            var beside: URL?
            if let data = try? Data(contentsOf: path.appendingPathComponent("proxy.json")),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let recorded = json["path"] as? String {
                let file = URL(fileURLWithPath: recorded)
                if file.deletingLastPathComponent().lastPathComponent == "Proxies" { beside = file }
            }
            print("\(dry ? "would remove" : "removing") \(name) — no clip carries this fingerprint"
                  + (beside.map { " (+ \($0.path))" } ?? ""))
            if !dry {
                try? FileManager.default.removeItem(at: path)
                if let beside { try? FileManager.default.removeItem(at: beside) }
                removed += 1
            }
        }
        print(dry ? "dry run: \(removed) would go" : "removed \(removed)")
    }

    // MARK: helpers

    /// The same value the window draws with: `appliedRotation` already applies the override precedence.
    private static func rotation(of clip: Clip, _ catalog: Catalog) -> Int {
        (try? catalog.appliedRotation(for: clip.id)) ?? 0
    }

    private static func fingerprint(of clip: Clip) -> String { clip.fingerprint.isEmpty ? "clip-\(clip.id)" : clip.fingerprint }

    private static func upToDate(manifest url: URL, rotation: Int) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let baked = (json["rotation"] as? NSNumber)?.intValue else { return false }
        return baked == rotation
    }

    private static func writeManifest(_ url: URL, clip: Clip, rotation: Int, look: URL?,
                                      lookRange: ProxySpec.LookRange, bytes: Int64) {
        let body: [String: Any] = [
            "clip_id": clip.id,
            "source": clip.path,
            "fingerprint": clip.fingerprint,
            "frames": clip.numFrames,
            "rotation": rotation,
            "look": look?.lastPathComponent ?? "",
            "look_range": look == nil ? "" : (lookRange == .full ? "full" : "video"),
            "bytes": bytes,
            "colour": "bt709",
            "baked_at": ISO8601DateFormatter().string(from: Date()),
            "recipe": "mcraw4vulkan --export-proxy → rotate + lut3d → prores_videotoolbox",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url)
        }
    }

    private static func fileBytes(_ url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
    }

    private static func byteString(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    /// Proves a bake kept every frame rather than trusting ffmpeg's exit code.
    private static func fileFrames(_ url: URL) -> Int? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: ffprobe); 
        p.arguments = ["-v", "error", "-select_streams", "v:0", "-count_packets",
                       "-show_entries", "stream=nb_read_packets", "-of", "csv=p=0", url.path]
        let pipe = Pipe(); p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static var ffmpeg: String { tool("ffmpeg") }
    private static var ffprobe: String { tool("ffprobe") }

    private static func tool(_ name: String) -> String {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return "/usr/bin/\(name)"
    }

    private static func runFFmpeg(_ args: [String]) -> Bool { run(ffmpeg, args) }
    private static func runEngine(_ args: [String]) -> Bool { run(engine, args) }

    private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static func hardLink(_ from: URL, to dest: URL) -> Bool {
        from.path.withCString { src in dest.path.withCString { dst in link(src, dst) == 0 } }
    }
}
