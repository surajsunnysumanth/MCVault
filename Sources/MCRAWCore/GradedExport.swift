import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

/// A graded movie of a MotionCam raw clip: the decoder's frames through the grade cube on the GPU, into
/// VideoToolbox, with the clip's sound. No ffmpeg.
///
///     mcraw4vulkan pipe --gpu → MetalFrameRenderer (65³ cube, half-float out) → AVAssetWriter
///     → the decoder's audio WAV muxed in (it writes it as it finishes) → <stem>_graded.mov
///
/// The renderer is the preview's own shader with the 8-bit quantisation left out, so frame N of an export
/// is the frame the expanded player shows, at the encoder's bit depth. Rotation and scaling are the
/// preview's too. The source is never touched, an existing file is never overwritten, and a cancelled or
/// failed export leaves nothing behind.
public enum GradedExport {
    public enum Preset: String, CaseIterable, Codable, Sendable, Identifiable {
        case share, edit, archive
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .share: return "Share"
            case .edit: return "Edit"
            case .archive: return "Archive"
            }
        }

        public var detail: String {
            switch self {
            case .share: return "HEVC 10-bit · for YouTube, Instagram or messaging"
            case .edit: return "ProRes 422 HQ · for Final Cut or Premiere"
            case .archive: return "ProRes 4444 · full quality"
            }
        }

        var codec: AVVideoCodecType {
            switch self {
            case .share: return .hevc
            case .edit: return .proRes422HQ
            case .archive: return .proRes4444
            }
        }
    }

    public enum Size: String, CaseIterable, Codable, Sendable, Identifiable {
        case original, uhd, hd
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .original: return "Original"
            case .uhd: return "4K"
            case .hd: return "1080p"
            }
        }
        /// The longest side, in pixels; 0 keeps the clip's size.
        var longSide: Int {
            switch self {
            case .original: return 0
            case .uhd: return 3840
            case .hd: return 1920
            }
        }
    }

    public struct Request: Sendable {
        public var path: String
        public var width: Int
        public var height: Int
        public var fps: Double
        /// The clip's frame count, for progress; 0 when unknown.
        public var frameCount: Int
        /// Clockwise degrees, as the catalogue stores it.
        public var rotation: Int
        public var cube: CubeFile
        /// The grade's regional stage (`GradeRender.make`), run ahead of `cube`.
        public var local: LocalTone?
        /// The film the clip is seen through (`GradeRender.film`). An export never leaves it out: without the plug-in it fails.
        public var film: FilmPass?
        public var preset: Preset
        public var size: Size
        public var output: URL
        /// Stop after this many frames (tests); 0 is the whole clip, with its sound.
        public var frameLimit: Int
        /// Only these frames, with their sound; nil is the whole clip.
        public var range: ClosedRange<Int>?
        /// A DirectLog movie's log (`cube` and `local` built for it); nil is a raw container.
        public var input: DirectLogCST.Profile?

        public init(path: String, width: Int, height: Int, fps: Double, frameCount: Int, rotation: Int,
                    cube: CubeFile, local: LocalTone? = nil, preset: Preset, size: Size = .original, output: URL,
                    frameLimit: Int = 0, input: DirectLogCST.Profile? = nil, film: FilmPass? = nil,
                    range: ClosedRange<Int>? = nil) {
            self.range = range
            self.film = film
            self.input = input
            self.local = local
            self.path = path; self.width = width; self.height = height; self.fps = fps
            self.frameCount = frameCount; self.rotation = rotation; self.cube = cube; self.preset = preset
            self.size = size; self.output = output; self.frameLimit = frameLimit
        }
    }

    public struct Result: Sendable {
        public let url: URL
        public let frames: Int
        public let width: Int
        public let height: Int
        public let seconds: Double
        public let hasAudio: Bool
    }

    public enum Failure: LocalizedError {
        case cancelled, decoder(String), writer(String), setup(String), film(FilmPlugin.Problem, frame: Int)
        public var errorDescription: String? {
            switch self {
            case .cancelled: return "Export stopped"
            case .decoder(let m): return m
            case .writer(let m): return "The encoder failed: \(m)"
            case .film(let p, let n): return (p.errorDescription ?? "") + (n > 0 ? ". It drew \(n) frames, and nothing was kept" : "")
            case .setup(let m): return "Could not start the export: \(m)"
            }
        }
    }

    /// `<stem>_graded.mov` in the folder chosen in Settings (else beside the clip), or `<stem>_graded 2.mov`
    /// and so on: never an existing file.
    public static func outputURL(forClip path: String) -> URL {
        let src = URL(fileURLWithPath: path)
        let dir = ExportLocations.directory(for: .movie, clipPath: path).url
        let stem = src.deletingPathExtension().lastPathComponent + "_graded"
        var url = dir.appendingPathComponent(stem + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(stem) \(n).mov")
            n += 1
        }
        return url
    }

    /// The upright output size: rotated, scaled so the long side fits `size`, even.
    public static func outputSize(width: Int, height: Int, rotation: Int, size: Size) -> (Int, Int) {
        let rot = ((rotation % 360) + 360) % 360
        let swap = rot == 90 || rot == 270
        let w = swap ? height : width, h = swap ? width : height
        let scale = size.longSide <= 0 ? 1.0 : min(1.0, Double(size.longSide) / Double(max(w, h)))
        return (max(2, Int((Double(w) * scale).rounded()) & ~1), max(2, Int((Double(h) * scale).rounded()) & ~1))
    }

    /// Runs the export on the calling thread. `progress` gets the frames written so far.
    public static func run(_ r: Request, progress: (Int) -> Void = { _ in },
                           isCancelled: () -> Bool = { false }) throws -> Result {
        let t0 = Date()
        let fm = FileManager.default
        let engine = r.input == nil ? LiveFrameSource.mcraw4vulkan : Tool.locate("ffmpeg")
        guard fm.isExecutableFile(atPath: engine) else {
            throw Failure.setup(r.input == nil ? "mcraw4vulkan is not installed" : Toolkit.needsFFmpeg)
        }
        guard !fm.fileExists(atPath: r.output.path) else { throw Failure.setup("\(r.output.lastPathComponent) already exists") }

        let (outW, outH) = outputSize(width: r.width, height: r.height, rotation: r.rotation, size: r.size)
        let renderer: MetalFrameRenderer
        let slots: [MetalFrameRenderer.Slot]
        do {
            renderer = try MetalFrameRenderer(sourceWidth: r.width, sourceHeight: r.height, outWidth: outW,
                                              outHeight: outH, rotation: r.rotation, table: r.cube,
                                              analytic: false, output: .half16, local: r.local, input: r.input, film: r.film)
            renderer.filmEngine = .exports
            renderer.filmIsRequired = true
            slots = try (0 ..< 2).map { _ in try renderer.makeSlot() }
        } catch { throw Failure.setup("\(error)") }

        // The movie is written beside the destination under a hidden name and renamed when complete, so a
        // half-written export never looks like a finished one.
        let dir = r.output.deletingLastPathComponent()
        let partial = dir.appendingPathComponent(".\(r.output.deletingPathExtension().lastPathComponent).partial.mov")
        try? fm.removeItem(at: partial)
        let work = fm.temporaryDirectory.appendingPathComponent("mcvault-export-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        var keepPartial = false
        defer {
            try? fm.removeItem(at: work)
            if !keepPartial { try? fm.removeItem(at: partial) }
        }

        // Writer.
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: partial, fileType: .mov) } catch { throw Failure.writer("\(error)") }
        let fps = r.fps > 1 ? r.fps : 24
        var settings: [String: Any] = [
            AVVideoCodecKey: r.preset.codec, AVVideoWidthKey: outW, AVVideoHeightKey: outH,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ]
        if r.preset == .share {
            // About 0.15 bits a pixel: 36 Mb/s at 3648×2736 24p, 7.5 Mb/s at 1080p.
            let bits = max(8_000_000, Int(Double(outW * outH) * fps * 0.15))
            settings[AVVideoCompressionPropertiesKey] = [
                kVTCompressionPropertyKey_ProfileLevel as String: kVTProfileLevel_HEVC_Main10_AutoLevel,
                AVVideoAverageBitRateKey: bits,
                AVVideoExpectedSourceFrameRateKey: fps,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw Failure.writer("this Mac cannot encode \(r.preset.title)") }
        writer.add(input)
        guard writer.startWriting() else { throw Failure.writer(writer.error.map { "\($0)" } ?? "could not start") }
        writer.startSession(atSourceTime: .zero)

        // Decoder.
        let decoder = Process()
        decoder.executableURL = URL(fileURLWithPath: engine)
        // The first frame wanted, and how many from there (0: to the end).
        let first = r.range?.lowerBound ?? 0
        let wanted = [r.frameLimit, r.range?.count ?? 0].filter { $0 > 0 }.min() ?? 0
        let jumps = r.input != nil || first == 0 || LiveFrameSource.startsAnywhere
        decoder.arguments = r.input == nil ? ["pipe", "--gpu"] + (jumps && first > 0 ? ["--start-frame", "\(first)"] : []) + [r.path]
            : MovieDecode.frameArguments(path: r.path, width: r.width, height: r.height, fps: fps, startFrame: first, count: wanted)
        decoder.currentDirectoryURL = work   // its audio WAV lands here
        let link = Pipe()
        decoder.standardOutput = link
        let errPipe = Pipe()
        decoder.standardError = errPipe
        let tail = LiveFrameSource.StderrTail()
        tail.attach(errPipe)
        do { try decoder.run() } catch {
            writer.cancelWriting()
            throw Failure.setup("could not start the decoder: \(error)")
        }
        var decoderDone = false
        defer { if !decoderDone, decoder.isRunning { decoder.terminate(); decoder.waitUntilExit() } }

        let fd = link.fileHandleForReading.fileDescriptor
        var written = 0
        var failure: Failure?
        // A decoder that cannot begin there starts at the top: the frames before are read and dropped.
        for _ in 0 ..< (jumps ? 0 : first) {
            if isCancelled() { throw Failure.cancelled }
            guard LiveFrameSource.readFully(fd, into: slots[0].bytes, count: renderer.frameBytes) else { break }
        }
        while wanted <= 0 || written < wanted {
            if isCancelled() { failure = .cancelled; break }
            let slot = slots[written % slots.count]
            guard LiveFrameSource.readFully(fd, into: slot.bytes, count: renderer.frameBytes) else { break }
            let pb: CVPixelBuffer
            do { pb = try renderer.render(slot, frame: first + written).wait() }
            catch let problem as FilmPlugin.Problem { failure = .film(problem, frame: written); break }
            catch { failure = .writer("GPU: \(error)"); break }
            while !input.isReadyForMoreMediaData {
                if isCancelled() || writer.status == .failed { break }
                usleep(1000)
            }
            if isCancelled() { failure = .cancelled; break }
            guard adaptor.append(pb, withPresentationTime: FrameTiming.presentationTime(frameIndex: written, fps: fps)) else {
                failure = .writer(writer.error.map { "\($0.localizedDescription)" } ?? "frame \(written) refused")
                break
            }
            written += 1
            progress(written)
        }
        withExtendedLifetime(slots) {}

        if failure == nil, written == 0 {
            usleep(300_000)
            failure = .decoder(DecoderFailure.explanation(stderr: tail.value))
        }
        if let failure {
            writer.cancelWriting()
            throw failure
        }

        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            throw Failure.writer(writer.error.map { "\($0.localizedDescription)" } ?? "status \(writer.status.rawValue)")
        }

        // The decoder writes the clip's sound after its last frame: give it time, then take it if it came.
        var wav: URL?
        if r.frameLimit <= 0, r.input != nil {
            let clean = work.appendingPathComponent("sound.wav")
            if MovieDecode.extractSound(path: r.path, bits: 24, part: r.range.map { Double($0.lowerBound) / fps ... Double($0.upperBound + 1) / fps }, to: clean) {
                wav = r.preset == .share ? ((try? aac(from: clean, in: work)) ?? clean) : clean
            }
        } else if r.frameLimit <= 0, let range = r.range {
            decoder.terminate()
            decoder.waitUntilExit()
            decoderDone = true
            if isCancelled() { throw Failure.cancelled }
            if let pcm = PCMAudio.ofRaw(path: r.path, frames: r.frameCount)?.part(range, fps: fps), pcm.frameCount > 0 {
                let clean = work.appendingPathComponent("sound.wav")
                if (try? pcm.wavData().write(to: clean)) != nil {
                    wav = r.preset == .share ? ((try? aac(from: clean, in: work)) ?? clean) : clean
                }
            }
        } else if r.frameLimit <= 0 {
            let deadline = Date().addingTimeInterval(60)
            while decoder.isRunning, Date() < deadline {
                if isCancelled() { throw Failure.cancelled }
                usleep(50_000)
            }
            if !decoder.isRunning {
                decoderDone = true
                if let raw = PCMAudio.sidecar(in: work), let pcm = try? PCMAudio.load(raw), pcm.frameCount > 0 {
                    let clean = work.appendingPathComponent("sound.wav")
                    if (try? pcm.wavData().write(to: clean)) != nil {
                        // Share goes to sites and phones: AAC, which every one of them takes. ProRes keeps PCM.
                        wav = r.preset == .share ? ((try? aac(from: clean, in: work)) ?? clean) : clean
                    }
                }
            }
        }

        var hasAudio = false
        if let wav {
            try mux(video: partial, audio: wav, into: r.output)
            hasAudio = true
        } else {
            do { try fm.moveItem(at: partial, to: r.output) } catch { throw Failure.writer("\(error)") }
            keepPartial = true   // moved: nothing left to remove
        }
        return Result(url: r.output, frames: written, width: outW, height: outH,
                      seconds: Date().timeIntervalSince(t0), hasAudio: hasAudio)
    }

    /// The WAV as AAC in an .m4a, 256 kb/s for stereo.
    static func aac(from wav: URL, in work: URL) throws -> URL {
        let out = work.appendingPathComponent("sound.m4a")
        let asset = AVURLAsset(url: wav)
        let sem = DispatchSemaphore(value: 0)
        var track: AVAssetTrack?
        var channels = 2, rate = 48000.0
        Task {
            track = try? await asset.loadTracks(withMediaType: .audio).first
            if let t = track, let f = try? await t.load(.formatDescriptions).first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                channels = Int(asbd.mChannelsPerFrame); rate = asbd.mSampleRate
            }
            sem.signal()
        }
        sem.wait()
        guard let track else { throw Failure.writer("no sound in the WAV") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: out, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: min(2, max(1, channels)),
            AVSampleRateKey: rate, AVEncoderBitRateKey: channels > 1 ? 256_000 : 128_000])
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw Failure.writer("AAC: could not start") }
        writer.startSession(atSourceTime: .zero)
        while let sample = output.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData { usleep(1000) }
            guard input.append(sample) else { throw Failure.writer("AAC: \(writer.error.map { "\($0)" } ?? "append")") }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw Failure.writer("AAC: \(writer.error.map { "\($0)" } ?? "finish")") }
        return out
    }

    /// Video passed through untouched, the sound alongside, trimmed to the picture.
    static func mux(video: URL, audio: URL, into out: URL) throws {
        let comp = AVMutableComposition()
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        let sem = DispatchSemaphore(value: 0)
        var tracks: (AVAssetTrack?, AVAssetTrack?, CMTime) = (nil, nil, .zero)
        Task {
            let vt = try? await v.loadTracks(withMediaType: .video).first
            let at = try? await a.loadTracks(withMediaType: .audio).first
            let d = (try? await v.load(.duration)) ?? .zero
            tracks = (vt, at, d)
            sem.signal()
        }
        sem.wait()
        guard let vt = tracks.0, let at = tracks.1 else { throw Failure.writer("could not read the parts to mux") }
        let range = CMTimeRange(start: .zero, duration: tracks.2)
        do {
            let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            try cv?.insertTimeRange(range, of: vt, at: .zero)
            let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            let audioRange = CMTimeRange(start: .zero, duration: CMTimeMinimum(tracks.2, at.timeRange.duration))
            try ca?.insertTimeRange(audioRange, of: at, at: .zero)
        } catch { throw Failure.writer("mux: \(error)") }
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough)
        else { throw Failure.writer("no passthrough export") }
        session.outputURL = out
        session.outputFileType = .mov
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        done.wait()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw Failure.writer("mux: \(session.error.map { $0.localizedDescription } ?? "status \(session.status.rawValue)")")
        }
    }
}
