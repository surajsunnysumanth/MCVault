import Foundation
import MCRAWCore

/// `mcindex grade`: one frame of a clip, graded, through the real playback chain.
///
/// The grade compiles to one cube (`GradeCube`) and plays as the chain's look on the Metal path, the same
/// renderer and table the Develop viewer will use, so a still from here is what the app will show.
///
///   grade <clip.mcraw|DirectLog .mov|clipId> [--frame N] [--exposure EV] [--temperature K] [--tint T] [--contrast C]
///         [--highlights H] [--shadows S] [--neutralise 0..1] [--look file.cube [--look-output g24|709a|asis]]
///         [--strength 0..1] [--size 33|65] [--native] [--out file.png] [--compare] [--stored] [--save] [--reset]
enum GradeCommand {
    static let usage = """
        grade <clip.mcraw|DirectLog .mov|clipId> [--frame N] [--exposure EV] [--temperature K] [--tint T]
              [--contrast C] [--highlights H] [--shadows S] [--whites W] [--blacks B]
              [--saturation S] [--vibrance V] [--clarity C] [--base raw|standard] [--neutralise 0..1]
              [--look file.cube [--look-output g24|709a|asis]] [--strength 0..1]
              [--auto wb|exposure|all] [--grey x,y] [--size 33|65] [--native] [--out file.png] [--compare] [--stored] [--save] [--reset]

          Renders frame N (default: the middle) graded, through the app's Metal playback chain.
          --compare   also writes <out>-compare.png: the standard look and the grade side by side
          --native    full sensor resolution instead of the preview pane's width
          --auto      wb, exposure or all: what the Develop panel's Auto buttons set
          --grey      x,y (0…1, from the top left): balance so that spot is grey
          --global    Highlights and Shadows as global curves, no Clarity (the pointwise reference)
          --stored    start from the grade saved for this recording in the catalogue
          --save      store the resulting grade for this recording (catalogue clips only)
          --reset     remove the stored grade and exit
        """

    static func run(_ args: [String], catalog: Catalog) throws {
        func arg(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        func number(_ name: String) throws -> Double? {
            guard let raw = arg(name) else { return nil }
            guard let v = Double(raw), v.isFinite else { throw Failure("\(name) needs a number, got \(raw)") }
            return v
        }
        guard let target = args.first, !target.hasPrefix("--") else { print(usage); exit(2) }

        // The clip, and its geometry and rotation exactly as the app gets them.
        var path = NSString(string: target).expandingTildeInPath
        var known: Clip?
        if let id = Int64(target) {
            known = try catalog.find(where: "id = \(id)", limit: 1).first
            guard let k = known else { throw Failure("no clip \(id) in the catalogue") }
            path = k.path
        } else {
            known = try catalog.find(where: "path = '\(path.replacingOccurrences(of: "'", with: "''"))'", limit: 1).first
        }
        guard FileManager.default.fileExists(atPath: path) else { throw Failure("missing: \(path)") }
        let input = try logInput(path: path, known: known)
        let geo: (w: Int, h: Int, fps: Double, frames: Int, rotation: Int)
        if let k = known {
            geo = (k.width, k.height, k.fps ?? 24, k.numFrames, catalog.playbackRotation(for: k))
        } else {
            geo = try probe(path: path, input: input)
        }

        if args.contains("--reset") {
            guard let k = known else { throw Failure("--reset needs a catalogued clip") }
            try catalog.setGrade(nil, fingerprint: k.gradeKey)
            print("grade removed for \(URL(fileURLWithPath: path).lastPathComponent)")
            return
        }

        let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: path)) : nil

        // The grade: the stored one if asked, then each flag on top.
        var grade = Grade()
        if args.contains("--stored") {
            guard let k = known else { throw Failure("--stored needs a catalogued clip") }
            grade = try catalog.grade(fingerprint: k.gradeKey) ?? Grade()
        }
        try applyFlags(args, to: &grade)
        if args.contains("--auto") || args.contains("--grey") {
            let f = Int(arg("--frame") ?? "") ?? geo.frames / 2, tap = FrameTap()
            _ = try render(path: path, geo: geo, frame: f, look: .standard,
                           maxWidth: args.contains("--native") ? 0 : LiveFrameSource.previewMaxWidth, input: input, tap: tap)
            guard let sample = tap.sample() else { throw Failure("no frame to read") }
            let t = Date()
            let parts = arg("--auto") ?? ""
            var white: AutoGrade.White?
            if let at = arg("--grey")?.split(separator: ",").compactMap({ Double($0) }) {
                guard at.count == 2, let p = sample.average(at: at[0], at[1]) else { throw Failure("--grey needs x,y from 0 to 1") }
                white = try AutoGrade.white(grey: p, colour: colour, input: input)
            } else if ["wb", "all"].contains(parts) { white = try AutoGrade.white(of: sample, colour: colour, input: input) }
            if let white { grade.temperature = white.temperature; grade.tint = white.tint }
            if ["exposure", "all"].contains(parts) { grade.exposure = try AutoGrade.exposure(of: sample, grade: grade, colour: colour, input: input) }
            print(String(format: "auto:   %.0f K, tint %+.1f, %+.2f EV, from %d×%d samples in %.0f ms", grade.temperature ?? colour?.asShot.temperature ?? 6500,
                         grade.tint ?? colour?.asShot.tint ?? 0, grade.exposure, sample.width, sample.height, Date().timeIntervalSince(t) * 1000))
        }
        let asked = grade
        grade = grade.clamped()
        if asked != grade { print("note:   values outside their ranges were clamped") }

        // A look from a file goes through a scratch library (never ~/.mcvault/looks), as lookcheck does.
        var lookCube: CubeFile?
        var cleanup: () -> Void = {}
        defer { cleanup() }
        if let file = arg("--look") {
            let scratch = try LookCheck.scratchLook(NSString(string: file).expandingTildeInPath,
                                                    output: lookOutputEncoding(arg("--look-output")))
            cleanup = scratch.cleanup
            guard let url = scratch.resolved.cubeURL() else { throw Failure("look has no cube") }
            lookCube = try CubeFile.load(url)
            grade.lookID = scratch.look.id
            grade.finish = .look
        } else if grade.active.lookID != nil {
            print("note:   the stored grade names a look; pass --look <file.cube> to apply it (standard look used)")
        }

        let size = Int(arg("--size") ?? "") ?? GradeCube.finalSize
        guard CubeFile.sizeRange.contains(size) else { throw Failure("--size must be 2…129") }
        let t0 = Date()
        // `--global`: the pointwise reference, Highlights and Shadows as curves and no Clarity.
        let global = args.contains("--global")
        let (cube, local) = global
            ? (GradeCube.build(grade: grade, colour: colour, look: lookCube, size: size, input: input), nil)
            : GradeRender.make(grade: grade, colour: colour, look: lookCube, size: size, input: input)
        let buildMs = Date().timeIntervalSince(t0) * 1000

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-grade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let previous = cleanup
        cleanup = { previous(); try? FileManager.default.removeItem(at: work); LookTableCache.evict() }
        let cubeURL = work.appendingPathComponent("grade.cube")
        try cube.text().write(to: cubeURL, atomically: true, encoding: .utf8)
        let graded = ResolvedLook(source: .user(id: "grade", cube: cubeURL), name: "Grade", local: local, film: GradeRender.film(grade: grade, colour: colour, size: size, input: input))

        let frame = Int(arg("--frame") ?? "") ?? geo.frames / 2
        guard frame >= 0, geo.frames == 0 || frame < geo.frames else {
            throw Failure("frame \(frame) is outside 0…\(geo.frames - 1)")
        }
        let maxWidth = args.contains("--native") ? 0 : LiveFrameSource.previewMaxWidth

        let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        print("clip:   \(path)\(known.map { "  (catalogue id \($0.id))" } ?? "  (not catalogued)")")
        print("        \(geo.w)x\(geo.h), frame \(frame) of \(geo.frames), rotation \(geo.rotation)")
        if let colour {
            print(String(format: "white:  as shot %.0f K, tint %+.1f%@", colour.asShot.temperature, colour.asShot.tint,
                         grade.temperature == nil && grade.tint == nil ? "" :
                            String(format: "  ->  %.0f K, tint %+.1f", grade.temperature ?? colour.asShot.temperature,
                                   grade.tint ?? colour.asShot.tint)))
        } else {
            print("white:  no camera profile in this clip; temperature shifts from a nominal 6500 K, clipped highlights untouched")
        }
        print(String(format: "grade:  exposure %+.2f EV, contrast %+.0f, highlights %+.0f, shadows %+.0f, neutralise %.2f%@",
                     grade.exposure, grade.contrast, grade.highlights, grade.shadows, grade.neutraliseClipped,
                     lookCube == nil ? "" : String(format: ", look at %.0f%%", grade.lookStrength * 100)))
        print(String(format: "cube:   %d³ built in %.1f ms; base %@, clarity %+.0f, %@", size, buildMs,
                     grade.base.rawValue, grade.clarity,
                     global ? "global tone (reference)" : (local == nil ? "no local stage" : "local stage on the GPU")))

        let after = try render(path: path, geo: geo, frame: frame, look: graded, maxWidth: maxWidth, input: input)
        let out = URL(fileURLWithPath: NSString(string: arg("--out") ?? "grade-\(name)-f\(frame).png").expandingTildeInPath)
        try LookCheck.writePNG(after.image, to: out)
        let wh = LookCheck.whites(after.image)
        print("render: \(after.image.width)x\(after.image.height), \(after.ran.rawValue)"
              + String(format: "; %.3f%% of pixels with a channel at 255", wh.anyChannel * 100))
        print("wrote:  \(out.path)")

        if args.contains("--compare") {
            let before = try render(path: path, geo: geo, frame: frame, look: .standard, maxWidth: maxWidth, input: input)
            let pair = sideBySide(before.image, after.image)
            let compare = out.deletingPathExtension().path + "-compare.png"
            try LookCheck.writePNG(pair, to: URL(fileURLWithPath: compare))
            print("wrote:  \(compare)  (left: standard look, right: grade)")
            let d = LookCheck.pixelDiff(after.image, before.image)
            print(String(format: "change: mean |diff| %.3f/255, max %.0f/255, mean R %+.2f G %+.2f B %+.2f",
                         d.meanAbs, d.maxAbs, d.mean[0], d.mean[1], d.mean[2]))
        }

        if args.contains("--save") {
            guard let k = known else { throw Failure("--save needs a catalogued clip") }
            var stored = grade
            if lookCube == nil, args.contains("--stored") == false { stored.lookID = nil; if stored.finish == .look { stored.finish = nil } }
            try catalog.setGrade(stored, fingerprint: k.gradeKey)
            print(stored.isDefault ? "saved:  default grade (nothing stored)" : "saved:  grade stored for this recording")
        }
    }

    /// The slider flags, on top of whatever grade is given.
    static func applyFlags(_ args: [String], to grade: inout Grade) throws {
        func number(_ name: String) throws -> Double? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            guard let v = Double(args[i + 1]), v.isFinite else { throw Failure("\(name) needs a number, got \(args[i + 1])") }
            return v
        }
        let keys: [(String, WritableKeyPath<Grade, Double>)] = [
            ("--exposure", \.exposure), ("--contrast", \.contrast), ("--highlights", \.highlights),
            ("--shadows", \.shadows), ("--whites", \.whites), ("--blacks", \.blacks),
            ("--saturation", \.saturation), ("--vibrance", \.vibrance), ("--clarity", \.clarity),
            ("--neutralise", \.neutraliseClipped), ("--strength", \.lookStrength)]
        for (flag, key) in keys { if let v = try number(flag) { grade[keyPath: key] = v } }
        if let v = try number("--temperature") { grade.temperature = v }
        if let v = try number("--tint") { grade.tint = v }
        if let i = args.firstIndex(of: "--base"), i + 1 < args.count {
            guard let b = Grade.Base(rawValue: args[i + 1]) else { throw Failure("--base is raw or standard") }
            grade.base = b
        }
        // --film "Kodak Portra 400" [--print NAME] [--format 16mm] [--film-exposure EV] [--print-exposure EV] [--push STOPS]
        //        [--halation 1] [--grain 1] [--diffusion 0.5]
        func text(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let name = text("--film") {
            guard let c = FilmPlugin.load().catalogue else { throw Failure("Spektrafilm: \(FilmPlugin.status)") }
            let all = FilmCatalogue.Shelf.allCases.flatMap { c.films(on: $0) }
            guard var film = all.first(where: { $0.stock == name }) else { throw Failure("no film “\(name)”. There are: " + all.map(\.stock).joined(separator: ", ")) }
            if let p = text("--print") { film.print = p }
            if let f = text("--format") { film.format = f }
            film.exposure = try number("--film-exposure") ?? 0
            film.printExposure = try number("--print-exposure") ?? 0
            film.push = try number("--push") ?? 0
            if let v = try number("--halation") { film.halation = true; film.halationAmount = v }
            if let v = try number("--grain") { film.grain = true; film.grainAmount = v }
            if let v = try number("--diffusion") { film.diffusion = true; film.diffusionAmount = v }
            if let missing = c.missing(from: film) { throw Failure("Spektrafilm \(c.version) has no \(missing)") }
            grade.film = film
            grade.finish = .film
        }
    }

    typealias Geometry = (w: Int, h: Int, fps: Double, frames: Int, rotation: Int)

    /// The log a DirectLog movie was recorded in; nil for a raw clip. Anything else cannot be graded.
    static func logInput(path: String, known: Clip?) throws -> DirectLogCST.Profile? {
        let name = (path as NSString).lastPathComponent
        if path.lowercased().hasSuffix(".mcraw") || MotionCamMovie.rawStem(filename: name) != nil { return nil }
        let clip = known ?? (try? Scanner.indexOne(url: URL(fileURLWithPath: path)))?.clip
        guard let p = clip.map(\.logProfile) ?? DirectLogCST.profile(filename: name, colorSpace: nil, transfer: nil) else {
            throw Failure("\(name) is neither MotionCam raw nor a movie in ARRI LogC3 or LogC4, Panasonic V-Log, Sony S-Log3 (with its gamut), Apple Log or Samsung Log")
        }
        return p
    }

    static func probe(path: String, input: DirectLogCST.Profile?) throws -> Geometry {
        if input != nil {
            let f = try DirectLog.probe(url: URL(fileURLWithPath: path))
            return (f.width, f.height, f.fps ?? 24, f.frames, f.rotation)
        }
        let p = try LiveFrameSource.probe(path: path)
        return (p.width, p.height, p.fps, p.frames, 0)
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    static func lookOutputEncoding(_ s: String?) -> DisplayEncoding? {
        switch s?.lowercased() {
        case nil: return nil
        case "g24", "2.4", "rec709g24": return .rec709Gamma24
        case "709a", "rec709a": return .rec709A
        case "asis", "as-is": return .asIs
        default: return nil
        }
    }

    /// One frame through `LiveFrameSource` on the Metal path, seeking straight to it.
    static func render(path: String, geo: (w: Int, h: Int, fps: Double, frames: Int, rotation: Int), frame: Int,
                       look: ResolvedLook, maxWidth: Int, input: DirectLogCST.Profile? = nil,
                       tap: FrameTap? = nil) throws -> (image: LookCheck.Image, ran: LiveFrameSource.Renderer) {
        let src = LiveFrameSource()
        src.renderer = .metal
        src.tap = tap
        let lock = NSLock()
        var captured: Data?
        var done = false
        let keep = { (bytes: () -> Data) in
            lock.lock(); defer { lock.unlock() }
            if captured == nil { captured = bytes() }
            done = true
        }
        src.onFrame = { ptr, bytes in keep { Data(bytes: ptr, count: bytes) } }
        src.onPixelBuffer = { pb in keep { BGRA.read(pb) } }
        src.onEnd = { lock.lock(); done = true; lock.unlock() }
        src.onError = { m in lock.lock(); done = true; lock.unlock(); FileHandle.standardError.write(Data("live: \(m)\n".utf8)) }
        try src.start(path: path, width: geo.w, height: geo.h, fps: geo.fps, rotationDegrees: geo.rotation,
                      maxWidth: maxWidth, frameCount: 0, look: look, startFrame: frame, input: input)
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            lock.lock(); let finished = done; lock.unlock()
            if finished { break }
            usleep(20_000)
        }
        src.stop()
        lock.lock(); defer { lock.unlock() }
        guard let data = captured, let g = src.geometry else { throw Failure("frame \(frame) not decoded; \(src.lastLog)") }
        return (LookCheck.image(bgra: data, width: g.width, height: g.height), src.activeRenderer)
    }

    static func sideBySide(_ a: LookCheck.Image, _ b: LookCheck.Image) -> LookCheck.Image {
        let gap = 8, h = max(a.height, b.height), w = a.width + gap + b.width
        var px = [Double](repeating: 0, count: w * h * 3)
        for (img, x0) in [(a, 0), (b, a.width + gap)] {
            for y in 0 ..< img.height {
                for x in 0 ..< img.width {
                    for c in 0 ..< 3 { px[(y * w + x0 + x) * 3 + c] = img.px[(y * img.width + x) * 3 + c] }
                }
            }
        }
        return LookCheck.Image(width: w, height: h, px: px)
    }
}
