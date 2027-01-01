import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One frame saved as files: the picture as it looks on screen, the raw frame, or both.
///
/// A DNG holds sensor data, so it can carry white balance and exposure but never a film. The picture is what shows one.
public enum StillExport {
    public enum Picture: String, CaseIterable, Sendable { case jpg, png }

    /// What a still is saved as. Kept with the export folders, so `mcindex` does the same as the app. Never nothing at all.
    public struct Choice: Equatable, Sendable {
        public var picture: Picture?
        public var dng: Bool
        public init(picture: Picture? = .jpg, dng: Bool = true) { self.picture = picture; self.dng = dng }

        public static func stored() -> Choice {
            let json = ExportLocations.settings
            let name = json["stillPicture"] as? String
            let choice = Choice(picture: name == nil ? .jpg : Picture(rawValue: name!), dng: json["stillDNG"] as? Bool ?? true)
            return choice.picture == nil && !choice.dng ? Choice() : choice
        }
        public func store() {
            ExportLocations.change { $0["stillPicture"] = picture?.rawValue ?? "none"; $0["stillDNG"] = dng }
        }
    }

    /// Where each file of a still goes: `<clip>_<frame>`, in a folder for each kind.
    /// The same number on both when that name is taken, so a second grade of a frame never replaces the first.
    /// `frame` counts from 1, as on the DNG mount.
    public static func outputs(clipPath: String, frame: Int, choice: Choice) -> [String: URL] {
        let folder = ExportLocations.directory(for: .still, clipPath: clipPath).url
        let kinds = [choice.picture?.rawValue, choice.dng ? "dng" : nil].compactMap { $0 }
        let stem = URL(fileURLWithPath: clipPath).deletingPathExtension().lastPathComponent + String(format: "_%04d", frame)
        func files(_ name: String) -> [String: URL] {
            Dictionary(uniqueKeysWithValues: kinds.map { kind in
                (kind, folder.appendingPathComponent(kind.uppercased(), isDirectory: true).appendingPathComponent("\(name).\(kind)"))
            })
        }
        var out = files(stem), n = 2
        while out.values.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) { out = files("\(stem) \(n)"); n += 1 }
        return out
    }

    /// The whole frame through the grade, and the film if there is one, at full resolution. `index` counts from 0.
    /// `request` is the one a graded movie would use; its codec, range and output are not.
    public static func picture(_ r: GradedExport.Request, index: Int) throws -> CGImage {
        let engine = r.input == nil ? LiveFrameSource.mcraw4vulkan : Tool.locate("ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: engine) else {
            throw GradedExport.Failure.setup(r.input == nil ? "mcraw4vulkan is not installed" : Toolkit.needsFFmpeg)
        }
        let (w, h) = GradedExport.outputSize(width: r.width, height: r.height, rotation: r.rotation, size: .original)
        let renderer: MetalFrameRenderer, slot: MetalFrameRenderer.Slot
        do {
            renderer = try MetalFrameRenderer(sourceWidth: r.width, sourceHeight: r.height, outWidth: w, outHeight: h, rotation: r.rotation,
                                              table: r.cube, analytic: false, output: .half16, local: r.local, input: r.input, film: r.film)
            renderer.filmEngine = .exports
            renderer.filmIsRequired = true
            slot = try renderer.makeSlot()
        } catch { throw GradedExport.Failure.setup("\(error)") }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-still-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let decoder = Process(), link = Pipe(), said = Pipe(), tail = LiveFrameSource.StderrTail()
        let jumps = r.input != nil || index == 0 || LiveFrameSource.startsAnywhere
        decoder.executableURL = URL(fileURLWithPath: engine)
        decoder.arguments = r.input == nil ? ["pipe", "--gpu"] + (jumps && index > 0 ? ["--start-frame", "\(index)"] : []) + [r.path]
            : MovieDecode.frameArguments(path: r.path, width: r.width, height: r.height, fps: r.fps > 1 ? r.fps : 24, startFrame: index, count: 1)
        decoder.currentDirectoryURL = work
        decoder.standardInput = FileHandle.nullDevice
        decoder.standardOutput = link
        decoder.standardError = said
        tail.attach(said)
        do { try decoder.run() } catch { throw GradedExport.Failure.setup("could not start the decoder: \(error)") }
        defer { if decoder.isRunning { decoder.terminate() }; decoder.waitUntilExit() }
        for _ in 0 ... (jumps ? 0 : index) {
            guard LiveFrameSource.readFully(link.fileHandleForReading.fileDescriptor, into: slot.bytes, count: renderer.frameBytes) else {
                usleep(300_000)
                throw GradedExport.Failure.decoder(DecoderFailure.explanation(stderr: tail.value))
            }
        }
        let drawn: CVPixelBuffer
        do { drawn = try renderer.render(slot, frame: index).wait() }
        catch let problem as FilmPlugin.Problem { throw GradedExport.Failure.film(problem, frame: 0) }
        catch { throw GradedExport.Failure.writer("GPU: \(error)") }
        guard let image = image(drawn) else { throw GradedExport.Failure.writer("no memory for the picture") }
        return image
    }

    /// 16 bits a channel. Tagged sRGB because that is how the player's own frames reach the screen: the two look the same.
    static func image(_ pb: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_64RGBAHalf, let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        var data = Data(count: w * h * 6)
        data.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            nonisolated(unsafe) let to = out.bindMemory(to: UInt16.self).baseAddress!
            nonisolated(unsafe) let from = base
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let source = from.advanced(by: y * row).assumingMemoryBound(to: Float16.self), line = to + y * w * 3
                for x in 0 ..< w {
                    for c in 0 ..< 3 {
                        let v = Float(source[x * 4 + c])
                        line[x * 3 + c] = v > 0 ? UInt16((min(v, 1) * 65535).rounded()) : 0     // not a number is black
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 48, bytesPerRow: w * 6, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes it under a hidden name first, so a half-written file never looks like a finished one.
    public static func write(_ image: CGImage, as kind: Picture, to url: URL) throws {
        let fm = FileManager.default, partial = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).partial")
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: partial) }
        let type = (kind == .jpg ? UTType.jpeg : .png).identifier as CFString
        guard let file = CGImageDestinationCreateWithURL(partial as CFURL, type, 1, nil) else {
            throw GradedExport.Failure.writer("\(url.path) could not be written")
        }
        CGImageDestinationAddImage(file, image, kind == .jpg ? [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary : nil)
        guard CGImageDestinationFinalize(file) else { throw GradedExport.Failure.writer("\(url.path) could not be written") }
        try fm.moveItem(at: partial, to: url)
    }

    public struct Saved: Sendable {
        public var files: [URL] = []
        /// What went into the DNG, when there is one and the grade changed it.
        public var dngGrade: DNGGrade.Summary?
        /// Why a file is missing. The other one is saved all the same.
        public var problems: [String] = []
        /// The DNG cannot show the film the picture has.
        public var filmOnlyInPicture = false
    }

    /// Saves the frame as `choice` says. `request` is nil for a clip that has no picture to develop here.
    public static func save(clipID: Int64, path: String, index: Int, grade: Grade, request: GradedExport.Request, choice: Choice,
                            catalog: Catalog? = nil) -> Saved {
        var choice = choice
        if request.input != nil { choice = Choice(picture: choice.picture ?? .jpg, dng: false) }      // a log movie has no raw frame
        let to = outputs(clipPath: path, frame: index + 1, choice: choice)
        var saved = Saved()
        if let kind = choice.picture, let url = to[kind.rawValue] {
            do { try write(picture(request, index: index), as: kind, to: url); saved.files.append(url) }
            catch { saved.problems.append("\(kind.rawValue.uppercased()): \(error.localizedDescription)") }
        }
        if let url = to["dng"] {
            do {
                _ = try DNGExport.export(clipID: clipID, path: path, frame: index + 1, destination: url, catalog: catalog)
                saved.files.append(url)
                if !grade.isDefault { saved.dngGrade = try DNGGrade.apply(grade, to: url) }
            } catch { saved.problems.append("DNG: \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        }
        saved.filmOnlyInPicture = request.film != nil && choice.dng
        return saved
    }
}
