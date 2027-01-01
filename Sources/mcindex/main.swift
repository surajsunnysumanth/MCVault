import Foundation
import MCRAWCore

// mcindex — prototype indexer for the MCVault catalogue.
//
//   mcindex scan <dir> [<dir> ...]     index every .mcraw under the given roots
//   mcindex list [--limit N] [--where SQL] [--order SQL]
//   mcindex stats
//   mcindex frames <clipId>
//   mcindex thumbs <cacheDir>          poster frame per clip (needs the C++ decoder built)

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    print("""
    usage: mcindex <scan|list|stats|frames|thumbs> [args]

      scan   <dir>... [--db path]     index .mcraw files under each directory
      stock-index <file|day folder>... [--device NAME] [--owner PKG]   catalogue copied stock-camera stills/movies as STOCK
      list   [--db path] [--limit N] [--where "iso > 800"] [--order "shot_at DESC"]
      stats  [--db path]
      frames <clipId> [--db path]
      thumbs <cacheDir> [--db path]   render a poster JPEG per clip
      lookcheck <clip|id> <frame> <still>  measure playback colour against a reference still
      grade  <clip|id> [--frame N] [--exposure EV] [--temperature K] ... [--compare]  one graded frame (grade --help)
      move   <folder> <clipId>... [--journal f] [--volume-roots a:b]  move clips, keeping annotations
      copy   <folder> <clipId>... [--journal f] [--volume-roots a:b]  verified copy, indexed, annotations follow
      probe  <clipId>... | --candidates   ask the engine whether its decode of a clip is faithful
      delete <clipId>... --permanent --confirm DELETE  irreversibly remove explicit files
      undo-move [--journal f]         reverse the last move or copy batch
      import <folder> <file.mcraw>... verified copy into a folder, then index
      cache [clear --posters|--dumps|--all] [set <folder>] [reset]   poster/dump cache control
      proxy stage <clipId> | group <clipId>... [--rate 24]          stage a Resolve proxy test package
    """)
    exit(2)
}

func arg(_ name: String, default def: String? = nil) -> String? {
    if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
    return def
}

/// `--look-output g24|709a|asis` → how a user look's output is encoded; nil keeps the default (2.4).
func lookOutput(_ value: String?) -> DisplayEncoding? {
    switch value?.lowercased() {
    case "g24", "2.4", "rec709g24": return .rec709Gamma24
    case "709a", "rec709a": return .rec709A
    case "asis", "as-is": return .asIs
    default: return nil
    }
}

// `VaultPaths.catalogue` honours MCVAULT_HOME, which is how a demo or a second install gets its own
// catalogue; this used to hardcode ~/.mcvault and quietly scan into the real one.
let dbURL = URL(fileURLWithPath: arg("--db") ?? VaultPaths.catalogue.path)
let catalog = try Catalog(url: dbURL)

/// The phone folders a command reads: `--source` when given, else every MotionCam folder that holds anything
/// (the app's discovery), else the default so an empty phone still names a real path in its message.
func phoneRoots(serial: String) -> [String] {
    if let explicit = arg("--source") { return [explicit] }
    let found = AndroidOffload.discoverSources(serial: serial)
    return found.isEmpty ? [AndroidOffload.defaultSource] : found
}

func fmtBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

func fmtDur(_ s: Double?) -> String {
    guard let s else { return "—" }
    return String(format: "%.1fs", s)
}

switch cmd {
case "delete":
    // Explicit IDs only. There is no implicit whole-library deletion and no default confirmation.
    let tokens = Array(args.dropFirst().prefix { !$0.hasPrefix("--") })
    let ids = tokens.compactMap(Int64.init)
    guard args.contains("--permanent"), arg("--confirm") == "DELETE",
          !ids.isEmpty, ids.count == tokens.count else {
        print("usage: mcindex delete <clipId>... --permanent --confirm DELETE [--db path]")
        exit(2)
    }
    let wanted = Set(ids)
    let clips = try catalog.find(limit: 1_000_000).filter { wanted.contains($0.id) }
    guard Set(clips.map(\.id)) == wanted else {
        print("Unknown clip ID; nothing deleted."); exit(2)
    }
    let results = FileOps.deletePermanently(clips.map { URL(fileURLWithPath: $0.path) })
    var failed = false
    for (clip, result) in zip(clips, results) {
        if result.ok {
            try catalog.forget(clipId: clip.id)
            print("deleted \(clip.id) · \(result.bytes) bytes · \(clip.path)")
        } else {
            failed = true
            print("failed \(clip.id): \(result.error ?? "unknown error")")
        }
    }
    exit(failed ? 1 : 0)

case "volumes":
    // Which indexed volumes are attached right now — the same question the sidebar answers.
    do {
        let rows = try catalog.find(order: "shot_at DESC", limit: 20_000)
        var counts: [String: Int] = [:]
        for c in rows { counts[c.volume, default: 0] += 1 }
        let mounted = VolumeCatalog.mountedNames()
        for (name, n) in counts.sorted(by: { $0.key < $1.key }) {
            let state = mounted.contains(name) ? "online" : "OFFLINE"
            print("\(name.padding(toLength: 20, withPad: " ", startingAt: 0)) \(String(n).padding(toLength: 5, withPad: " ", startingAt: 0)) \(state)")
        }
        exit(0)
    } catch { print("\(error)"); exit(1) }

case "mlvmount":
    /* Mount MLV clips as DNG sequences — the same job the app's action does, without a window. */
    if args.contains("--status") {
        let all = MLVMounts.list()
        if all.isEmpty { print("nothing mounted") }
        for m in all { print("\(m.displayName)  \(m.root)  \(m.stems.count) clip(s)") }
        exit(0)
    }
    if args.contains("--unmount") {
        var bad = false
        for m in MLVMounts.list() {
            let r = MLVMounts.unmount(m)
            print(r.message)
            if !r.unmounted { bad = true }
        }
        exit(bad ? 1 : 0)
    }
    let ids = args.dropFirst().compactMap { Int64($0) }
    guard !ids.isEmpty else { print("usage: mcindex mlvmount <clipId>... | --status | --unmount"); exit(2) }
    let all = try catalog.find(limit: 100_000)
    let clips = ids.compactMap { id in all.first(where: { $0.id == id }).map { (path: $0.path, volume: $0.volume) } }
    guard !clips.isEmpty else { print("no such clips"); exit(1) }
    do {
        for m in try MLVMounts.mount(clips: clips) {
            print("\(m.displayName) → \(m.root)  (\(m.stems.count) clip(s))")
        }
    } catch { print("\(error.localizedDescription)"); exit(1) }
    exit(0)

case "resolve":
    /* The same handoff the app's Send to Resolve button performs. --check is read-only. */
    if args.contains("--check") {
        do {
            print("Resolve \(try ResolveSend.check()) — scripting live")
            exit(0)
        } catch { print("\(error.localizedDescription)"); exit(1) }
    }
    if args.contains("--wake") {
        do {
            let r = try ResolveSend.wake()
            print("\(r.project ?? "Resolve"): \(r.woken ?? 0) woken, \(r.awake ?? 0) already fine")
            for f in r.failures ?? [] { print("\(f.name ?? "?"): \(f.error ?? "no picture")") }
            exit(0)
        } catch { print("\(error.localizedDescription)"); exit(1) }
    }
    let ids = args.dropFirst().compactMap { Int64($0) }
    guard !ids.isEmpty else { print("usage: mcindex resolve <clipId>... [--new|--plan] [--ofx [--fusion] [--develop] [--davinci]] | --check | --wake"); exit(2) }
    let all = try catalog.find(limit: 100_000)
    let clips = ids.compactMap { id in all.first(where: { $0.id == id }) }
    guard !clips.isEmpty else { print("resolve: no matching clips"); exit(1) }
    do {
        let mounted = MLVMounts.list()
        let mlv = clips.filter { $0.kind == .mlv }
        let missing = mlv.filter { clip in
            let folder = (clip.path as NSString).deletingLastPathComponent
            let stem = ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension
            return !mounted.contains {
                $0.folder == folder && $0.stems.contains { $0.caseInsensitiveCompare(stem) == .orderedSame }
            }
        }
        if !missing.isEmpty {
            _ = try MLVMounts.mount(clips: missing.map { (path: $0.path, volume: $0.volume) })
        }
        // --ofx: RAW clips with a MotionCam link or MOV beside them go with MCRAW OFX, not as DNG sequences.
        let movies = args.contains("--ofx") ? MotionCamMovie.companions(ofRaw: clips.filter { $0.kind == .mcraw }.map(\.path)) : [:]
        let ofx = Dictionary(clips.compactMap { c in movies[c.path].map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let points = MountRegistry.liveMountPoints().map(\.lastPathComponent)
        let rawMissing = clips.filter { $0.kind == .mcraw && ofx[$0.id] == nil }.filter { clip in
            let stem = ((clip.path as NSString).lastPathComponent as NSString).deletingPathExtension
            return !points.contains { $0.hasPrefix(stem + "__") }
        }
        if !rawMissing.isEmpty {
            _ = MountRegistry.mountAll(clipIDs: rawMissing.map { (id: $0.id, path: $0.path) })
        }
        var rotations: [Int64: Int] = [:]
        for clip in clips { rotations[clip.id] = catalog.playbackRotation(for: clip) }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let useCurrent = !args.contains("--new")
        // In and out points always go along; --develop adds each clip's Develop settings.
        let marks = try catalog.clipMarks()
        var parts: [Int64: ClosedRange<Int>] = [:], develop: [Int64: ResolveSend.Develop] = [:]
        let output: ResolveSend.Output? = args.contains("--davinci") ? .davinciIntermediate : nil
        for clip in clips {
            parts[clip.id] = marks[clip.marksKey]?.range(of: clip.numFrames)
            if args.contains("--develop"), ofx[clip.id] != nil, let grade = try catalog.grade(fingerprint: clip.gradeKey) {
                develop[clip.id] = ResolveSend.Develop(grade, asShot: CameraColour.load(url: URL(fileURLWithPath: clip.path))?.asShot)
            }
        }
        let manifest = try ResolveSend.manifest(
            for: clips,
            project: "MCVault \(stamp)",
            timeline: useCurrent ? "MCVault Selects \(stamp)" : "MCVault Selects",
            bin: "MCVault Send \(stamp)",
            useCurrentProject: useCurrent,
            rotations: rotations,
            ofx: ofx,
            ofxPage: args.contains("--fusion") ? .fusion : .color,
            parts: parts, develop: develop, output: output)
        if args.contains("--plan") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(manifest), as: UTF8.self))
            exit(0)
        }
        let outcome = try ResolveSend.send(manifest)
        print("sent \(outcome.items?.count ?? clips.count) clip(s) to \(outcome.project ?? "Resolve")")
        for f in outcome.failures ?? [] { print("\(f.name ?? "?"): \(f.error ?? "failed")") }
        for lost in outcome.reviewFailures ?? [] {
            print("\(lost.name ?? "?"): Resolve did not take \(lost.error ?? "some review details")")
        }
    } catch { print("\(error.localizedDescription)"); exit(1) }
    exit(0)

case "trim":
    // Part of a .mcraw as a new .mcraw. The recording is only read, and an existing file is never replaced.
    guard args.count == 4, let dash = args[3].split(separator: "-").compactMap({ Int($0) }) as [Int]?, dash.count == 2, dash[0] <= dash[1] else {
        print("usage: mcindex trim <in.mcraw> <out.mcraw> A-B"); exit(2)
    }
    do {
        let r = try MCRAWTrim.trim(URL(fileURLWithPath: args[1]), to: URL(fileURLWithPath: args[2]), frames: dash[0] ... dash[1])
        print("\(r.frames) frames, \(r.originalBytes) -> \(r.bytes) bytes")
        exit(0)
    } catch { print("\(error.localizedDescription)"); exit(1) }

case "posters":
    // posters [<clipId>...] [--limit N] [--width 960] — render posters, skipping the ones already there
    var skipNext = false
    var wanted: [Int64] = []
    for a in args.dropFirst() {
        if a == "--limit" || a == "--width" { skipNext = true; continue }
        if skipNext { skipNext = false; continue }
        if let id = Int64(a) { wanted.append(id) }
    }
    let limit = arg("--limit").flatMap(Int.init) ?? 200
    let maxWidth = arg("--width").flatMap(Int.init) ?? 960
    let dir = arg("--thumbs").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
        ?? VaultPaths.posters
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    do {
        var rows = try catalog.find(order: "shot_at DESC", limit: 20_000)
        if !wanted.isEmpty { rows = rows.filter { wanted.contains($0.id) } }
        var made = 0, skipped = 0, failed = 0, offline = 0
        for c in rows {
            if made >= limit { break }
            guard c.present else { continue }
            // A clip on an unmounted volume is not a failure — the poster can be made when the disk is back.
            guard FileManager.default.fileExists(atPath: c.path) else { offline += 1; continue }
            let target = PosterStore.posterURL(clipId: c.id, thumbsDir: dir)
            if FileManager.default.fileExists(atPath: target.path) { skipped += 1; continue }
            let request = PosterGenerator.Request(clip: c, rotation: catalog.playbackRotation(for: c))
            switch PosterGenerator.render(request, to: target, maxWidth: maxWidth) {
            case .written:
                made += 1
                print("  ok   \(c.id) \((c.path as NSString).lastPathComponent)")
            case .failed(let why):
                failed += 1
                print("  fail \(c.id) \(why)")
            }
        }
        var line = "rendered \(made), already had one \(skipped)"
        if offline > 0 { line += ", \(offline) on an unmounted volume" }
        line += ", failed \(failed) → \(dir.path)"
        print(line)
        exit(failed == 0 ? 0 : 1)
    } catch { print("\(error)"); exit(1) }

case "cache":
    // cache | cache clear [--posters|--dumps|--all] | cache set <folder> | cache reset
    let sub = args.dropFirst().first ?? "info"
    switch sub {
    case "clear":
        let posters = args.contains("--posters") || args.contains("--all")
        let dumps = args.contains("--dumps") || args.contains("--all")
        if !posters && !dumps {
            print("cache clear needs --posters, --dumps or --all"); exit(2)
        }
        var removed = 0
        if posters { removed += CacheStore.clearPosters() }
        if dumps { removed += CacheStore.clearDumps() }
        let after = CacheStore.report()
        print("removed \(removed) file(s); cache is now \(fmtBytes(after.totalBytes))")
        exit(0)
    case "set":
        guard let dest = args.dropFirst().dropFirst().first else {
            print("cache set <folder>"); exit(2)
        }
        let url = URL(fileURLWithPath: NSString(string: dest).expandingTildeInPath)
        do {
            let moved = try CacheStore.relocate(to: url)
            print("cache moved to \(VaultPaths.cacheRoot.path) (\(moved) poster(s) carried over)")
        } catch { print("\(error)"); exit(1) }
        exit(0)
    case "reset":
        do {
            try CacheStore.relocateToDefault()
            print("cache back at \(VaultPaths.cacheRoot.path)")
        } catch { print("\(error)"); exit(1) }
        exit(0)
    default:
        let r = CacheStore.report()
        print("cache root   \(r.root.path)\(VaultPaths.isCacheRelocated ? "  (relocated)" : "")")
        print("posters      \(r.posterCount) file(s), \(fmtBytes(r.posterBytes))")
        print("frame dumps  \(r.dumpCount) file(s), \(fmtBytes(r.dumpBytes))")
        print("total        \(fmtBytes(r.totalBytes))")
        print("kept: catalogue, luts, moves.json, offloads/")
        exit(0)
    }

case "devices":
    do {
        let list = try AndroidOffload.devices()
        if list.isEmpty { print("no devices attached — connect by USB and accept the debugging prompt") }
        for d in list {
            print("\(d.serial)\t\(d.state)\t\(d.model ?? "unknown model")")
        }
    } catch { print("\(error)"); exit(1) }
    exit(0)

case "offload":
    // offload <destination> [--mode copy|offload] [--source S] [--serial X] [--dry-run] [--verify]
    //                       [--no-hash] [--receipts DIR] [--index]
    // --delete is the old spelling of --mode offload. Offload verifies md5 on both sides unless --no-hash,
    // which exists here only; the app has no way to turn it off.
    let usage = "offload <destination folder> [--mode copy|offload] [--source \(AndroidOffload.defaultSource)] [--serial X] [--dry-run] [--verify] [--no-hash] [--receipts DIR] [--index]"
    let valued: Set<String> = ["--mode", "--source", "--serial", "--receipts", "--db"]
    var positional: [String] = []
    do {
        var i = 1
        while i < args.count {
            if valued.contains(args[i]) { i += 2; continue }
            if !args[i].hasPrefix("--") { positional.append(args[i]) }
            i += 1
        }
    }
    guard let destArg = positional.first else { print(usage); exit(2) }
    let modeArg = arg("--mode") ?? (args.contains("--delete") ? "offload" : "copy")
    guard let mode = AndroidOffload.Mode(rawValue: modeArg) else { print(usage); exit(2) }
    let dest = URL(fileURLWithPath: NSString(string: destArg).expandingTildeInPath)
    let dryRun = args.contains("--dry-run")
    let verify = mode == .offload ? !args.contains("--no-hash") : args.contains("--verify")
    let receiptsDir = arg("--receipts").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
        ?? ReceiptStore.directory
    do {
        let devices = try AndroidOffload.devices()
        // Resolve the serial up front: receipts are keyed on it, and naming it on every adb call means
        // a second phone plugged in mid-batch cannot become the target.
        guard let device = devices.first(where: { $0.isUsable && (arg("--serial") == nil || $0.serial == arg("--serial")) }) else {
            print(arg("--serial").map { "device \($0) is not in 'device' state" } ?? "no Android device in 'device' state")
            exit(1)
        }
        let serial = device.serial
        // `--source` names one folder. Without it, every MotionCam folder the phone has is read — the
        // same discovery the app makes — and each file is filed relative to its own folder.
        let roots = phoneRoots(serial: serial)
        let listing = AndroidOffload.list(roots: roots, serial: serial)
        for (root, why) in listing.failures.sorted(by: { $0.key < $1.key }) { print("could not read \(root): \(why)") }
        let files = listing.files
        guard !files.isEmpty else { throw AndroidOffload.Failure.nothingFound(roots.joined(separator: ", ")) }
        let source = AndroidOffload.batchSource(files, roots: roots, fallback: roots[0])
        let used = AndroidOffload.roots(of: files, in: roots)
        let bytes = files.reduce(Int64(0)) { $0 + $1.size }
        print("\(files.count) file(s), \(fmtBytes(bytes)) from \(used.isEmpty ? source : used.joined(separator: " + "))")
        if dryRun {
            for f in files.prefix(20) { print("  \(fmtBytes(f.size))\t\(f.path)") }
            if files.count > 20 { print("  … \(files.count - 20) more") }
            print("dry run — nothing copied")
            exit(0)
        }
        do { try AndroidOffload.checkSpace(files, source: source, sourceRoots: roots, destination: dest, mode: mode) }
        catch { print("refusing to start: \(error)"); exit(1) }

        print("mode: \(mode.rawValue)\(verify ? " (md5 verified on both sides)" : "")")
        let writer = ReceiptWriter(OffloadReceipt(serial: serial, model: device.model, source: source,
                                                  sources: used.count > 1 ? used : nil,
                                                  destination: dest.path, mode: mode, hashVerified: verify),
                                   directory: receiptsDir)
        var last = 0
        let report = AndroidOffload.transfer(files, source: source, sourceRoots: roots, to: dest, serial: serial, mode: mode,
                                             verifyHash: verify, receipt: writer) { done, total, moved in
            if done == total || done - last >= 10 {
                last = done
                FileHandle.standardError.write("  [\(done)/\(total)] \(fmtBytes(moved))\r".data(using: .utf8)!)
            }
        }
        print("")
        print("copied \(report.copied), skipped \(report.skipped), failed \(report.failed), \(fmtBytes(report.bytes))")
        if report.deleted > 0 { print("removed \(report.deleted) file(s) from the phone after verification") }
        let kept = report.results.filter { !$0.phoneDeleted }.count
        if mode == .offload, kept > 0 { print("kept \(kept) file(s) on the phone") }
        for m in report.messages.prefix(10) { print("  \(m)") }
        if let url = report.receiptURL { print("receipt: \(url.path)") }
        else if let e = writer.lastError { print("receipt NOT written: \(e)") }
        if args.contains("--index") {
            let r = Scanner.scan(roots: [dest], catalog: catalog) { _ in }
            print("indexed \(r.ok) clip(s) from \(dest.path)")
        }
        exit(report.failed == 0 ? 0 : 1)
    } catch { print("offload failed: \(error)"); exit(1) }

case "receipts":
    // receipts [--serial X] [--receipts DIR]
    let dir = arg("--receipts").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
        ?? ReceiptStore.directory
    let all = ReceiptStore.load(from: dir).filter { arg("--serial") == nil || $0.receipt.serial == arg("--serial") }
    print("\(all.count) receipt(s) in \(dir.path)")
    for (url, r) in all {
        print("\(url.lastPathComponent)\t\(r.mode.rawValue)\t\(r.model ?? r.serial)\tcopied \(r.copied), skipped \(r.skipped), failed \(r.failed), deleted \(r.deleted)\t\(fmtBytes(r.bytes))")
    }
    exit(0)

case "phone":
    // phone ls [<dir>] | phone df | phone new   — [--serial X] [--source S] [--receipts DIR]
    let sub = args.count > 1 ? args[1] : "ls"
    do {
        let devices = try AndroidOffload.devices()
        guard let device = devices.first(where: { $0.isUsable && (arg("--serial") == nil || $0.serial == arg("--serial")) }) else {
            print("no Android device in 'device' state"); exit(1)
        }
        // Discovery costs a call per candidate folder, so it only runs for the commands that need it.
        var discovered: [String]?
        func roots() -> [String] {
            if let discovered { return discovered }
            let found = phoneRoots(serial: device.serial)
            discovered = found
            return found
        }
        switch sub {
        case "ls":
            let dir = args.count > 2 && !args[2].hasPrefix("--") ? args[2] : roots()[0]
            let entries = try AndroidOffload.listFolder(dir, serial: device.serial)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
            for e in entries.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                if e.isDirectory { print("D\t-\t-\t\(e.name)") }
                else { print("F\t\(e.size)\t\(f.string(from: e.date))\t\(e.name)") }
            }
            print("\(entries.filter(\.isDirectory).count) folder(s), \(entries.filter(\.isClip).count) clip(s) in \(dir)")
        case "df":
            let s = try AndroidOffload.storage(serial: device.serial)
            print("\(device.model ?? device.serial): \(fmtBytes(s.free)) free of \(fmtBytes(s.total))")
        case "new":
            let dir = arg("--receipts").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
                ?? ReceiptStore.directory
            let receipt = ReceiptStore.newest(for: device.serial, in: ReceiptStore.load(from: dir).map(\.receipt))
            let files = AndroidOffload.list(roots: roots(), serial: device.serial).files
            if let n = AndroidOffload.newSince(files, receipt: receipt) {
                let f = DateFormatter(); f.dateFormat = "d MMM"
                print("\(n.count) new clip\(n.count == 1 ? "" : "s") since \(f.string(from: n.since))")
                for p in n.paths.sorted() { print("  \(p)") }
            } else {
                print("no receipt for \(device.serial) yet — \(files.count) clip(s) on the phone")
            }
        case "sources":
            // Every MotionCam folder this phone has, with what each holds: the roots the app lists together.
            let all = roots()
            let listing = AndroidOffload.list(roots: all, serial: device.serial)
            for root in all {
                let mine = listing.files.filter { AndroidOffload.sourceRoot(for: $0.path, in: all) == root }
                let note = listing.failures[root].map { "\tunreadable: \($0)" } ?? ""
                print("\(AndroidOffload.sourceLabel(root))\t\(mine.count)\t\(fmtBytes(mine.reduce(0) { $0 + $1.size }))\t\(root)\(note)")
            }
            print("\(all.count) source(s), \(listing.files.count) clip(s)")
        default:
            print("phone <ls [dir]|sources|df|new> [--serial X] [--source S] [--receipts DIR]"); exit(2)
        }
    } catch { print("phone: \(error)"); exit(1) }
    exit(0)

case "install-tool":
    // What Install in Settings does, for a check without the window.
    guard let tool = args.dropFirst().first.flatMap(Toolkit.init(rawValue:)) else { print("usage: mcindex install-tool ffmpeg|adb|FUSE-T"); exit(64) }
    do { if let pkg = try tool.install(progress: { _ in }) { print("open \(pkg.path) to install \(tool.rawValue)"); exit(0) }; print("installed \(tool.rawValue) \(tool.version) in \(Toolkit.folder.path)") } catch { print("\(error)"); exit(1) }

case "scan":
    let roots = args.dropFirst().filter { !$0.hasPrefix("--") && $0 != arg("--db") && $0 != arg("--thumbs") }
    guard !roots.isEmpty else { print("scan needs at least one directory"); exit(2) }
    let urls = roots.map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
    print("Scanning \(urls.map(\.path).joined(separator: ", "))")

    var lastPrint = Date.distantPast
    let r = Scanner.scan(roots: urls, catalog: catalog) { p in
        FileHandle.standardError.write("  [\(p.completed)/\(p.total)] \(p.current)\n".data(using: .utf8)!)
    }
    print("\nIndexed \(r.ok) clip(s) in \(String(format: "%.2f", r.seconds))s")
    for (path, err) in r.failed { print("  FAILED \(path): \(err)") }

case "stock-index":
    // Catalogue stock-camera files the phone page's stock source copied, as stock rows (never MotionCam/DirectLog):
    //   stock-index <file|day folder>... [--device NAME] [--owner PACKAGE] [--no-posters]
    // Only files the copy vouched for are accepted: listed in their day folder's `.mcvault-stock.json`
    // marker (or directly inside a legacy `Stock/<yyyyMMdd|Undated>/` folder). A day folder's other files —
    // MotionCam clips, or a photo dropped there by hand — are left alone. Re-running updates rows in place.
    let skip: Set<String> = [arg("--db"), arg("--device"), arg("--owner")].compactMap { $0 }.reduce(into: []) { $0.insert($1) }
    let inputs = args.dropFirst().filter { !$0.hasPrefix("--") && !skip.contains($0) }
    guard !inputs.isEmpty else {
        print("stock-index <file|day folder>... [--device NAME] [--owner PACKAGE] [--no-posters]"); exit(2)
    }
    var files: [URL] = []
    for input in inputs {
        let url = URL(fileURLWithPath: NSString(string: input).expandingTildeInPath)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                       options: [.skipsHiddenFiles])) ?? []
            files += inside.filter { StockCamera.mediaKind(forExtension: $0.pathExtension) != nil
                                     && StockCamera.isStockPath($0.path) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } else {
            files.append(url)
        }
    }
    let report = StockCamera.index(files.map { StockCamera.IndexEntry(url: $0, item: nil) }, into: catalog,
                                   device: arg("--device"), owner: arg("--owner"),
                                   renderPosters: !args.contains("--no-posters"))
    for row in report.indexed {
        guard let c = try catalog.clip(id: row.id) else { continue }
        let facts = c.kind == .still ? "\(c.width)×\(c.height) \(c.codec ?? "")"
            : "\(c.width)×\(c.height) \(c.fps.map { String(format: "%.2f fps", $0) } ?? "— fps") \(c.numFrames) fr \(fmtDur(c.durationS))"
        print("  \(row.isNew ? "new " : "kept") \(row.id) [\(c.origin.rawValue)/\(c.kind.rawValue)] \(facts) \((c.path as NSString).lastPathComponent)")
    }
    for f in report.failed { print("  FAILED \(f.path): \(f.reason)") }
    print("stock-index: \(report.indexed.count) indexed (\(report.indexed.filter(\.isNew).count) new), "
          + "\(report.posters) poster(s), \(report.failed.count) failed")
    if !report.failed.isEmpty { exit(1) }

case "probe":
    // Ask the decoder engine what it makes of a clip: a short read is invisible until someone measures it.
    //   probe <clipId>... [--db path]      probe the clips named
    //   probe --candidates                 probe every clip whose height leaves a partial row group
    let engine = Engine.resolve()?.executable.path ?? MountRegistry.engine
    let positional = Array(args.dropFirst()).filter { !$0.hasPrefix("--") }
    var ids = positional.compactMap { Int64($0) }
    if args.contains("--candidates") || ids.isEmpty {
        // Asked explicitly, so re-measure even the clips that already have a note; the app's own run skips
        // those, which is what makes an automatic pass cheap.
        let checked = args.contains("--all") ? [] : Set((try catalog.decodeNotes()).keys)
        ids = try catalog.clipsToProbe(checked: checked).map(\.id)
    }
    var flagged = 0
    for (i, id) in ids.enumerated() {
        guard let clip = try? catalog.clip(id: id) else { continue }
        let note = DecodeProbe.note(for: clip.path, engine: engine)
        try catalog.setDecodeNote(note, clipId: id)
        if let note {
            flagged += 1
            print("  [\(i + 1)/\(ids.count)] \(clip.path.split(separator: "/").last ?? "") — \(note.summary)")
            print("        \(note.detail)")
        }
    }
    print("probed \(ids.count), flagged \(flagged)")

case "missing":
    // Reconcile the catalogue against the disks, or drop what a disk no longer has.
    if let i = args.firstIndex(of: "--remove"), i + 1 < args.count {
        let n = try catalog.removeMissing(volume: args[i + 1])
        print("removed \(n) row\(n == 1 ? "" : "s") marked missing on \(args[i + 1])")
    } else {
        let r = try catalog.markMissing()
        print("marked \(r.marked) missing, restored \(r.restored)")
        for (v, n) in try catalog.missingCounts().sorted(by: { $0.key < $1.key }) {
            print("  \(v): \(n)")
        }
    }

case "stats":
    let s = catalog.summary()
    let dfmt = DateFormatter(); dfmt.dateStyle = .medium; dfmt.timeStyle = .short
    print("""
    MCVault catalogue: \(dbURL.path)

    clips          \(s.clips)
    frames         \(s.frames)
    total size     \(fmtBytes(s.totalBytes))
    """)
    if let e = s.earliest, let l = s.latest { print("capture range  \(dfmt.string(from: e))  →  \(dfmt.string(from: l))") }
    for (title, rows) in [("volume", s.byVolume), ("device", s.byDevice), ("resolution", s.byResolution), ("cfa", s.byCFA)] where !rows.isEmpty {
        print("\n\(title):")
        for (k, v) in rows { print("  \(k.padding(toLength: max(14, k.count + 2), withPad: " ", startingAt: 0))\(v)") }
    }
    if !s.byLens.isEmpty {
        print("\nlens:")
        for (k, v) in s.byLens { print("  \(String(format: "%.1fmm", k).padding(toLength: 16, withPad: " ", startingAt: 0))\(v)") }
    }

case "list":
    let limit = Int(arg("--limit") ?? "25") ?? 25
    let whereSQL = arg("--where") ?? ""
    let order = arg("--order") ?? "shot_at DESC"
    let clips = try catalog.find(where: whereSQL, order: order, limit: limit)
    print("\(clips.count) clip(s)\(whereSQL.isEmpty ? "" : " where \(whereSQL)")\n")
    let dfmt = DateFormatter(); dfmt.dateFormat = "yyyy-MM-dd HH:mm"
    print("shot            iso   lens   res         dur    frames  binned  device        file")
    for c in clips {
        let shot = c.shotAt.map { dfmt.string(from: Date(timeIntervalSince1970: $0)) } ?? "—"
        let iso = c.iso.map(String.init) ?? "—"
        let lens = c.lensMM.map { String(format: "%.0fmm", $0) } ?? "—"
        let res = "\(c.width)×\(c.height)"
        let binned = c.isBinned.map { $0 ? "yes" : "no" } ?? "—"
        let dev = c.deviceModel ?? "—"
        print(String(format: "%-15@ %-5@ %-6@ %-11@ %-6@ %-7d %-7@ %-13@ %@",
                     shot as NSString, iso as NSString, lens as NSString, res as NSString,
                     fmtDur(c.durationS) as NSString, c.numFrames, binned as NSString,
                     dev as NSString,
                     (c.path as NSString).lastPathComponent))
    }

case "frames":
    guard args.count > 1, let id = Int64(args[1]) else { print("frames <clipId>"); exit(2) }
    let tr = try catalog.frameTrace(clipId: id)
    print("\(tr.count) frames")
    guard let first = tr.first else { break }
    var prev = first.ts
    for (i, f) in tr.enumerated() {
        let delta = i == 0 ? 0 : Double(f.ts - prev) / 1e6
        prev = f.ts
        if i < 5 || i >= tr.count - 3 {
            print(String(format: "  #%04d  t=%12.3fs  Δ=%6.2fms", i, Double(f.ts - first.ts) / 1e9, delta))
        } else if i == 5 {
            print("  …")
        }
    }

case "dups":
    let groups = try catalog.duplicates()
    if groups.isEmpty { print("No duplicate recordings."); break }
    var reclaim: Int64 = 0
    print("\(groups.count) duplicate group(s)\n")
    for g in groups {
        let wasted = g.bytes - (g.bytes / Int64(g.paths.count))
        reclaim += wasted
        print("  \(g.paths.count) copies · \(fmtBytes(g.bytes)) total · fingerprint \(g.fingerprint)")
        for p in g.paths { print("      \(p)") }
    }
    print("\nReclaimable by keeping one copy each: \(fmtBytes(reclaim))")

case "engine":
    //   engine [status|install|update] — the decoder engine, installed into the app's own data folder
    let verb = args.count > 1 ? args[1] : "status"
    let installed = Engine.resolve()
    let latest: Engine.Release?
    do { latest = try Engine.latestRelease() } catch { latest = nil }
    switch verb {
    case "install", "update":
        guard let latest else { print("could not reach GitHub to find a release"); exit(1) }
        if verb == "update", let have = installed?.version, !Engine.isNewer(latest.version, than: have) {
            print("engine \(have) is up to date (latest \(latest.version))"); exit(0)
        }
        do {
            let exe = try Engine.install(latest) { fraction, status in
                print(String(format: "  %.0f%%  %@", fraction * 100, status))
            }
            Engine.prune(keeping: latest.version)
            print("installed \(latest.version) → \(exe.path)")
        } catch {
            print("✗ \(error)"); exit(1)
        }
    default:
        if let installed {
            print("engine in use : \(installed.version ?? "unknown") (\(installed.source.rawValue))")
            print("              : \(installed.executable.path)")
        } else {
            print("engine in use : none")
        }
        print("managed copy  : \(Engine.installRoot().path)")
        if let latest {
            let behind = installed?.version.map { Engine.isNewer(latest.version, than: $0) } ?? true
            print("latest release: \(latest.version) \(behind ? "— newer, run `mcindex engine update`" : "— up to date")")
        } else {
            print("latest release: could not reach GitHub")
        }
    }
    exit(0)

case "engines":
    print("decode engines:\n")
    for e in Providers.all() {
        print("  \(e.name)  \(e.isAvailable ? "" : "(not installed)")")
        if !e.isAvailable { print("      —"); continue }
        for sink in [DecodeSink.interactiveDisplay, .virtualMount] where e.supportedSinks.contains(sink) {
            let label = sink == .interactiveDisplay ? "display" : "mount  "
            let r = e.readiness(for: sink)
            print("      \(label)  \(r.ready ? "ready" : "not ready")" +
                  (r.reason.map { " — \($0)" } ?? ""))
        }
    }
    if let r = Engine.resolve() {
        print("\nengine in use: \(r.executable.path)")
        print("  version \(r.version ?? "unknown") · source \(r.source.rawValue)")
    } else {
        print("\nengine in use: none — install one with `mcindex engine install`")
    }
    let v = MCRAW4Vulkan.installedMacFuseVersion() ?? "none"
    print("\nmacFUSE installed: \(v) · mcraw4vulkan requires exactly \(MCRAW4Vulkan.requiredMacFuse)")
    print("built-in: in-process Apache CPU codec (always available) — batch posters, inspection, export")

case "play":
    guard args.count > 1 else { print("\(cmd) <clipId|path>"); exit(2) }
    let target = args[1]
    let path: String
    if let id = Int64(target), let c = try catalog.find(where: "id = \(id)", limit: 1).first {
        path = c.path
    } else {
        path = NSString(string: target).expandingTildeInPath
    }
    guard FileManager.default.fileExists(atPath: path) else { print("no such file: \(path)"); exit(2) }
    let clip = URL(fileURLWithPath: path)
    let sink: DecodeSink = cmd == "play" ? .interactiveDisplay : .virtualMount

    if cmd == "play" {
        guard let provider = Providers.best(for: sink) else {
            print("no engine available for display"); exit(2)
        }
        do {
            try provider.openInteractive(clip: clip)
            print("opened \(clip.lastPathComponent) in \(provider.name)")
        } catch {
            print("failed: \(error)"); exit(1)
        }
        break
    }

    // Mount: try every candidate in contract order, reporting why each one declined,
    // so the answer is an explanation rather than a bare failure.
    let candidates = Providers.ordered(for: sink)
    guard !candidates.isEmpty else {
        print("no mount engine installed. mcraw4vulkan (with macFUSE \(MCRAW4Vulkan.requiredMacFuse)) or MotionCam Tools.")
        exit(2)
    }
    var tried = 0
    for provider in candidates {
        let r = provider.readiness(for: sink)
        if !r.ready {
            print("· \(provider.name): \(r.reason ?? "not ready")")
            continue
        }
        tried += 1
        do {
            try provider.mount(clip: clip)
            if provider.name == "mcraw4vulkan" {
                let stem = clip.deletingPathExtension().lastPathComponent
                let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("mcraw4vulkan")
                if let dir = MCRAW4Vulkan.mountDirectory(root: root, stem: stem) {
                    let frames = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
                        .filter { $0.hasSuffix(".dng") }.count ?? 0
                    print("· \(provider.name): mounted \(frames) DNG frame(s) at \(dir.path)")
                } else {
                    print("· \(provider.name): mounted (directory not located)")
                }
            } else {
                print("· \(provider.name): handed off — it mounts inside its own session and cannot be queried")
            }
            exit(0)
        } catch {
            print("· \(provider.name): \(error)")
        }
    }
    if tried == 0 {
        print("\nNothing could mount this clip. Fastest fix: install macFUSE \(MCRAW4Vulkan.requiredMacFuse) from macfuse.github.io")
        print("and enable its File System Extension, or mount via MotionCam Tools by hand.")
    }
    exit(1)

case "proxy":
    // The real generator; `stage` and `group` remain the two throwaway experiments that settled the
    // rules it implements (docs/PROXY-FINDINGS.md).
    let sub = Array(args.dropFirst())
    if sub.first == "stage" || sub.first == "group" {
        try ProxyStage.run(sub, catalog: catalog)
    } else {
        try ProxyCommand.run(sub, catalog: catalog)
    }

case "doctor":
    // One command that answers "why can't this mount?" without re-deriving it by hand.
    func sh(_ cmd: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        let d = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
    func mark(_ ok: Bool) -> String { ok ? "✓" : "✗" }

    print("MCVault doctor\n")
    if LibraryMount.needsNothingInstalled {
        print("  ✓ DNG drive        mounts with macOS alone. The macFUSE lines are for the official engine only\n")
    }

    // 1 — engine binaries
    let v4v = MCRAW4Vulkan()
    print("  \(mark(v4v.isAvailable)) mcraw4vulkan   \(v4v.executable?.path ?? "not found")")
    let mct = MotionCamTools()
    print("  \(mark(mct.isAvailable)) MotionCam Tools \(mct.appURL?.path ?? "not found")")

    // 2 — macFUSE release (the mount gate is an exact version match)
    let mf = MCRAW4Vulkan.installedMacFuseVersion()
    let mfOK = mf == MCRAW4Vulkan.requiredMacFuse
    print("  \(mark(mfOK)) macFUSE          \(mf ?? "not installed") (mcraw4vulkan requires \(MCRAW4Vulkan.requiredMacFuse))")

    // 3 — is a FUSE transport actually available?
    // FSKit modules do NOT appear in `systemextensionsctl list`; pluginkit is the real registry,
    // and a leading "+" means the module is enabled for this user.
    let kext = sh("kextstat 2>/dev/null | grep -c -i fuse").trimmingCharacters(in: .whitespacesAndNewlines)
    let modules = sh("pluginkit -m -p com.apple.fskit.fsmodule 2>/dev/null | grep -i macfuse")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let enabledModule = modules.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("+") }
    let fuseT = sh("pkgutil --pkgs | grep -c fuse-t").trimmingCharacters(in: .whitespacesAndNewlines)

    if !modules.isEmpty {
        print("  \(mark(enabledModule)) macFUSE module   \(enabledModule ? "registered and enabled" : "registered but NOT enabled (pluginkit -e use -i io.macfuse.app.fsmodule.macfuse-local)")")
    } else {
        print("  \(mark((Int(kext) ?? 0) > 0)) macFUSE module   \((Int(kext) ?? 0) > 0 ? "kext loaded" : "no FS module registered")")
    }
    print("  \(mark((Int(fuseT) ?? 0) > 0)) fuse-t          \((Int(fuseT) ?? 0) > 0 ? "installed (userspace — used by MotionCam Tools)" : "not installed")")
    let macfuseActive = (Int(kext) ?? 0) > 0 || enabledModule

    // 4 — verdict
    print("")
    let sink = DecodeSink.virtualMount
    if let best = Providers.best(for: sink) {
        print("  verdict: mounts go to \(best.name)")
        if let r = best.readiness(for: sink).reason { print("           \(r)") }
    } else {
        print("  verdict: nothing can mount right now.")
        if !mfOK {
            print("           install macFUSE \(MCRAW4Vulkan.requiredMacFuse) — then enable its File System Extension in")
            print("           System Settings → General → Login Items & Extensions → File System Extensions")
        } else if enabledModule {
            print("           the FS module is enabled but the privileged launch daemon still has a stale list —")
            print("           root-owned, so reboot (or sudo launchctl kickstart -k system/io.macfuse.app.launchservice.daemon)")
        } else if !macfuseActive {
            print("           macFUSE \(mf ?? "") is installed but no FUSE transport is active — enable its")
            print("           File System Extension in System Settings → General → Login Items & Extensions")
        }
        print("           meanwhile: ranged DNG export needs no FUSE at all.")
    }
    exit(0)

case "preview":
    // Live decode, no intermediate file: reports first-frame latency and sustained fps.
    guard args.count > 1, let id = Int64(args[1]) else {
        print("preview <clipId> [frames] [--from N] [--metal] [--native] [--width N] [--film NAME …] [--crash-at N]   (colour is the fixed standard look without --film; see lookcheck)")
        exit(2)
    }
    guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
        print("no clip \(id)"); exit(1)
    }
    let wanted = args.dropFirst(2).compactMap { Int($0) }.first ?? 48
    var fromFrame = 0
    if let i = args.firstIndex(of: "--from"), i + 1 < args.count, let v = Int(args[i + 1]) { fromFrame = v }
    let rotation = try catalog.appliedRotation(for: id)

    // --metal renders on the GPU instead of through ffmpeg; --native decodes at full resolution (the
    // pop-out player's size) instead of the pane's preview width.
    let src = LiveFrameSource()
    src.renderer = args.contains("--metal") ? .metal : .ffmpeg
    src.highlightRecovery = Double(arg("--recovery") ?? "0") ?? 0
    let lock = NSLock()
    var count = 0
    var ended = false
    var firstAt: Date?
    var lastAt: Date?
    var keep: (Data, LiveFrameSource.Geometry)?

    src.onEnd = { lock.lock(); ended = true; lock.unlock() }

    // `--film`, with `grade`'s flags: the whole path of a film, and what happens when the plug-in dies at frame N.
    var filmGrade = Grade()
    try GradeCommand.applyFlags(args, to: &filmGrade)
    var filmLook: ResolvedLook?
    let filmWork = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-preview-\(UUID().uuidString).cube")
    defer { try? FileManager.default.removeItem(at: filmWork) }
    if filmGrade.activeFilm != nil {
        let colour = CameraColour.load(url: URL(fileURLWithPath: clip.path)), input = clip.logProfile
        let (cube, local) = GradeRender.make(grade: filmGrade, colour: colour, look: nil, size: 33, input: input)
        try cube.text().write(to: filmWork, atomically: true, encoding: .utf8)
        filmLook = ResolvedLook(source: .user(id: "film", cube: filmWork), name: "Film", local: local,
                                film: GradeRender.film(grade: filmGrade, colour: colour, input: input))
    }
    let crashAt = Int(arg("--crash-at") ?? "") ?? -1
    let arrived = { (bytes: () -> Data) in
        lock.lock()
        if count == crashAt, let pid = FilmEngine.preview.processID { print("killing the plug-in process \(pid) at frame \(count)"); kill(pid, SIGSEGV) }
        let now = Date()
        if firstAt == nil { firstAt = now }
        lastAt = now
        if keep == nil, let geo = src.geometry { keep = (bytes(), geo) }
        count += 1
        lock.unlock()
    }
    src.onFrame = { ptr, bytes in arrived { Data(bytes: ptr, count: bytes) } }
    src.onPixelBuffer = { pb in arrived { BGRA.read(pb) } }
    src.onError = { m in print("error: \(m)"); lock.lock(); ended = true; lock.unlock() }

    let started = Date()
    try src.start(path: clip.path, width: clip.width, height: clip.height,
                  fps: clip.fps ?? 24, rotationDegrees: rotation,
                  maxWidth: args.contains("--native") ? 0 : Int(arg("--width") ?? "") ?? LiveFrameSource.previewMaxWidth,
                  look: filmLook, startFrame: fromFrame, input: filmLook == nil ? nil : clip.logProfile)
    let deadline = started.addingTimeInterval(120)
    while Date() < deadline {
        lock.lock(); let n = count; let done = ended; lock.unlock()
        if n >= wanted || done { break }   // a short clip ends before `wanted` is reached
        usleep(2_000)
    }
    let readSeconds = src.readSeconds, framesRead = src.framesRead
    src.stop()

    lock.lock()
    let total = count
    let first = firstAt
    let last = lastAt
    let snapshot = keep
    lock.unlock()

    let elapsed = (last ?? Date()).timeIntervalSince(started)
    guard total > 0 else { print("no frames decoded"); exit(1) }
    print("clip \(id): \(total) frames in \(String(format: "%.2f", elapsed))s "
          + "( \(String(format: "%.1f", Double(total) / max(0.001, elapsed))) fps ), renderer \(src.activeRenderer.rawValue)")
    if let first {
        print("first frame after \(String(format: "%.0f", first.timeIntervalSince(started) * 1000)) ms")
        if let last, total > 1 {
            // Start-up excluded: the rate a player sustains once frames are flowing.
            let span = last.timeIntervalSince(first)
            print(String(format: "steady: frames 2..%d in %.2fs = %.1f fps", total, span, Double(total - 1) / span))
        }
    }
    if src.activeRenderer == .metal, framesRead > 0 {
        print(String(format: "pipe read: %.2fs blocked in read() for %d frames (%.1f ms/frame, %.0f%% of wall)",
                     readSeconds, framesRead, readSeconds / Double(framesRead) * 1000, readSeconds / elapsed * 100))
    }
    if filmLook != nil { print("film: \(FilmPlugin.status == .installed || FilmPlugin.status.catalogue != nil ? "working" : "\(FilmPlugin.status)")") }
    if !src.lastLog.isEmpty, src.activeRenderer != src.renderer { print(src.lastLog) }
    if let (data, geo) = snapshot {
        let raw = "/tmp/mcvault-live-frame.bgra"
        try data.write(to: URL(fileURLWithPath: raw))
        let png = "/tmp/mcvault-live-frame.png"
        let ff = Process()
        ff.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
        ff.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra",
                        "-s", "\(geo.width)x\(geo.height)", "-i", raw, png]
        try? ff.run(); ff.waitUntilExit()
        print("frame: \(png)  (\(geo.width)x\(geo.height) @ \(String(format: "%.2f", geo.fps)) fps)")
        let wh = LookCheck.whites(LookCheck.image(bgra: data, width: geo.width, height: geo.height))
        print(String(format: "whites (first frame, recovery %.2f): %.3f%% of pixels with a channel at 255, %.3f%% at 255/255/255; "
                     + "luma peak %.1f, 99.9th pct %.1f", src.highlightRecovery,
                     wh.anyChannel * 100, wh.allChannels * 100, wh.peakLuma, wh.p999Luma))
    }
    exit(0)

case "pacing":
    // Headless check that frames reach the display at clip speed, not decode speed. No window.
    //   pacing [baseline|fixed|both] synth [frames] [fps] [producerFPS]
    //   pacing [baseline|fixed|both] <clipId> [frames] [--metal] [--native]
    guard #available(macOS 14.4, *) else { print("pacing needs macOS 14.4"); exit(2) }
    let which = args.count > 1 ? args[1] : "both"
    let target = args.count > 2 ? args[2] : "synth"
    let modes: [PacingProbe.Mode] = which == "both" ? [.baseline, .fixed]
        : [PacingProbe.Mode(rawValue: which) ?? .fixed]
    let feed: PacingProbe.Feed
    let fps: Double
    if let id = Int64(target) {
        guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else { print("no clip \(id)"); exit(1) }
        fps = clip.fps ?? 24
        let n = args.count > 3 ? (Int(args[3]) ?? clip.numFrames) : clip.numFrames
        feed = .clip(path: clip.path, width: clip.width, height: clip.height,
                     rotation: (try catalog.appliedRotation(for: id)) ?? 0, frames: n,
                     renderer: args.contains("--metal") ? .metal : .ffmpeg,
                     maxWidth: args.contains("--native") ? 0 : PacingProbe.width)
        print("clip \(id): \(clip.numFrames) frames @ \(String(format: "%.4f", fps)) fps, presenting \(n)")
    } else {
        let n = args.count > 3 ? (Int(args[3]) ?? 120) : 120
        fps = args.count > 4 ? (Double(args[4]) ?? 24.004) : 24.004
        let producer = args.count > 5 ? (Double(args[5]) ?? 31) : 31
        feed = .synthetic(frames: n, producerFPS: producer)
        print("synthetic: \(n) frames stamped @ \(fps) fps, produced @ \(producer) fps")
    }
    var allOK = true
    for mode in modes {
        let r = try PacingProbe.run(mode: mode, feed: feed, fps: fps)
        let (text, ok) = PacingProbe.report(r, mode: mode, fps: fps)
        print(text)
        if mode == .fixed { allOK = ok }
    }
    exit(allOK ? 0 : 1)

case "avsync":
    // Headless A/V sync check through the real transport. No window, muted unless --audible.
    //   avsync <clipId> [--from N] [--silent] [--audible]
    // Script: pass 1 plays from --from (no audio yet: the sidecar only exists once a run has decoded to
    // the end); loop -> pass 2 (audio joins when pass 1's decoder exits); loop -> pass 3 with audio from
    // frame 0, paused at frame 30 for 0.8 s, resumed, seeked to frame 10 at frame 50, played out; loop ->
    // pass 4 up to frame 24. --silent drops the sidecar, as for a clip without audio.
    guard #available(macOS 14.4, *) else { print("avsync needs macOS 14.4"); exit(2) }
    guard args.count > 1, let id = Int64(args[1]),
          let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
        print("avsync <clipId> [--from N] [--silent] [--audible]"); exit(2)
    }
    let fps = clip.fps ?? 24
    let from = Int(arg("--from") ?? "20") ?? 20
    let silent = args.contains("--silent")
    let probe = AVSyncProbe(path: clip.path, width: clip.width, height: clip.height,
                            rotation: try catalog.appliedRotation(for: id), frameCount: clip.numFrames, fps: fps,
                            silent: silent, audible: args.contains("--audible"))
    print(String(format: "clip %lld: %d frames @ %.4f fps (%.3f s), catalogue audio: %@", id, clip.numFrames, fps,
                 Double(clip.numFrames) / fps, clip.hasAudio ? "\(clip.audioChannels ?? 0) ch @ \(clip.audioRate ?? 0) Hz" : "none"))
    var pass = 1
    var step = 0
    var pausedAt = 0.0
    var passOneEnded: Double?
    probe.onLoop = {
        if pass == 1 { passOneEnded = probe.now }
        pass += 1
        probe.play(from: 0, phase: "pass \(pass) loop")
    }
    probe.play(from: from, phase: "pass 1 from \(from)")
    probe.run { p in
        let ph = p.currentPhase
        let f = p.samples.last(where: { $0.phase == ph })?.frame ?? -1
        switch step {
        case 0 where ph == "pass 3 loop" && f >= 30: p.pause(); pausedAt = p.now; step = 1
        case 1 where p.now - pausedAt > 0.8: p.resume(phase: "pass 3 resumed"); step = 2
        case 2 where ph == "pass 3 resumed" && f >= 50: p.play(from: 10, phase: "pass 3 seek to 10"); step = 3
        case 3 where ph == "pass 4 loop" && f >= 24: return false
        default: break
        }
        return true
    }
    // A run released at the last loop may still be writing its audio; let it finish and clean up.
    LiveFrameSource.settleTails(timeout: LiveFrameSource.tailLimit)
    for e in probe.events { print("  " + e) }

    if let a = probe.audio {
        print("\nWAV as read by the player: \(a.formatName); \(a.frameCount) sample frames = "
              + String(format: "%.3f s (video %.3f s)", a.duration, Double(clip.numFrames) / fps))
        if let asbd = probe.streamDescription {
            print(String(format: "  fed to AVSampleBufferAudioRenderer as LPCM %.0f Hz, %u ch, %u bit, %u bytes/frame, flags 0x%x",
                         asbd.mSampleRate, asbd.mChannelsPerFrame, asbd.mBitsPerChannel, asbd.mBytesPerFrame, asbd.mFormatFlags))
        }
        if let at = probe.audioArrivedAt, let end = passOneEnded {
            print(String(format: "  sidecar harvested %.2f s after pass 1 ended (decoder tail), at %.2f s", at - end, at))
        }
    } else {
        print(silent ? "\nno audio (--silent)" : "\nno audio arrived")
    }
    print("clock: \(probe.timebaseDescription)")

    let rate = Double(probe.audio?.sampleRate ?? 48_000)
    let withAudio = probe.samples.filter { $0.wavSample != nil }
    print("\nat each displayed frame: audio = WAV sample queued for the clock / \(Int(rate)); video = frame / fps")
    print("   wall  phase                 frame   video s   clock s   audio s   drift ms")
    var shown = Set<String>()
    for (i, s) in probe.samples.enumerated() {
        let firstOfPhase = !shown.contains(s.phase)
        shown.insert(s.phase)
        guard firstOfPhase || i % 10 == 0 || (s.wavSample != nil && i > 0 && probe.samples[i - 1].wavSample == nil)
        else { continue }
        let video = Double(s.frame) / fps
        let audio = s.wavSample.map { Double($0) / rate }
        print(String(format: "%7.3f  %-20@ %6d  %8.4f  %8.4f  %@  %@", s.wall, s.phase as NSString, s.frame, video, s.clock,
                     audio.map { String(format: "%8.4f", $0) } ?? "       -",
                     audio.map { String(format: "%+8.1f", ($0 - video) * 1000) } ?? "       -"))
    }
    let drifts = withAudio.map { Double($0.wavSample!) / rate - Double($0.frame) / fps }
    let maxDrift = drifts.map(abs).max() ?? 0
    let lateness = probe.samples.map { $0.clock - Double($0.frame) / fps }
    print(String(format: "\n%d displayed frames observed, %d with audio queued at that instant", probe.samples.count, withAudio.count))
    for ph in probe.samples.map(\.phase).reduce(into: [String](), { if !$0.contains($1) { $0.append($1) } }) {
        let all = probe.samples.filter { $0.phase == ph }
        let d = all.compactMap { s in s.wavSample.map { Double($0) / rate - Double(s.frame) / fps } }
        let firstAudio = all.first { $0.wavSample != nil }
        print(String(format: "  %-20@ %3d frames, %3d with audio%@, drift mean %+.1f ms, max |%.1f| ms", ph as NSString,
                     all.count, d.count,
                     firstAudio.map { String(format: " (from frame %d = sample %d)", $0.frame, $0.wavSample!) } ?? "",
                     d.isEmpty ? 0 : d.reduce(0, +) / Double(d.count) * 1000, (d.map(abs).max() ?? 0) * 1000))
    }
    print(String(format: "frame shown vs clock (presentation lateness): mean %+.1f ms, max %+.1f ms",
                 lateness.reduce(0, +) / Double(max(1, lateness.count)) * 1000, (lateness.max() ?? 0) * 1000))
    let audioExpected = !silent && clip.hasAudio
    let pass3 = probe.samples.filter { $0.phase.hasPrefix("pass 3") || $0.phase.hasPrefix("pass 4") }
    let covered = pass3.isEmpty ? 0 : Double(pass3.filter { $0.wavSample != nil }.count) / Double(pass3.count)
    let ok = maxDrift < 0.050 && (!audioExpected || covered > 0.9) && probe.samples.count > clip.numFrames
    print(String(format: "%@  max |drift| %.1f ms < 50 ms; audio present at %.0f%% of frames in passes 3-4%@",
                 ok ? "PASS" : "FAIL", maxDrift * 1000, covered * 100, audioExpected ? "" : " (none expected)"))
    print("NOT VERIFIED: audibility. Positions are the renderer's queue on the shared clock, not captured output.")
    exit(ok ? 0 : 1)

case "highlights":
    // Survey: how much of each clip's frame the standard look clips to display white.
    //   highlights [clipId ...] [--frame N] [--limit N]     (no ids: every catalogued clip)
    let frame = Int(arg("--frame") ?? "0") ?? 0
    let flagValues = Set([arg("--frame"), arg("--limit")].compactMap { $0 })
    var ids = args.dropFirst().filter { !flagValues.contains($0) }.compactMap { Int64($0) }
    let clips = ids.isEmpty
        ? try catalog.find(where: "1 = 1", limit: Int(arg("--limit") ?? "100000") ?? 100000)
        : try ids.compactMap { try catalog.find(where: "id = \($0)", limit: 1).first }
    ids = clips.map(\.id)
    print("id     size        frame  yMax  >videoWhite%  log>1%  displayWhite%  linMax")
    var rows: [(Int64, HighlightSurvey.Stats)] = []
    for clip in clips {
        guard FileManager.default.fileExists(atPath: clip.path) else { print(String(format: "%-6lld missing", clip.id)); continue }
        let at = min(frame, max(0, clip.numFrames - 1))
        do {
            let s = try HighlightSurvey.measure(path: clip.path, width: clip.width, height: clip.height, frame: at)
            rows.append((clip.id, s))
            print(String(format: "%-6lld %5dx%-5d %5d  %4d  %11.4f  %6.4f  %13.4f  %6.2f",
                         clip.id, clip.width, clip.height, at, s.yMax, s.pct(s.superWhite), s.pct(s.logOver),
                         s.pct(s.displayWhite), s.linearMax))
        } catch {
            print(String(format: "%-6lld error: %@", clip.id, "\(error)"))
        }
    }
    let clipped = rows.filter { $0.1.displayWhite > 0 }
    let headroom = rows.filter { $0.1.superWhite > 0 }
    print("\n\(rows.count) clips measured: \(clipped.count) with pixels at display white, "
          + "\(headroom.count) with Y above video white")
    for (id, s) in rows.sorted(by: { $0.1.pct($0.1.displayWhite) > $1.1.pct($1.1.displayWhite) }).prefix(10) {
        print(String(format: "  top: clip %lld  %.3f%% at display white, linear max %.2f, Y max %d",
                     id, s.pct(s.displayWhite), s.linearMax, s.yMax))
    }
    exit(0)

case "lut":
    // Inspect a .cube before trusting it. With no argument, the cube playback applies.
    let shipped = ColourLUT.standardURL()
    let path = args.count > 1 ? NSString(string: args[1]).expandingTildeInPath : (shipped?.path ?? "")
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        print("cannot read \(path)"); exit(1)
    }
    let head = text.split(separator: "\n").prefix(12).filter {
        $0.hasPrefix("LUT_3D_SIZE") || $0.hasPrefix("LUT_1D_SIZE") ||
        $0.hasPrefix("DOMAIN_MIN") || $0.hasPrefix("DOMAIN_MAX") || $0.hasPrefix("TITLE")
    }
    print("file: \(path)")
    for line in head { print("  \(line)") }
    print("playback applies: \(shipped?.path ?? "nothing (cube could not be written)")")
    exit(0)

case "link":
    //   link <clip.mcraw> [--out file.mov] [--picture poster.jpg] | link --read file.mov
    // An MCRAW Link movie for the MCRAW OFX plug-in: a still held for the clip's length, plus the link box.
    if let file = arg("--read") {
        guard let meta = MCRAWLink.read(url: URL(fileURLWithPath: NSString(string: file).expandingTildeInPath)) else {
            print("no MCRAW-LINK box in \(file)"); exit(1)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(meta), as: UTF8.self))
        exit(0)
    }
    guard args.count > 1, !args[1].hasPrefix("--") else {
        print("link <clip.mcraw> [--out file.mov] [--picture poster.jpg] | link --read file.mov"); exit(2)
    }
    let raw = URL(fileURLWithPath: NSString(string: args[1]).expandingTildeInPath)
    let out = arg("--out").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
        ?? raw.deletingLastPathComponent()
            .appendingPathComponent(raw.deletingPathExtension().lastPathComponent + MCRAWLink.suffix)
    do {
        let meta = try MCRAWLink.metadata(forRawAt: raw)
        let t = Date()
        try MCRAWLink.writeCarrier(meta, picture: arg("--picture").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) },
                                   to: out, ffmpeg: Tool.locate("ffmpeg"))
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        print("wrote: \(out.path)")
        print(String(format: "       %d frames at %.3f fps, %dx%d %@, %.1f MB in %.1f s",
                     meta.frameCount, meta.fps, meta.width, meta.height, meta.cfa ?? "?",
                     Double(size) / 1e6, Date().timeIntervalSince(t)))
    } catch { print("✗ \(error)"); exit(1) }
    exit(0)

case "rate", "flag", "tag":
    // Curation writes, so they can be exercised headlessly.
    func apply(_ id: Int64) throws {
        guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
            print("no clip \(id)"); return
        }
        switch args[0] {
        case "rate":
            let n = Int(args[1]) ?? 0
            try catalog.updateMeta(clipId: id, rating: n)
            print("clip \(id) rating \(n)")
        case "flag":
            let f: Int = args[1] == "pick" ? 1 : (args[1] == "reject" ? -1 : 0)
            try catalog.updateMeta(clipId: id, flag: f)
            print("clip \(id) flag \(args[1])")
        default:
            let action = args[1], tag = args[2]
            let next = action == "add"
                ? TagList.adding(tag, to: clip.tags)
                : TagList.removing(tag, from: clip.tags)
            try catalog.updateMeta(clipId: id, tags: .some(next))
            print("clip \(id) tags \(next ?? "—")")
        }
    }

    if args[0] == "tag" {
        guard args.count >= 4 else { print("tag add|remove <tag> <id> [id...]"); exit(2) }
        for id in args.dropFirst(3).compactMap({ Int64($0) }) { try apply(id) }
    } else {
        guard args.count >= 3 else { print("\(args[0]) <value> <id> [id...]"); exit(2) }
        for id in args.dropFirst(2).compactMap({ Int64($0) }) { try apply(id) }
    }
    exit(0)

case "tags":
    for entry in try catalog.tagCounts() { print("\(entry.count)\t\(entry.tag)") }
    exit(0)

case "views":
    if args.count > 1, args[1] == "delete" {
        guard args.count > 2 else { print("views delete <name>"); exit(2) }
        let name = args[2]
        if let view = try catalog.savedViews().first(where: { $0.name == name }) {
            try catalog.deleteView(id: view.id)
            print("deleted \(name)")
        } else { print("no view \(name)"); exit(1) }
        exit(0)
    }
    let saved = try catalog.savedViews()
    if saved.isEmpty { print("no saved views") }
    for view in saved {
        print("\(view.name)\t\(view.payload.count) bytes")
    }
    exit(0)

case "still":
    // One frame saved as the app's Still key saves it.
    do { try StillCommand.run(Array(args.dropFirst()), catalog: catalog) } catch { print("still failed: \(error)"); exit(1) }
    exit(0)

case "dng":
    // Export one frame as a DNG, byte-identical to what `mcraw4vulkan dng` publishes.
    guard args.count > 1, let id = Int64(args[1]) else {
        print("dng <clipId> [frameNumber] [--out file.dng]")
        exit(2)
    }
    guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
        print("no clip \(id)"); exit(1)
    }
    var frame = 1
    if let i = args.firstIndex(where: { Int($0) != nil && $0 != args[1] }), let v = Int(args[i]) { frame = v }
    var out: URL?
    if let i = args.firstIndex(of: "--out"), i + 1 < args.count {
        out = URL(fileURLWithPath: NSString(string: args[i + 1]).expandingTildeInPath)
    }
    do {
        let url = try DNGExport.export(clipID: id, path: clip.path, frame: frame,
                                       destination: out, catalog: catalog)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int ?? 0
        print("exported \(url.path)")
        print("  \(bytes / 1024) KB, frame \(frame)")
    } catch {
        print("dng export failed: \(error)"); exit(1)
    }
    exit(0)

case "look":
    // User looks, headlessly, on a scratch copy (never ~/.mcvault/looks):
    //   look check <file.cube> [--look-output g24|709a|asis]
    //       validate it, guess its input space, and print its neutral axis next to the standard look's
    //   look frame <clip.mcraw|clipId> <frameIndex> <file.cube> [--out dir] [--look-output …] [--native]
    //       render that frame through Standard and through the look, on Metal and ffmpeg; report parity
    //       and write the four PNGs to --out (default: the temporary directory)
    guard args.count > 2 else {
        print("look check <file.cube> | look frame <clip|id> <frameIndex> <file.cube> [--out dir]"); exit(2)
    }
    if args[1] == "check" {
        let path = NSString(string: args[2]).expandingTildeInPath
        let cube: CubeFile
        do { cube = try CubeFile.load(URL(fileURLWithPath: path)) } catch {
            print("rejected: \(error)"); exit(1)
        }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let guess = LogSpace.guess([name, folder, cube.title ?? ""])
        let output = lookOutput(arg("--look-output")) ?? .rec709Gamma24
        print("file:   \(name)  (\(cube.size)³, \(cube.entryCount) entries, title \(cube.title.map { "“\($0)”" } ?? "none"))")
        print("input:  \(guess.space.displayName)\(guess.token.map { " (from “\($0)”)" } ?? "")"
              + (guess.space == .appleLog ? "" : " — not playable in v1"))
        print("range:  \(cube.outOfRange) output components outside 0…1")
        print("output: \(output.displayName) -> Rec.709-A")
        let derived = try CubeFile.parse(LookLibrary.derivedCube(cube, encoding: output, name: name))
        print("\nneutral axis (G channel unless noted)")
        print("  scene lin  Apple Log   file out (R G B)        derived (R G B)         standard")
        for lin in [0.0, 0.045, 0.18, 0.72, 1.0, 4.0] {
            let v = AppleLog.fromLinear(lin)
            let raw = cube.sample(v, v, v), d = derived.sample(v, v, v)
            let std = StandardLook.apply([v, v, v])[1]
            print(String(format: "  %8.3f   %8.3f   %6.3f %6.3f %6.3f    %6.3f %6.3f %6.3f    %6.3f",
                         lin, v, raw[0], raw[1], raw[2], d[0], d[1], d[2], std))
        }
        exit(0)
    }
    guard args[1] == "frame", args.count > 4, let frameIndex = Int(args[3]) else {
        print("look frame <clip|id> <frameIndex> <file.cube> [--out dir]"); exit(2)
    }
    var clipPath = NSString(string: args[2]).expandingTildeInPath
    var known: Clip?
    if let id = Int64(args[2]) {
        known = try catalog.find(where: "id = \(id)", limit: 1).first
        guard let k = known else { print("no clip \(id)"); exit(1) }
        clipPath = k.path
    } else {
        known = try catalog.find(where: "path = '\(clipPath.replacingOccurrences(of: "'", with: "''"))'", limit: 1).first
    }
    let geo: (w: Int, h: Int, fps: Double, frames: Int, rotation: Int)
    if let k = known {
        geo = (k.width, k.height, k.fps ?? 24, k.numFrames, try catalog.appliedRotation(for: k.id))
    } else {
        let p = try LiveFrameSource.probe(path: clipPath)
        geo = (p.width, p.height, p.fps, p.frames, 0)
    }
    let scratch = try LookCheck.scratchLook(NSString(string: args[4]).expandingTildeInPath,
                                            output: lookOutput(arg("--look-output")))
    defer { scratch.cleanup() }
    let outDir = URL(fileURLWithPath: NSString(string: arg("--out") ?? FileManager.default.temporaryDirectory.path)
        .expandingTildeInPath)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let maxWidth = args.contains("--native") ? 0 : LiveFrameSource.previewMaxWidth
    print("clip:   \(clipPath)  \(geo.w)x\(geo.h), frame \(frameIndex), rotation \(geo.rotation)")
    print("look:   \(scratch.look.name), \(scratch.look.size)³, output \(scratch.look.outputEncoding.displayName)")
    var rendered: [String: LookCheck.Image] = [:]
    for (label, look) in [("standard", ResolvedLook.standard), ("look", scratch.resolved)] {
        for renderer in [LiveFrameSource.Renderer.metal, .ffmpeg] {
            let (frames, _, ran) = try LookCheck.liveFrames(
                path: clipPath, width: geo.w, height: geo.h, fps: geo.fps, rotation: geo.rotation,
                frameCount: geo.frames, wanted: frameIndex ... frameIndex, look: look,
                renderer: renderer, maxWidth: maxWidth)
            guard let img = frames[frameIndex] else { print("\(label)/\(renderer.rawValue): frame missing"); exit(1) }
            let key = "\(label)-\(ran.rawValue)"
            rendered[key] = img
            let file = outDir.appendingPathComponent("look-frame\(frameIndex)-\(key).png")
            try LookCheck.writePNG(img, to: file)
            let n = Double(img.width * img.height)
            let mean = (0 ..< 3).map { c in stride(from: c, to: img.px.count, by: 3).reduce(0) { $0 + img.px[$1] } / n }
            let wh = LookCheck.whites(img)
            print(String(format: "%@ %@: mean R %.3f G %.3f B %.3f, luma peak %.1f, p99.9 %.1f /255  -> %@",
                         label.padding(toLength: 8, withPad: " ", startingAt: 0), ran.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0),
                         mean[0], mean[1], mean[2], wh.peakLuma, wh.p999Luma, file.lastPathComponent))
        }
    }
    for label in ["standard", "look"] {
        if let a = rendered["\(label)-metal"], let b = rendered["\(label)-ffmpeg"] {
            let d = LookCheck.pixelDiff(a, b)
            print(String(format: "parity %@: metal vs ffmpeg mean |diff| %.3f/255, max %.0f/255, >2 off %.4f%%",
                         label, d.meanAbs, d.maxAbs, d.over2 * 100))
        }
    }
    exit(0)

case "grade":
    try GradeCommand.run(Array(args.dropFirst()), catalog: catalog)

case "export":
    try ExportCommand.run(Array(args.dropFirst()), catalog: catalog)

case "lookcheck":
    // Headless proof that playback matches a reference still: same source, chain, cube and size as the
    // app, raw bytes compared on a common grid. Exit 0 only if it passes.
    //   lookcheck <clip.mcraw|clipId> <frameIndex> <still> [--crop x,y,w,h] [--grid 160]
    guard args.count > 3, let frameIndex = Int(args[2]) else {
        print("lookcheck <clip.mcraw|clipId> <frameIndex> <still.png> [--crop x,y,w,h] [--grid 160] [--metal] [--native] [--both]")
        exit(2)
    }
    let target = args[1]
    var clipPath = NSString(string: target).expandingTildeInPath
    var known: Clip?
    if let id = Int64(target) {
        known = try catalog.find(where: "id = \(id)", limit: 1).first
        guard let k = known else { print("no clip \(id)"); exit(1) }
        clipPath = k.path
    } else {
        known = try catalog.find(where: "path = '\(clipPath.replacingOccurrences(of: "'", with: "''"))'",
                                 limit: 1).first
    }
    // Geometry and rotation exactly as the app gets them: from the catalogue when the clip is in it.
    let geo: (w: Int, h: Int, fps: Double, frames: Int, rotation: Int)
    if let k = known {
        geo = (k.width, k.height, k.fps ?? 24, k.numFrames, try catalog.appliedRotation(for: k.id))
    } else {
        let p = try LiveFrameSource.probe(path: clipPath)
        geo = (p.width, p.height, p.fps, p.frames, 0)
    }
    print("clip:   \(clipPath)\(known.map { "  (catalogue id \($0.id))" } ?? "  (not catalogued)")")
    print("        \(geo.w)x\(geo.h) @ \(String(format: "%.3f", geo.fps)) fps, \(geo.frames) frames, rotation \(geo.rotation)")

    var still = try LookCheck.readStill(NSString(string: args[3]).expandingTildeInPath)
    let box: (x: Int, y: Int, w: Int, h: Int)
    if let c = arg("--crop")?.split(separator: ",").compactMap({ Int($0) }), c.count == 4 {
        box = (c[0], c[1], c[2], c[3])
    } else {
        box = LookCheck.pictureBounds(still)
    }
    print("still:  \(args[3])  \(still.width)x\(still.height), picture \(box.w)x\(box.h) at \(box.x),\(box.y)")
    still = LookCheck.crop(still, x: box.x, y: box.y, w: box.w, h: box.h)
    // The app plays the clip with its catalogue rotation applied. A still graded off the unrotated
    // source (same aspect as the sensor) is turned the same way so pixels coincide; the alignment check
    // below fails loudly if that guess is wrong. --still-rotation overrides.
    let sensorAspect = Double(geo.w) / Double(geo.h)
    let stillRotation = arg("--still-rotation").flatMap { Int($0) }
        ?? (abs(Double(still.width) / Double(still.height) / sensorAspect - 1) < 0.01 ? geo.rotation : 0)
    if stillRotation % 360 != 0 {
        still = LookCheck.rotate(still, clockwise: stillRotation)
        print("        rotated \(stillRotation)° clockwise to match the clip's playback orientation")
    }

    let lo = max(0, frameIndex - 2), hi = frameIndex + 2
    // --metal measures the GPU path; --native measures at full resolution instead of the pane's width;
    // --both also renders through ffmpeg and diffs the two outputs pixel for pixel.
    let renderer: LiveFrameSource.Renderer = args.contains("--metal") ? .metal : .ffmpeg
    let maxWidth = args.contains("--native") ? 0 : LiveFrameSource.previewMaxWidth
    // --recovery R plays with highlight recovery R (0...1); 0, the default, is the approved transform.
    let recovery = Double(arg("--recovery") ?? "0") ?? 0
    // --look <file.cube> plays through a user look (scratch copy, removed on exit); --look-output
    // g24|709a|asis says how its output is encoded (default: Rec.709 Gamma 2.4, re-encoded to Rec.709-A).
    let userLook = try arg("--look").map {
        try LookCheck.scratchLook(NSString(string: $0).expandingTildeInPath, output: lookOutput(arg("--look-output")))
    }
    defer { userLook?.cleanup() }
    if let userLook { print("look:   \(userLook.look.name), \(userLook.look.size)³, output \(userLook.look.outputEncoding.displayName)") }
    let (frames, out, ran) = try LookCheck.liveFrames(path: clipPath, width: geo.w, height: geo.h, fps: geo.fps,
                                                      rotation: geo.rotation, frameCount: geo.frames,
                                                      wanted: lo ... hi, log: args.contains("--log"),
                                                      look: userLook?.resolved,
                                                      renderer: renderer, maxWidth: maxWidth, recovery: recovery)
    let rot = ((geo.rotation % 360) + 360) % 360
    print("live:   \(out.width)x\(out.height) BGRA, maxWidth \(maxWidth), renderer \(ran.rawValue), "
          + String(format: "highlight recovery %.2f", recovery))
    if ran != renderer { print("WARNING requested \(renderer.rawValue), ran \(ran.rawValue)") }
    let chainLook = userLook?.resolved ?? (args.contains("--log") ? ResolvedLook.log : .standard)
    if ran == .metal {
        print("chain:  MetalFrameRenderer (area resample in YUV, BT.2020 NCL tv->pc, "
              + (recovery > 0 && chainLook.analytic ? "analytic standard look + highlight shoulder)"
                 : "\(chainLook.cubeURL()?.lastPathComponent ?? "?") tetrahedral)"))
    } else {
        print("chain:  " + LiveFrameSource.filterChain(rotation: rot, width: out.width, height: out.height,
                                                        look: chainLook, recovery: recovery))
    }
    guard let live = frames[frameIndex] else { print("frame \(frameIndex) not decoded"); exit(1) }
    let wh = LookCheck.whites(live)
    print(String(format: "whites: %.3f%% of pixels with a channel at 255, %.3f%% at 255/255/255; "
                 + "luma peak %.1f, 99.9th pct %.1f (/255), frame %d, every pixel",
                 wh.anyChannel * 100, wh.allChannels * 100, wh.peakLuma, wh.p999Luma, frameIndex))

    if args.contains("--both") {
        let other: LiveFrameSource.Renderer = ran == .metal ? .ffmpeg : .metal
        let (alt, altGeo, altRan) = try LookCheck.liveFrames(
            path: clipPath, width: geo.w, height: geo.h, fps: geo.fps, rotation: geo.rotation,
            frameCount: geo.frames, wanted: frameIndex ... frameIndex, log: args.contains("--log"),
            look: userLook?.resolved, renderer: other, maxWidth: maxWidth, recovery: recovery)
        if let a = alt[frameIndex], altGeo == out {
            let d = LookCheck.pixelDiff(live, a)
            print("\n\(ran.rawValue) vs \(altRan.rawValue), frame \(frameIndex), every pixel (\(out.width)x\(out.height)):")
            print(String(format: "  mean diff  R %+.3f  G %+.3f  B %+.3f  (/255)", d.mean[0], d.mean[1], d.mean[2]))
            print(String(format: "  mean |diff| %.3f/255, max |diff| %.0f/255, pixels off by >2: %.4f%%",
                         d.meanAbs, d.maxAbs, d.over2 * 100))
        } else {
            print("\n--both: \(other.rawValue) frame missing or geometry differs")
        }
    }

    let liveAspect = Double(out.width) / Double(out.height), stillAspect = Double(still.width) / Double(still.height)
    if abs(liveAspect / stillAspect - 1) > 0.01 {
        print(String(format: "WARNING aspect differs: live %.4f vs still %.4f", liveAspect, stillAspect))
    }

    // Neighbours first: the requested index must be the best structural match, or nothing below means much.
    let gw = Int(arg("--grid") ?? "160") ?? 160
    let gh = max(1, Int((Double(gw) / liveAspect).rounded()))
    let stillGrid = LookCheck.resample(still, width: gw, height: gh)
    print("\nframe alignment (luma correlation vs still, \(gw)x\(gh)):")
    var best = (index: frameIndex, corr: -2.0)
    for i in frames.keys.sorted() {
        let c = LookCheck.compare(LookCheck.resample(frames[i]!, width: gw, height: gh), stillGrid).correlation
        if c > best.corr { best = (i, c) }
        print(String(format: "  frame %3d  %.4f%@", i, c, i == frameIndex ? "  <- requested" : ""))
    }

    func report(_ w: Int, _ h: Int) -> LookCheck.Comparison {
        let r = LookCheck.compare(LookCheck.resample(live, width: w, height: h),
                                  LookCheck.resample(still, width: w, height: h))
        let l = r.live.map { $0 * 255 }, s = r.still.map { $0 * 255 }
        print("\ngrid \(w)x\(h):")
        print(String(format: "  means  live  R %6.2f  G %6.2f  B %6.2f", l[0], l[1], l[2]))
        print(String(format: "         still R %6.2f  G %6.2f  B %6.2f", s[0], s[1], s[2]))
        print(String(format: "         delta R %+6.2f  G %+6.2f  B %+6.2f", l[0] - s[0], l[1] - s[1], l[2] - s[2]))
        print(String(format: "  rmse   %.4f   luma correlation %.4f", r.rmse, r.correlation))
        return r
    }
    let primary = report(gw, gh)
    _ = report(out.width / 2, out.height / 2)

    let worst = zip(primary.live, primary.still).map { abs($0 - $1) * 255 }.max() ?? 99
    let pass = primary.rmse <= 0.020 && worst <= 2.0 && best.index == frameIndex
    print(String(format: "\n%@  (grid %dx%d: rmse %.4f <= 0.020, worst channel mean %.2f <= 2.00/255, best frame %d)",
                 pass ? "PASS" : "FAIL", gw, gh, primary.rmse, worst, best.index))
    exit(pass ? 0 : 1)

case "meta":
    guard args.count > 1, let id = Int64(args[1]) else {
        print("meta <clipId> [--rating 0-5] [--label name] [--tags a,b] [--note text] [--rotation deg] | --show")
        exit(2)
    }
    func value(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    if args.contains("--show") {
        guard let c = try catalog.find(where: "id = \(id)", limit: 1).first else { exit(1) }
        print("clip \(id)  rating=\(c.rating)  label=\(c.label ?? "-")  tags=\(c.tags ?? "-")  notes=\(c.notes ?? "-")")
        exit(0)
    }
    let rating = value("--rating").flatMap { Int($0) }
    let label: String?? = value("--label").map { $0 == "none" ? nil : Optional($0) }
    let tags: String?? = value("--tags").map { Optional($0) }
    let notes: String?? = value("--note").map { Optional($0) }
    let rotation = value("--rotation").flatMap { Int($0) }
    guard rating != nil || label != nil || tags != nil || notes != nil || rotation != nil else {
        print("nothing to set"); exit(2)
    }
    if rating != nil || label != nil || tags != nil || notes != nil {
        try catalog.updateMeta(clipId: id, rating: rating, label: label, tags: tags, notes: notes)
    }
    if let rotation { try catalog.setRotationOverride(clipId: id, degrees: rotation) }
    if let c = try catalog.find(where: "id = \(id)", limit: 1).first {
        print("clip \(id)  rating=\(c.rating)  label=\(c.label ?? "-")  tags=\(c.tags ?? "-")  notes=\(c.notes ?? "-")")
    }
    exit(0)

case "file-by-date":
    //   file-by-date <folder> [--dry-run]   move loose .mcraw files at a folder's root into their
    //                                       shooting-day subfolders (20261128/), catalogue rows following
    guard let folderArg = args.dropFirst().first(where: { !$0.hasPrefix("--") && $0 != arg("--db") }) else {
        print("usage: mcindex file-by-date <folder> [--dry-run]"); exit(2)
    }
    let root = URL(fileURLWithPath: NSString(string: folderArg).expandingTildeInPath)
    let steps = DateFiler.plan(root: root)
    if steps.isEmpty { print("nothing loose to file in \(root.path)"); exit(0) }
    let dry = args.contains("--dry-run")
    for step in steps {
        let day = step.to.deletingLastPathComponent().lastPathComponent
        print("\(step.collides ? "skip (already there)" : (dry ? "would file" : "filing")) "
              + "\(step.from.lastPathComponent) → \(day)/")
    }
    if dry { print("\n\(steps.count) file(s); nothing changed"); exit(0) }
    let filed = try DateFiler.file(root: root, catalog: catalog)
    print("\nfiled \(filed.count) of \(steps.count)")
    exit(0)

case "move", "copy", "undo-move", "import":
    //   move <folder> <clipId>... [--links] [--movs] [--journal f] [--volume-roots a:b]   safe move, annotations follow the row
    //   undo-move [--journal f] [--volume-roots a:b]                   reverse the last move batch
    //   import <folder> <file.mcraw>...                                verified copy in, then index
    // --volume-roots treats each listed directory as its own volume, so the cross-volume path can be
    // exercised without a second disk.
    var env = ClipMover.Environment()
    if let j = arg("--journal") { env.journalURL = URL(fileURLWithPath: NSString(string: j).expandingTildeInPath) }
    if let roots = arg("--volume-roots") ?? ProcessInfo.processInfo.environment["MCVAULT_VOLUME_ROOTS"] {
        env.sameVolume = Volumes.simulated(roots: roots.split(separator: ":").map { URL(fileURLWithPath: String($0)) })
    }
    let flagValues = Set(["--db", "--journal", "--volume-roots"].compactMap { arg($0) })
    let positional = args.dropFirst().filter { !$0.hasPrefix("--") && !flagValues.contains($0) }
    // --links, --movs: MotionCam's files beside the clips go along.
    let along = ClipCompanions((args.contains("--links") ? [.links] : []) + (args.contains("--movs") ? [.movies] : []))
    let report: ClipMover.Report
    switch cmd {
    case "move":
        guard let folderArg = positional.first, positional.count > 1 else {
            print("move <folder> <clipId> [<clipId> ...] [--journal file] [--volume-roots dirA:dirB]"); exit(2)
        }
        let folder = URL(fileURLWithPath: NSString(string: folderArg).expandingTildeInPath)
        report = ClipMover.move(clipIds: positional.dropFirst().compactMap { Int64($0) }, to: folder,
                                catalog: catalog, along: along, env: env)
    case "copy":
        guard let folderArg = positional.first, positional.count > 1 else {
            print("copy <folder> <clipId> [<clipId> ...] [--journal file] [--volume-roots dirA:dirB]"); exit(2)
        }
        let folder = URL(fileURLWithPath: NSString(string: folderArg).expandingTildeInPath)
        report = ClipMover.copy(clipIds: positional.dropFirst().compactMap { Int64($0) }, to: folder,
                                catalog: catalog, along: along, env: env)
    case "import":
        guard let folderArg = positional.first, positional.count > 1 else {
            print("import <folder> <file.mcraw> [...]"); exit(2)
        }
        report = ClipMover.importFiles(positional.dropFirst().map { URL(fileURLWithPath: $0) },
                                       into: URL(fileURLWithPath: folderArg), catalog: catalog, env: env)
    default:
        report = ClipMover.undoLast(catalog: catalog, env: env)
    }
    for line in report.lines { print("  \(line)") }
    print(report.summary)
    exit(report.refused || !report.failed.isEmpty ? 1 : 0)

case "sessions":
    // The Resolve sends that read mounted clips, by project, and what each would mount now. Read-only.
    let sessions = MountSessions.load()
    let live = Set(MountRegistry.liveMountPoints().map(\.lastPathComponent))
    var candidates: [MountSessions.Candidate] = []
    if let clips = try? catalog.find(order: "id ASC", limit: 100_000) {
        for c in clips {
            if c.kind == .mcraw { candidates.append(.init(id: c.id, path: c.path, kind: .mcraw)) }
            if c.kind == .mlv { candidates.append(.init(id: c.id, path: c.path, kind: .mlv)) }
        }
    }
    for project in MountSessions.projects(sessions) {
        print(project.name ?? "(project not recorded)")
        for s in project.sessions {
            let m = MountSessions.match(s.members, candidates: candidates)
            let n = MountSessions.liveCount(s.members, liveFolders: live, liveMLVStems: [])
            print("  \(s.id)  \(s.timeline)\(s.finished ? "" : "  [did not finish]")")
            print("    \(s.members.count) clips · \(n) mounted · \(m.ids.count) mountable · \(m.missing.count) missing")
        }
    }
    if sessions.isEmpty { print("no sends with mounted clips") }

case "mounts":
    if args.contains("--prune") {
        let removed = MountRegistry.pruneStale()
        print(removed.isEmpty ? "no stale mounts" : "pruned \(removed.count): \(removed.joined(separator: ", "))")
    }
    let mounts = try MountRegistry.list(catalog: catalog)
    if mounts.isEmpty { print("nothing mounted"); exit(0) }
    print("\(mounts.count) mounted")
    for m in mounts {
        let state = m.live ? "live" : "STALE (daemon gone)"
        let frames = m.frameCount > 0 ? "\(m.frameCount) frames" : ""
        print("  \(m.displayName)  [\(state)]  \(frames)")
        print("    \(m.mountPoint.path)")
        if let c = m.clipPath { print("    from \(c)") }
    }
    exit(0)

case "mount":
    let ids = args.dropFirst().compactMap { Int64($0) }
    guard !ids.isEmpty else {
        print("mount <clipId> [<clipId> ...]   mount clips as virtual DNG sequences")
        exit(2)
    }
    var targets: [(id: Int64, path: String)] = []
    for id in ids {
        guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
            print("no clip \(id)"); continue
        }
        targets.append((id, clip.path))
    }
    let results = MountRegistry.mountAll(clipIDs: targets) { n, total, name in
        FileHandle.standardError.write("[\(n)/\(total)] \(name)\n".data(using: .utf8)!)
    }
    var failures = 0
    for r in results {
        if r.ok { print("mounted \(r.id) -> \(r.note)") }
        else { failures += 1; print("FAILED \(r.id): \(r.note)") }
    }
    exit(failures == 0 ? 0 : 1)

// What the setup window does to make macOS ask about the DNG drive.
case "drivepermission":
    do { try LibraryMount.askPermission(); print("the DNG drive can be read · external drives: \(DrivePermission.ask())") }
    catch { print("✗ \(error)"); exit(1) }

case "unmount":
    if args.contains("--all") {
        let out = MountRegistry.unmountAll()
        print(out.isEmpty ? "unmounted all (no output)" : out.trimmingCharacters(in: .whitespacesAndNewlines))
        exit(0)
    }
    let ids = args.dropFirst().compactMap { Int64($0) }
    guard !ids.isEmpty else {
        print("unmount <clipId> [<clipId> ...] | --all")
        exit(2)
    }
    for id in ids {
        guard let clip = try catalog.find(where: "id = \(id)", limit: 1).first else {
            print("no clip \(id)"); continue
        }
        let report = MountRegistry.unmountReport(clipPath: clip.path)
        if report.unmounted {
            print("unmounted \(id)")
        } else {
            let who = report.holders.isEmpty ? "" : " — \(report.holders.joined(separator: ", ")) has it open"
            print("stayed mounted \(id): \(report.message)\(who)")
        }
    }
    exit(0)

case "locations":
    let rows = try catalog.find(order: "path ASC", limit: 100_000)
    let tree = LocationTree.build(paths: rows.map(\.path), volumes: rows.map(\.volume))
    let expanded = Set(tree.index.keys)
    let visible = LocationTree.visible(roots: tree.roots, index: tree.index, expanded: expanded)
    for node in visible {
        let pad = String(repeating: "  ", count: node.depth)
        let name = node.depth == 0 ? node.name : node.name
        print("\(pad)\(name)  [\(node.subtotal)]" + (node.direct > 0 ? "  (\(node.direct) here)" : ""))
    }
    exit(0)

case "rotate":
    // Every numeric argument is a clip id, so a bulk correction from a filter is one command.
    let ids = args.dropFirst().compactMap { Int64($0) }
    guard !ids.isEmpty else {
        print("rotate <clipId> [<clipId> ...] [--left]   nudge posters a quarter turn")
        exit(2)
    }
    let turns = args.contains("--left") ? -1 : 1
    let thumbs = VaultPaths.posters
    for id in ids {
        let deg = try PosterStore.rotate(catalog: catalog, clipId: id, thumbsDir: thumbs, turns: turns)
        print("clip \(id) → \(deg)°")
    }
    exit(0)

case "posters":
    /* Posters through PosterGenerator — the path the app itself uses. `thumbs` is the older research
       route that shells out to a decoder binary; this one handles every kind the app can show. */
    let dir = URL(fileURLWithPath: NSString(string: arg("--thumbs") ?? VaultPaths.posters.path).expandingTildeInPath)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let maxWidth = arg("--width").flatMap(Int.init) ?? 960
    let wantIds: [Int64] = args.dropFirst().compactMap { Int64($0) }
    var rows = try catalog.find(order: "shot_at DESC", limit: 20_000)
    if !wantIds.isEmpty { rows = rows.filter { wantIds.contains($0.id) } }
    var made = 0, failed = 0, skipped = 0, offline = 0
    for c in rows where c.present {
        let target = PosterStore.posterURL(clipId: c.id, thumbsDir: dir)
        if FileManager.default.fileExists(atPath: target.path) { skipped += 1; continue }
        guard FileManager.default.fileExists(atPath: c.path) else { offline += 1; continue }
        let req = PosterGenerator.Request(clip: c, rotation: catalog.playbackRotation(for: c))
        switch PosterGenerator.render(req, to: target, maxWidth: maxWidth) {
        case .written: made += 1; print("  ok   \(c.id) \((c.path as NSString).lastPathComponent) [\(c.kind.rawValue)]")
        case let .failed(why): failed += 1; print("  fail \(c.id) \(why)")
        }
    }
    print("rendered \(made), already had one \(skipped), offline \(offline), failed \(failed) → \(dir.path)")
    exit(failed == 0 ? 0 : 1)

case "thumbs":
    // Poster-frame rendering: the remaining piece that needs pixel decode.
    let cacheDir = URL(fileURLWithPath: NSString(string: arg("--thumbs") ?? VaultPaths.posters.path).expandingTildeInPath)
    try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    // No absolute developer path: a build shared with anyone must not carry the author's home folder.
    // $MCDECODER wins, then the usual in-repo research build relative to this user's home.
    let decoder = ProcessInfo.processInfo.environment["MCDECODER"]
        ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/MCVault/research/motioncam-decoder/build/example").path
    guard FileManager.default.isExecutableFile(atPath: decoder) else {
        print("decoder not found at \(decoder) — set MCDECODER"); exit(2)
    }
    let clips = try catalog.find(limit: 10000)
    print("Rendering \(clips.count) poster frame(s) into \(cacheDir.path)")
    var n = 0
    for c in clips where c.present {
        n += 1
        let tmp = cacheDir.appendingPathComponent("tmp-\(n)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: decoder)
        p.arguments = [c.path, "-n", "1"]
        p.currentDirectoryURL = tmp
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let t0 = Date()
        do {
            try p.run(); p.waitUntilExit()
        } catch { print("  decode failed: \(error)"); continue }
        let dng = tmp.appendingPathComponent("frame_000000.dng")
        guard FileManager.default.fileExists(atPath: dng.path) else { print("  no DNG produced"); continue }
        let jpg = cacheDir.appendingPathComponent("\(c.id).jpg")
        let sips = Process()
        sips.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        sips.arguments = ["-s", "format", "jpeg", "-Z", "960", dng.path, "--out", jpg.path]
        sips.standardOutput = FileHandle.nullDevice
        sips.standardError = FileHandle.nullDevice
        try? sips.run(); sips.waitUntilExit()
        try? FileManager.default.removeItem(at: tmp)
        let ok = FileManager.default.fileExists(atPath: jpg.path)
        print(String(format: "  %@ %@  (%.2fs)", ok ? "✓" : "✗", (c.path as NSString).lastPathComponent, Date().timeIntervalSince(t0)))
    }

default:
    print("unknown command \(cmd)")
    exit(2)
}
