import Foundation
import MCRAWCore

/// `mcindex proxy stage <clipId>` — the experiment the two assessments asked for, and nothing more.
///
/// It packages one already-generated proxy into isolated folders that each test exactly one hypothesis
/// about how DaVinci Resolve matches a proxy to an **image sequence** clip:
///
///   * the name it insists on (first frame, stem, or stem with a trailing underscore),
///   * the frame rate it insists on (the proxy's native 24.00396, or a 24.000 conform),
///   * whether a `Proxy/` folder beside the sequence is picked up without linking at all.
///
/// Resolve's manual states the four criteria (same name, same timecode, same rate, supported codec)
/// but says nothing about sequences, and the installed Resolve is the free build with scripting
/// disabled, so the answers have to come from one manual sitting in Resolve. This verb exists to make
/// that sitting cheap: every candidate is a folder holding exactly one file, because handing one
/// directory several aliases would test ambiguity rather than the rule.
///
/// Nothing here is the real feature. The conform and the packaging are the parts worth keeping.
enum ProxyStage {

    /// Where mcraw4vulkan publishes, fixed by the engine.
    static let engineExports = NSString(string: "~/mcraw4vulkan/exported_proxies").expandingTildeInPath

    static func run(_ args: [String], catalog: Catalog) throws {
        if args.first == "group" {
            try runGroup(Array(args.dropFirst()), catalog: catalog)
            return
        }
        guard args.first == "stage", args.count >= 2, let clipID = Int64(args[1]) else {
            print("usage: mcindex proxy stage <clipId> [--out <dir>] [--rate 24]")
            print("       mcindex proxy group <clipId> <clipId> ... [--rate 24]")
            exit(2)
        }
        func flag(_ name: String, _ def: String? = nil) -> String? {
            if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
            return def
        }

        guard let clip = try catalog.find(where: "id = \(clipID)", limit: 1).first else {
            print("✗ no clip \(clipID) in the catalogue")
            exit(4)
        }
        let source = URL(fileURLWithPath: clip.path)
        let stem = source.deletingPathExtension().lastPathComponent

        // 0. The source itself. A clip on an unplugged disk must say so, not send the reader off to
        //    generate a proxy from a file that is not there.
        guard FileManager.default.fileExists(atPath: clip.path) else {
            let disks = Set(VolumeCatalog.mountedNames())
            let why = disks.contains(clip.volume) ? "the file is missing from \(clip.volume)"
                                                  : "\(clip.volume) is not connected"
            print("✗ \(stem) is not readable: \(why)\n  plug the disk in, then re-run")
            exit(6)
        }

        // 1. The proxy mcraw4vulkan already made (the fixed folder, and its sidecar for identity).
        let proxy = URL(fileURLWithPath: engineExports)
            .appendingPathComponent("\(stem)_prores_proxy_bt2020_applelog.mov")
        let sidecar = proxy.deletingPathExtension().appendingPathExtension("json")
        guard FileManager.default.fileExists(atPath: proxy.path) else {
            print("""
            ✗ no proxy yet for \(stem)
              generate one first (about 6 s for a short clip):
                mcraw4vulkan pipe --export-proxy "\(clip.path)"
            """)
            exit(3)
        }
        if let data = try? Data(contentsOf: sidecar),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let bytes = (json["source_file_bytes"] as? NSNumber)?.int64Value
            let frames = (json["frame_count"] as? NSNumber)?.intValue
            if let bytes, bytes != clip.fileSize {
                print("! sidecar source size \(bytes) ≠ catalogue \(clip.fileSize) — this proxy may belong to another clip")
            }
            if let frames, frames != clip.numFrames {
                print("! sidecar frames \(frames) ≠ catalogue \(clip.numFrames)")
            }
        } else {
            print("! no readable sidecar beside the proxy — identity unchecked")
        }

        // 2. The mount: the sequence Resolve will import. Refuse rather than package dangling links.
        let mount = try MountRegistry.list(catalog: catalog)
            .first { $0.clipID == clip.id && $0.live }
        guard let mount else {
            print("""
            ✗ \(stem) is not mounted
              mount it, then re-run:
                mcraw4vulkan dng "\(clip.path)"
            """)
            exit(5)
        }

        // 3. A staging tree named by identity rather than by the mount's hash: the hash changes when a
        // clip is re-mounted, and Resolve remembers the path of every sequence it imported.
        let rate = Double(flag("--rate", "24") ?? "24") ?? 24
        let key = "\(stem)-\(clip.fingerprint.prefix(6))"
        let root = URL(fileURLWithPath: NSString(string: flag("--out", "~/mcvault-proxy-stage")!)
            .expandingTildeInPath).appendingPathComponent(key)
        let fm = FileManager.default
        try? fm.removeItem(at: root)          // staging is disposable; a re-run replaces it
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // The sequence: links to the mounted frames and the clip's audio, so Resolve sees one clip.
        let sequence = root.appendingPathComponent("sequence")
        try fm.createDirectory(at: sequence, withIntermediateDirectories: true)
        let mountedFiles = try fm.contentsOfDirectory(at: mount.mountPoint, includingPropertiesForKeys: nil)
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in mountedFiles {
            try? fm.createSymbolicLink(at: sequence.appendingPathComponent(file.lastPathComponent),
                                       withDestinationURL: file)
        }

        // 4. The candidates, each in its own folder, each holding one file.
        let candidates = root.appendingPathComponent("candidates")
        try fm.createDirectory(at: candidates, withIntermediateDirectories: true)

        func place(_ folder: String, name: String, from file: URL, hardLinked: Bool) throws -> URL {
            let dir = candidates.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = dir.appendingPathComponent(name)
            if hardLinked {
                // A hard link costs no bytes and behaves like a real file to every reader.
                if !hardLink(file, to: dst) {
                    try? fm.createSymbolicLink(at: dst, withDestinationURL: file)
                }
            } else {
                try fm.copyItem(at: file, to: dst)
            }
            return dst
        }

        let firstFrameName = "\(stem)_000000.mov"
        var report: [(String, URL, String)] = []
        report.append(("01 first-frame name, native rate", try place("01-name-firstframe", name: firstFrameName, from: proxy, hardLinked: true), "name = \(firstFrameName)"))
        report.append(("02 stem name, native rate", try place("02-name-stem", name: "\(stem).mov", from: proxy, hardLinked: true), "name = \(stem).mov"))
        report.append(("03 stem + underscore, native", try place("03-name-stem-underscore", name: "\(stem)_.mov", from: proxy, hardLinked: true), "name = \(stem)_.mov"))

        // 5. The conform: same frames, rate restamped, timecode added — no re-encode (measured 0.18 s).
        //    Both assessments named the rate as the likeliest failure, so it gets its own candidates.
        var conformed: URL?
        if let ffmpeg = which("ffmpeg") {
            let tmp = root.appendingPathComponent("conformed-\(Int(rate))p.mov")
            let ok = shell(ffmpeg, [
                "-y", "-loglevel", "error",
                "-r", String(format: "%g", rate), "-i", proxy.path,
                "-map", "0", "-c", "copy",
                "-timecode", "00:00:00:00",
                "-video_track_timescale", String(Int(rate * 1000)),
                tmp.path,
            ])
            if ok, let probe = probe(tmp) {
                conformed = tmp
                print("  conformed to \(Int(rate)) fps: \(probe)")
            } else {
                print("! conform failed — the \(Int(rate)) fps candidates will be missing")
            }
        } else {
            print("! ffmpeg not found — only the native-rate candidates were built")
        }

        if let conformed {
            let tag = "-\(Int(rate))p"
            report.append(("04 first-frame name, \(Int(rate)) fps", try place("04-name-firstframe\(tag)", name: firstFrameName, from: conformed, hardLinked: true), "conformed"))
            report.append(("05 stem name, \(Int(rate)) fps", try place("05-name-stem\(tag)", name: "\(stem).mov", from: conformed, hardLinked: true), "conformed"))
        }

        // 5b. Rotation. Measured on the owner's machine: Clip Attributes rotation in Resolve fixes
        //     the mounted DNG sequence but NOT a linked proxy, so a proxy has to carry the rotation
        //     itself. Two ways, both staged: baked into the pixels (VideoToolbox ProRes, 3.5 s for 185
        //     frames) and as a container display matrix (0.22 s, honoured only if Resolve reads it).
        //     The filter mapping is the app's own (LivePreview): 90 → transpose=1, 270 → transpose=2.
        if let degText = flag("--rotate"), let deg = Int(degText), deg != 0 {
            let vf: String
            switch ((deg % 360) + 360) % 360 {
            case 90: vf = "transpose=1"
            case 180: vf = "hflip,vflip"
            case 270: vf = "transpose=2"
            default: vf = ""
            }
            guard !vf.isEmpty else {
                print("! --rotate must be 90, 180 or 270"); exit(2)
            }
            if let ffmpeg = which("ffmpeg") {
                let baked = root.appendingPathComponent("rotated-\(deg).mov")
                let ok = shell(ffmpeg, ["-y", "-loglevel", "error", "-i", proxy.path,
                                        "-vf", vf, "-an",
                                        "-c:v", "prores_videotoolbox", "-profile:v", "0", "-allow_sw", "1",
                                        baked.path])
                if ok, let note = probe(baked) {
                    report.append(("06 baked rotation \(deg)°", try place("06-baked-rotation", name: "\(stem).mov", from: baked, hardLinked: true), note))
                } else {
                    print("! baking rotation failed")
                }

                let meta = root.appendingPathComponent("rotated-meta-\(deg).mov")
                let okMeta = shell(ffmpeg, ["-y", "-loglevel", "error",
                                            "-display_rotation", String(deg), "-i", proxy.path,
                                            "-c", "copy", meta.path])
                if okMeta, let note = probe(meta) {
                    report.append(("07 rotation as metadata \(deg)°", try place("07-rotation-metadata", name: "\(stem).mov", from: meta, hardLinked: true), note))
                } else {
                    print("! metadata rotation failed")
                }
            }
        }

        // 6. The convention test: a Proxy folder beside the sequence, which is how Blackmagic's own
        //    generator lays itself out. If Resolve takes this one, no linking step is needed at all.
        let beside = root.appendingPathComponent("sequence-with-proxy")
        try fm.createDirectory(at: beside, withIntermediateDirectories: true)
        for file in mountedFiles {
            try? fm.createSymbolicLink(at: beside.appendingPathComponent(file.lastPathComponent),
                                       withDestinationURL: file)
        }
        let proxyFolder = beside.appendingPathComponent("Proxy")
        try fm.createDirectory(at: proxyFolder, withIntermediateDirectories: true)
        let conventionSource = conformed ?? proxy
        let conventionLink = proxyFolder.appendingPathComponent("\(stem).mov")
        if !hardLink(conventionSource, to: conventionLink) {
            try? fm.copyItem(at: conventionSource, to: conventionLink)
        }

        writeReadme(root, clip: clip, stem: stem, rate: rate, report: report,
                    hasConform: conformed != nil, sequence: sequence, beside: beside)
        writeManifest(root, clip: clip, stem: stem, proxy: proxy, rate: rate, report: report)

        print("""

        ✓ staged \(stem)
          sequence:   \(sequence.path)
          candidates: \(candidates.path)
          read this:  \(root.appendingPathComponent("README.txt").path)
        """)
    }


    // MARK: - group mode: the same question, for many clips at once

    /// `mcindex proxy group <clipId>...` — the second experiment.
    ///
    /// Linking one file to one clip turned out to ignore the filename entirely (every candidate linked),
    /// which means the name rule only bites when Resolve has to *choose*: a directory of proxies matched
    /// against a selection of clips. That is also the only route that scales to a whole library, so it
    /// is the one worth measuring next. Three directories, one naming scheme each, same clips.
    static func runGroup(_ args: [String], catalog: Catalog) throws {
        let ids = args.compactMap { Int64($0) }
        guard !ids.isEmpty else {
            print("usage: mcindex proxy group <clipId> <clipId> ... [--rate 24]")
            exit(2)
        }
        func flag(_ name: String, _ def: String? = nil) -> String? {
            if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
            return def
        }
        let rate = Double(flag("--rate", "24") ?? "24") ?? 24
        let fm = FileManager.default

        let root = URL(fileURLWithPath: NSString(string: "~/mcvault-proxy-stage").expandingTildeInPath)
            .appendingPathComponent("group-\(ids.count)-clips")
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let schemes = [("01-name-stem", { (stem: String) in "\(stem).mov" }),
                       ("02-name-stem-underscore", { (stem: String) in "\(stem)_.mov" }),
                       ("03-name-firstframe", { (stem: String) in "\(stem)_000000.mov" })]
        for (folder, _) in schemes {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let work = root.appendingPathComponent(".files")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        var staged: [String] = []
        for id in ids {
            guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
                print("✗ no clip \(id)"); exit(4)
            }
            let source = URL(fileURLWithPath: clip.path)
            let stem = source.deletingPathExtension().lastPathComponent
            guard fm.fileExists(atPath: clip.path) else {
                print("✗ \(stem): source not readable (\(clip.volume))"); exit(6)
            }
            let proxy = URL(fileURLWithPath: engineExports)
                .appendingPathComponent("\(stem)_prores_proxy_bt2020_applelog.mov")
            guard fm.fileExists(atPath: proxy.path) else {
                print("✗ \(stem): no proxy yet\n    mcraw4vulkan pipe --export-proxy \"\(clip.path)\"")
                exit(3)
            }
            guard let mount = try MountRegistry.list(catalog: catalog)
                .first(where: { $0.clipID == id && $0.live }) else {
                print("✗ \(stem): not mounted\n    mcraw4vulkan dng \"\(clip.path)\"")
                exit(5)
            }

            // The sequence Resolve imports, one folder per clip, all in this parent.
            let seq = root.appendingPathComponent("sequence-\(stem)")
            try fm.createDirectory(at: seq, withIntermediateDirectories: true)
            for file in try fm.contentsOfDirectory(at: mount.mountPoint, includingPropertiesForKeys: nil) {
                try? fm.createSymbolicLink(at: seq.appendingPathComponent(file.lastPathComponent),
                                           withDestinationURL: file)
            }

            // One conformed file per clip, then a name per scheme pointing at it.
            guard let ffmpeg = which("ffmpeg") else { print("✗ ffmpeg not found"); exit(7) }
            let conformed = work.appendingPathComponent("\(stem)-\(Int(rate))p.mov")
            let ok = shell(ffmpeg, ["-y", "-loglevel", "error",
                                    "-r", String(format: "%g", rate), "-i", proxy.path,
                                    "-map", "0", "-c", "copy",
                                    "-timecode", "00:00:00:00",
                                    "-video_track_timescale", String(Int(rate * 1000)),
                                    conformed.path])
            guard ok, let note = probe(conformed) else {
                print("✗ \(stem): conform failed"); exit(8)
            }
            for (folder, name) in schemes {
                let dst = root.appendingPathComponent(folder).appendingPathComponent(name(stem))
                if !hardLink(conformed, to: dst) { try? fm.copyItem(at: conformed, to: dst) }
            }
            staged.append("\(id)  \(stem)  \(clip.numFrames) frames  [\(note)]")
        }

        let readme = """
        MCVault — directory-linking test (\(ids.count) clips)
        ================================================================

        Linking one file to one clip ignored the filename: every candidate linked. So the
        name rule only matters when Resolve has to CHOOSE — a directory of proxies matched
        against several clips. That is also the only way to do this at library scale.

        All the proxies here are exactly \(Int(rate)).000 fps with timecode 00:00:00:00, so the
        rate is not a variable: only the name changes between the three folders.

        WHAT TO DO

        1. In Resolve (project at \(Int(rate)) fps), drag ALL of these folders into the Media Pool
           at once — they are the clips, and the proxies must be linked to them, not the reverse:
        \(ids.map { "     " + root.appendingPathComponent("sequence-\($0)").path }.joined(separator: "\n"))

           Note what Resolve calls each clip.

        2. Select all \(ids.count) clips, right-click → Link Proxy Media, and choose this DIRECTORY:
             01-name-stem
           How many of the \(ids.count) linked? (Proxy column in List view shows a resolution or None.)

        3. Unlink them (right-click → Unlink Proxy Media), then repeat with:
             02-name-stem-underscore
             03-name-firstframe

        4. Report, per folder, how many of \(ids.count) linked — and if any refused, the wording.

        WHAT THE ANSWERS MEAN

          One folder links all \(ids.count): that is the naming rule, and the feature can publish
          proxies under that name and be done — no per-clip clicking for the whole library.
          None link: directory matching needs something we are not supplying (likely a real
          timecode on the sequence, or Resolve's own Proxy folder layout), and the honest route
          becomes per-clip linking, or generating proxies with Resolve's own engine.

        Staged clips:
        \(staged.map { "  " + $0 }.joined(separator: "\n"))
        """
        try readme.write(to: root.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        print("""

        ✓ staged \(ids.count) clips for directory linking
          root: \(root.path)
          sequences: \(root.path)/sequence-*
          candidates: 01-name-stem, 02-name-stem-underscore, 03-name-firstframe
          read this: \(root.path)/README.txt
        """)
    }

    // MARK: - helpers

    /// `link(2)`, which Swift exposes only as taking C strings.
    private static func hardLink(_ from: URL, to dest: URL) -> Bool {
        from.path.withCString { src in dest.path.withCString { dst in link(src, dst) == 0 } }
    }

    private static func which(_ tool: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(dir)/\(tool)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    @discardableResult
    private static func shell(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// "89 frames at 24/1, timecode 00:00:00:00" — what the conform actually produced.
    private static func probe(_ url: URL) -> String? {
        guard let ffprobe = which("ffprobe") else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffprobe)
        p.arguments = ["-v", "error", "-select_streams", "v:0",
                       "-show_entries", "stream=r_frame_rate,nb_frames",
                       "-of", "csv=p=0", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func writeReadme(_ root: URL, clip: Clip, stem: String, rate: Double,
                                    report: [(String, URL, String)], hasConform: Bool,
                                    sequence: URL, beside: URL) {
        var lines: [String] = []
        lines.append("MCVault — proxy test package for \(stem)")
        lines.append(String(repeating: "=", count: 64))
        lines.append("")
        lines.append("This is a throwaway package that answers one question: what does DaVinci Resolve")
        lines.append("require before it will accept a proxy for a DNG *sequence*? Resolve's manual gives")
        lines.append("four criteria but says nothing about sequences, so it has to be observed once.")
        lines.append("")
        lines.append("Source clip : \(clip.path)")
        lines.append("Frames      : \(clip.numFrames)   Native rate: 24.00396 (as mcraw4vulkan encodes it)")
        lines.append("")
        lines.append("HOW TO TEST  (about 10 minutes; nothing here writes to your media)")
        lines.append("")
        lines.append("1. Open Resolve, make a new empty project at \(Int(rate)) fps.")
        lines.append("")
        lines.append("2. Drag this folder into the Media Pool:")
        lines.append("     \(sequence.path)")
        lines.append("   It should appear as ONE clip. Write down exactly what Resolve calls it,")
        lines.append("   and what frame rate it shows in the metadata (Clip Attributes).")
        lines.append("")
        lines.append("3. Select that clip, right-click → Link Proxy Media, and choose ONE candidate")
        lines.append("   folder at a time, in this order (stop at the first that links):")
        for item in report {
            lines.append("     \(item.0)")
            lines.append("       folder: candidates/\(item.1.deletingLastPathComponent().lastPathComponent)")
            lines.append("       file  : \(item.1.lastPathComponent)   (\(item.2))")
        }
        if !hasConform {
            lines.append("   (the \(Int(rate)) fps candidates are missing: ffmpeg was unavailable)")
        }
        lines.append("")
        lines.append("   A linked proxy shows a small proxy badge on the thumbnail, and the Proxy")
        lines.append("   column in List view shows a resolution instead of 'None'.")
        lines.append("")
        lines.append("4. If one links: play the clip and check the proxy is what you see — scrub to")
        lines.append("   the last frame, and confirm the audio plays.")
        lines.append("")
        lines.append("5. Separate test, no linking at all: import this folder instead")
        lines.append("     \(beside.path)")
        lines.append("   It has a Proxy/ subfolder beside the frames, the way Blackmagic's own")
        lines.append("   generator lays itself out. Does Resolve pick the proxy up by itself?")
        lines.append("")
        let rotated = report.filter { $0.0.hasPrefix("06") || $0.0.hasPrefix("07") }
        if !rotated.isEmpty {
            lines.append("")
            lines.append("ORIENTATION TEST (this clip is rotated in MCVault)")
            lines.append("")
            lines.append("  Clip Attributes rotation fixes the DNG sequence but not a linked proxy,")
            lines.append("  which is the bug this package was cut to settle. So:")
            lines.append("")
            lines.append("  A. Set Clip Attributes → Rotation on the clip (as you already do).")
            lines.append("  B. Link the BAKED candidate and toggle proxy on. Is it upright?")
            for item in rotated where item.0.hasPrefix("06") {
                lines.append("       \(item.1.deletingLastPathComponent().lastPathComponent)/\(item.1.lastPathComponent)")
            }
            lines.append("  C. Unlink, then link the METADATA candidate and toggle proxy again.")
            for item in rotated where item.0.hasPrefix("07") {
                lines.append("       \(item.1.deletingLastPathComponent().lastPathComponent)/\(item.1.lastPathComponent)")
            }
            lines.append("     If that one is upright too, generation costs 0.2 s instead of 3.5 s.")
            lines.append("")
        }
        lines.append("WHAT TO TELL ME")
        lines.append("")
        lines.append("  a) What is the clip called in the Media Pool?")
        lines.append("  b) What frame rate does Resolve show for it?")
        lines.append("  c) Which candidate number linked, if any? What did the refusal say, if none?")
        lines.append("  d) Did the Proxy/ beside the sequence link by itself in step 5?")
        lines.append("  e) Did it play, and did the last frame and the audio look right?")
        lines.append("")
        lines.append("Every folder above is isolated on purpose: one hypothesis each, so an answer")
        lines.append("means something. Once we know which one wins, the rest of the design gets simpler.")
        try? lines.joined(separator: "\n").write(to: root.appendingPathComponent("README.txt"),
                                                 atomically: true, encoding: .utf8)
    }

    private static func writeManifest(_ root: URL, clip: Clip, stem: String, proxy: URL,
                                      rate: Double, report: [(String, URL, String)]) {
        let body: [String: Any] = [
            "clip_id": clip.id,
            "clip_path": clip.path,
            "fingerprint": clip.fingerprint,
            "frames": clip.numFrames,
            "source_proxy": proxy.path,
            "conform_rate": rate,
            "candidates": report.map { ["test": $0.0, "file": $0.1.path, "note": $0.2] },
            "created": ISO8601DateFormatter().string(from: Date()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: root.appendingPathComponent("manifest.json"))
        }
    }
}
