import AVFoundation
import Foundation
import MCRAWCore

/// `mcindex export`: a graded movie of a clip, as the app's Export makes it, and a check that the movie's
/// frames are the preview's frames.
enum ExportCommand {
    static let usage = """
        export <clip.mcraw|DirectLog .mov|clipId> [--preset share|edit|archive] [--size original|uhd|hd] [--frames N]
               [--stored] [grade flags as for `grade`] [--out file.mov] [--check N[,N…]]

          Writes <stem>_graded.mov beside the clip (or --out), through the grade at 65³.
          --frames N  stop after N frames (no sound); the whole clip otherwise
          --range A-B only frames A to B, both included, with their sound
          --check     decode those frames of the movie and compare them with the Metal preview of the same grade
        """

    static func run(_ args: [String], catalog: Catalog) throws {
        func arg(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let target = args.first, !target.hasPrefix("--") else { print(usage); exit(2) }
        var path = NSString(string: target).expandingTildeInPath
        var known: Clip?
        if let id = Int64(target) {
            known = try catalog.find(where: "id = \(id)", limit: 1).first
            guard let k = known else { throw GradeCommand.Failure("no clip \(id) in the catalogue") }
            path = k.path
        } else {
            known = try catalog.find(where: "path = '\(path.replacingOccurrences(of: "'", with: "''"))'", limit: 1).first
        }
        guard FileManager.default.fileExists(atPath: path) else { throw GradeCommand.Failure("missing: \(path)") }
        let input = try GradeCommand.logInput(path: path, known: known)
        let geo: (w: Int, h: Int, fps: Double, frames: Int, rotation: Int)
        if let k = known {
            geo = (k.width, k.height, k.fps ?? 24, k.numFrames, catalog.playbackRotation(for: k))
        } else {
            geo = try GradeCommand.probe(path: path, input: input)
        }

        var grade = Grade()
        if args.contains("--stored") {
            guard let k = known else { throw GradeCommand.Failure("--stored needs a catalogued clip") }
            grade = try catalog.grade(fingerprint: k.gradeKey) ?? Grade()
        }
        try GradeCommand.applyFlags(args, to: &grade)
        grade = grade.clamped()
        if grade.active.lookID != nil { print("note:   the stored grade names a look; the standard look is used here") }
        grade = grade.active
        grade.lookID = nil
        let colour = input == nil ? CameraColour.load(url: URL(fileURLWithPath: path)) : nil
        let (cube, local) = GradeRender.make(grade: grade, colour: colour, look: nil, size: GradeCube.finalSize, input: input)
        let film = GradeRender.film(grade: grade, colour: colour, input: input)

        let preset = GradedExport.Preset(rawValue: arg("--preset") ?? "share") ?? .share
        let size = GradedExport.Size(rawValue: arg("--size") ?? "original") ?? .original
        let limit = Int(arg("--frames") ?? "") ?? 0
        let out = arg("--out").map { URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath) }
            ?? GradedExport.outputURL(forClip: path)
        let ends = (arg("--range") ?? "").split(separator: "-").compactMap { Int($0) }
        let range = ends.count == 2 && ends[0] <= ends[1] ? ends[0] ... ends[1] : nil
        let total = limit > 0 ? min(limit, geo.frames) : range?.count ?? geo.frames
        print("clip:   \(path), \(geo.w)x\(geo.h) @ \(String(format: "%.3f", geo.fps)), \(geo.frames) frames, rotation \(geo.rotation)")
        print("grade:  \(grade.isDefault ? "as shot" : (try? grade.payload()) ?? "?")")
        print("export: \(preset.title) (\(preset.detail)), \(size.title), \(limit > 0 ? "\(limit) frames" : "whole clip")")

        var last = Date.distantPast
        let result = try GradedExport.run(
            .init(path: path, width: geo.w, height: geo.h, fps: geo.fps, frameCount: geo.frames, rotation: geo.rotation,
                  cube: cube, local: local, preset: preset, size: size, output: out, frameLimit: limit, input: input, film: film, range: range),
            progress: { n in
                if Date().timeIntervalSince(last) > 2 { last = Date(); print("        \(n)/\(total)") }
            })
        let bytes = (try? FileManager.default.attributesOfItem(atPath: result.url.path)[.size] as? Int) ?? 0
        print(String(format: "wrote:  %@\n        %dx%d, %d frames in %.1f s (%.1f fps), %.1f MB, %@",
                     result.url.path, result.width, result.height, result.frames, result.seconds,
                     Double(result.frames) / max(result.seconds, 1e-6), Double(bytes) / 1e6,
                     result.hasAudio ? "with sound" : "no sound"))
        try describe(result.url)

        if let list = arg("--check") {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-export-check-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work); LookTableCache.evict() }
            let cubeURL = work.appendingPathComponent("grade.cube")
            try cube.text().write(to: cubeURL, atomically: true, encoding: .utf8)
            let look = ResolvedLook(source: .user(id: "grade", cube: cubeURL), name: "Grade", local: local, film: film)
            let maxWidth = size == .original ? 0 : max(result.width, result.height) == result.width ? result.width : result.height
            for frame in list.split(separator: ",").compactMap({ Int($0) }) {
                let movie = try frameOf(result.url, index: frame, fps: geo.fps)
                let preview = try GradeCommand.render(path: path, geo: geo, frame: frame + (range?.lowerBound ?? 0), look: look,
                                                      maxWidth: size == .original ? 0 : maxWidth, input: input).image
                guard movie.width == preview.width, movie.height == preview.height else {
                    print("check:  frame \(frame): sizes differ, movie \(movie.width)x\(movie.height), preview \(preview.width)x\(preview.height)")
                    continue
                }
                let d = LookCheck.pixelDiff(movie, preview)
                print(String(format: "check:  frame %d vs preview: mean |diff| %.3f/255, max %.0f/255, >2 off %.3f%%, mean R %+.2f G %+.2f B %+.2f",
                             frame, d.meanAbs, d.maxAbs, d.over2 * 100, d.mean[0], d.mean[1], d.mean[2]))
                // The preview copies ffmpeg's rgb48 → bgra step, (v + 128) >> 8, which is v·256/255 rounded:
                // up to one level bright near white. The movie is quantised properly by the encoder.
                var fair = preview
                fair.px = preview.px.map { v in
                    let v16 = Double(Int(v * 255)) // the preview's 8-bit code
                    return (v16 * 256 / 257).rounded() / 255
                }
                let f = LookCheck.pixelDiff(movie, fair)
                print(String(format: "        without the preview's >>8 step: mean |diff| %.3f/255, max %.0f/255, >2 off %.3f%%, mean R %+.2f G %+.2f B %+.2f",
                             f.meanAbs, f.maxAbs, f.over2 * 100, f.mean[0], f.mean[1], f.mean[2]))
                // Averaged over 8×8 blocks codec noise cancels and only a shift in colour or level is left.
                let bm = LookCheck.pixelDiff(blocks(movie, 8), blocks(fair, 8))
                print(String(format: "        8×8 block means: mean |diff| %.3f/255, max %.1f/255, mean R %+.2f G %+.2f B %+.2f",
                             bm.meanAbs, bm.maxAbs, bm.mean[0], bm.mean[1], bm.mean[2]))
                let png = out.deletingPathExtension().path + "-f\(frame)-compare.png"
                try LookCheck.writePNG(GradeCommand.sideBySide(preview, movie), to: URL(fileURLWithPath: png))
                print("        \(png)  (left: preview, right: movie)")
            }
        }
    }

    static func blocks(_ img: LookCheck.Image, _ n: Int) -> LookCheck.Image {
        let w = img.width / n, h = img.height / n
        var px = [Double](repeating: 0, count: w * h * 3)
        for y in 0 ..< h * n { for x in 0 ..< w * n { for c in 0 ..< 3 {
            px[((y / n) * w + x / n) * 3 + c] += img.px[(y * img.width + x) * 3 + c] / Double(n * n)
        } } }
        return LookCheck.Image(width: w, height: h, px: px)
    }

    static func describe(_ url: URL) throws {
        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        var lines: [String] = []
        Task {
            let d = (try? await asset.load(.duration)) ?? .zero
            for t in (try? await asset.load(.tracks)) ?? [] {
                let fmts = (try? await t.load(.formatDescriptions)) ?? []
                for f in fmts {
                    let sub = CMFormatDescriptionGetMediaSubType(f)
                    let code = String(bytes: [24, 16, 8, 0].map { UInt8((sub >> $0) & 0xff) }, encoding: .ascii) ?? "?"
                    var extra = ""
                    if t.mediaType == .video {
                        let ext = CMFormatDescriptionGetExtensions(f) as? [String: Any] ?? [:]
                        let p = ext[kCVImageBufferColorPrimariesKey as String] as? String ?? "-"
                        let tf = ext[kCVImageBufferTransferFunctionKey as String] as? String ?? "-"
                        let m = ext[kCVImageBufferYCbCrMatrixKey as String] as? String ?? "-"
                        let depth = ext["BitsPerComponent"].map { "\($0)" } ?? "-"
                        extra = " primaries \(p), transfer \(tf), matrix \(m), bits \(depth)"
                    } else if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                        extra = " \(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch, \(asbd.mBitsPerChannel) bit"
                    }
                    lines.append("        track \(t.mediaType.rawValue) '\(code)'\(extra)")
                }
            }
            lines.insert(String(format: "        duration %.3f s", d.seconds), at: 0)
            sem.signal()
        }
        sem.wait()
        lines.forEach { print($0) }
    }

    /// Frame `index` of a movie as 8-bit RGB, YCbCr converted by VideoToolbox with the file's own matrix.
    static func frameOf(_ url: URL, index: Int, fps: Double) throws -> LookCheck.Image {
        let asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        var track: AVAssetTrack?
        Task { track = try? await asset.loadTracks(withMediaType: .video).first; sem.signal() }
        sem.wait()
        guard let track else { throw GradeCommand.Failure("no video track") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var i = 0
        while let sample = output.copyNextSampleBuffer() {
            defer { i += 1 }
            guard i == index, let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
            reader.cancelReading()
            return LookCheck.image(bgra: BGRA.read(pb), width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        }
        throw GradeCommand.Failure("the movie has no frame \(index)")
    }
}
