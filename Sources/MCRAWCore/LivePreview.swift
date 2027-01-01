import CoreMedia
import CoreVideo
import Foundation

/// Apple Log transfer function, as published by Apple and reimplemented in colour-science.
///
/// Needed because mcraw4vulkan's `pipe` emits Apple Log: feed that straight to a display and it looks
/// washed out, which is why earlier attempts transcoded instead. Decoding it here means the GPU can
/// render live with no intermediate file.
/// Frame timing for live presentation. Kept in the core so the maths is testable: a player that runs at
/// decode speed instead of clip speed looks "arbitrary", and that is exactly what a wrong PTS does.
public enum FrameTiming {
    /// Standard video timescale (90 kHz), so 23.976, 24, 25 and 29.97 all land on exact ticks.
    public static let timescale: Int32 = 90_000

    public static func presentationTime(frameIndex: Int, fps: Double) -> CMTime {
        let rate = fps > 0 ? fps : 24
        let ticks = (Double(frameIndex) * Double(timescale) / rate).rounded()
        return CMTime(value: CMTimeValue(ticks), timescale: timescale)
    }

    public static func duration(fps: Double) -> CMTime {
        let rate = fps > 0 ? fps : 24
        return CMTime(value: CMTimeValue((Double(timescale) / rate).rounded()), timescale: timescale)
    }
}

public enum AppleLog {
    static let r0 = -0.05641088
    static let rT = 0.01
    static let c = 47.28711236
    static let beta = 0.00964052
    static let gamma = 0.08550479
    static let delta = 0.69336945
    static var pT: Double { c * (rT - r0) * (rT - r0) }

    /// Encoded Apple Log value -> scene linear, where 1.0 is 100% reflectance.
    public static func toLinear(_ v: Double) -> Double {
        if v >= pT { return pow(2.0, (v - delta) / gamma) - beta }
        if v >= 0 { return (v / c).squareRoot() + r0 }
        return r0
    }

    /// Filmic shoulder, so highlights roll off instead of clipping flat.
    static func aces(_ x: Double) -> Double {
        let v = max(0.0, x)
        return (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14)
    }

    /// BT.709 opto-electronic transfer.
    static func oetf(_ x: Double) -> Double {
        let v = min(1.0, max(0.0, x))
        return v > 0.018 ? 1.099 * pow(v, 0.45) - 0.099 : 4.5 * v
    }

    /// Log -> linear -> filmic shoulder -> display, sampled as ffmpeg `curves` control points.
    public static func displayCurve(points n: Int = 32) -> String {
        (0 ... n).map { i -> String in
            let v = Double(i) / Double(n)
            let y = min(1.0, max(0.0, oetf(aces(max(0, toLinear(v))))))
            return String(format: "%.4f/%.4f", v, y)
        }.joined(separator: " ")
    }
}

/// What to tell the user when a decoder run produced no frames at all.
///
/// The engine reports the only real account of a container it cannot read — in well under 100 ms
/// (`invalid payload span: item type Some(…)` for the RawCam files in `/Volumes/STUDIO/Outdoors`) — and
/// both chain paths used to send that to `/dev/null`. The mapping lives in the core so `mcindex` and the
/// window say the same words, and so it can be unit-tested against the real stderr text.
public enum DecoderFailure {
    /// A plain sentence for a run whose decoder exited without delivering a frame.
    ///
    /// - Parameter stderr: everything the decoder wrote before it exited; may be empty when the
    ///   process died before saying anything (a truncated file, a killed reader).
    public static func explanation(stderr: String) -> String {
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastLine = text.split(separator: "\n").last.map(String.init) ?? ""

        // Measured on the RawCam folder: the engine's item walk computes a region that ends before the
        // real end of file and rejects the first frame. The footage is fine; this reader is not.
        if text.contains("invalid payload span") {
            return "The decoder can't read this container. Its item layout is not what MotionCam writes — "
                 + "files recorded by RawCam look like this — so no frame is delivered. The file itself is intact."
        }
        if lastLine.contains("failed to open input") {
            return "The decoder could not open this file: \(lastLine)"
        }
        if lastLine.isEmpty {
            return "The decoder exited without delivering a single frame. The file may be truncated."
        }
        return "The decoder delivered no frames: \(lastLine)"
    }
}

/// Pulls frames out of mcraw4vulkan's GPU decoder and returns them already display-referred.
///
/// Chain: `mcraw4vulkan pipe` (decode + demosaic on the GPU) -> `ffmpeg` (rotation, scale, the standard
/// look's 3D LUT, BGRA) -> a byte stream of ready-to-present frames. No file is written at any
/// point; audio is a sidecar WAV in the scratch directory, which is why both processes run with their
/// working directory set somewhere disposable.
///
/// The decoder writes that WAV as it exits, ~2.3 s after its last frame. So a run that has delivered
/// every frame is not killed on `stop()`: its decoder is left to finish (bounded by `tailLimit`), the
/// WAV is read into memory and handed to `onAudio`, and only then is the work directory removed. A run
/// stopped part-way is killed and cleaned up at once, as before, and simply yields no audio.
///
/// Metal mode (`renderer = .metal`) drops ffmpeg: the pipe is read into GPU memory and
/// `MetalFrameRenderer` does the same transform in a shader. ffmpeg's per-pixel CPU work capped
/// 4000x3000 at ~6 fps; the GPU path runs at the decoder's own rate (~39 fps) and matches ffmpeg's output
/// to within 1/255 per pixel.
public final class LiveFrameSource {
    public struct Geometry: Equatable {
        public let width: Int
        public let height: Int
        public let fps: Double
    }

    /// What turns decoder YUV into display BGRA.
    ///
    /// `ffmpeg` is the original chain: frames arrive through `onFrame` as BGRA bytes. `metal` reads the
    /// pipe directly and renders on the GPU (`MetalFrameRenderer`); frames arrive through `onPixelBuffer`
    /// already in a Metal-backed CVPixelBuffer. If the GPU path cannot be set up, `start` falls back to
    /// ffmpeg and `activeRenderer` says so, so a caller that wants to work either way sets both callbacks.
    public enum Renderer: String {
        case ffmpeg, metal

        /// The app's choice: Metal unless `MCVAULT_RENDERER=ffmpeg` is in the environment or the
        /// `PreviewRenderer` default is set to `ffmpeg` (`defaults write MCVaultApp PreviewRenderer ffmpeg`).
        public static var preferred: Renderer {
            let pick = ProcessInfo.processInfo.environment["MCVAULT_RENDERER"]
                ?? UserDefaults.standard.string(forKey: "PreviewRenderer")
            return pick.flatMap { Renderer(rawValue: $0.lowercased()) } ?? .metal
        }
    }

    public private(set) var geometry: Geometry?
    public var onFrame: ((UnsafeMutableRawPointer, Int) -> Void)?
    /// Metal mode's frames, in order, on a background queue. Blocking here back-pressures the reader.
    public var onPixelBuffer: ((CVPixelBuffer) -> Void)?
    public var onEnd: (() -> Void)?
    public var onError: ((String) -> Void)?
    /// The clip's audio, once the decoder has exited and left its sidecar. May arrive after `stop()` (that
    /// is the normal case at a loop), on any thread; set before `start`.
    public var onAudio: ((PCMAudio) -> Void)?

    /// Highlight recovery 0...1 for the standard look (`HighlightRecovery`); 0 is the approved transform.
    /// Metal applies a change to the next frame; ffmpeg picks its cube at `start`. The LOG cube ignores it.
    public var highlightRecovery: Double = 0 {
        didSet { metal?.recovery = highlightRecovery }
    }

    /// The look the chain applies. `start(look:)` sets it; setting it on a running Metal source swaps the
    /// table from the next frame. ffmpeg reads its cube at start, so a caller restarts (seeks) for that path.
    public private(set) var look: ResolvedLook = .standard
    /// True when `start` was given a user look it could not read and is playing Standard instead.
    public private(set) var lookFellBack = false

    /// Swap the look on a running source. True when Metal took it live; false when the caller has to restart
    /// the chain (ffmpeg, or no renderer up).
    @discardableResult
    public func setLook(_ asked: ResolvedLook) -> Bool {
        let new = movieLook(asked)
        look = new
        guard let metal, activeRenderer == .metal, let url = new.cubeURL(),
              let table = try? LookTableCache.table(for: url) else { return false }
        do { try metal.setLook(table: table, analytic: new.analytic, local: new.local, film: new.film) } catch { return false }
        return true
    }

    /// Set by `start`: a DirectLog movie's log, decoded by ffmpeg; nil is a raw container through the engine.
    public private(set) var input: DirectLogCST.Profile?
    /// Keeps a small copy of each delivered frame's light, for Auto and the grey picker. Set before `start`.
    public var tap: FrameTap?
    /// False skips fetching a movie's sound (a caller that has it already, or wants one frame).
    public var wantsMovieSound = true
    /// Which plug-in process draws a film. Set before `start`.
    public var filmEngine = FilmEngine.preview
    /// True: a film that cannot be drawn is an error rather than a picture without it.
    public var filmIsRequired = false

    /// A movie can only play tables built for its own log. Standard and Log are Apple Log tables, so they
    /// become the clip's plain conversion; a grade's table is already built for it.
    private func movieLook(_ asked: ResolvedLook) -> ResolvedLook {
        guard let input, asked.userID == nil else { return asked }
        return ResolvedLook.directLog(input) ?? asked
    }

    /// Requested renderer; set before `start`. Defaults to ffmpeg so existing callers are unchanged.
    public var renderer: Renderer = .ffmpeg
    /// What `start` actually brought up.
    public private(set) var activeRenderer: Renderer = .ffmpeg
    /// Metal mode: seconds spent blocked reading the pipe, and frames read (including seek discards).
    /// Wall time minus this is what rendering and presentation cost on top of the decoder.
    public private(set) var readSeconds = 0.0
    public private(set) var framesRead = 0
    /// Frames this run actually handed to a callback. Zero after a run means the decoder refused the
    /// container — a fact the window uses to decide whether a renderer fallback is worth trying.
    public private(set) var framesDelivered = 0

    private var dump: Process?
    private var filter: Process?
    private var workDir: URL?
    private var run: DecoderRun?
    private var metal: MetalFrameRenderer?
    /// Longest a finished decoder is given to write its audio and exit before it is killed.
    public static let tailLimit = 15.0
    private let queue = DispatchQueue(label: "mcvault.live.frames", qos: .userInitiated)
    private var stopped = false
    private var frameIndex = 0
    /// Tail of the filter's stderr, for diagnosing a chain that dies on start.
    public private(set) var lastLog = ""
    /// This run's decoder stderr: the reason a container will not play, when it will not.
    private var decoderTail: StderrTail?
    public var decoderDiagnostics: String { decoderTail?.value ?? "" }

    /// Width the app plays at. One constant so the harness measures the geometry the screen gets.
    public static let previewMaxWidth = 720

    /// Resolved at every start, not cached: the app can install or update the engine while it is running.
    static var mcraw4vulkan: String {
        Engine.resolve()?.executable.path ?? "/usr/local/bin/mcraw4vulkan"
    }

    public init() {}

    private static func requireEngine() throws {
        guard FileManager.default.isExecutableFile(atPath: mcraw4vulkan) else { throw Err.tool(mcraw4vulkan) }
    }

    public enum Err: Error, CustomStringConvertible {
        case tool(String), probe(String), spawn(String), dead

        public var description: String {
            switch self {
            case .tool("ffmpeg"): return Toolkit.needsFFmpeg
            case .tool(let t): return "\(t) not found"
            case .probe(let m): return "probe failed: \(m)"
            case .spawn(let m): return "spawn failed: \(m)"
            case .dead: return "source stopped"
            }
        }
    }

    /// Bounded tail of a child process's stderr, safe to read from another queue.
    ///
    /// The decoder's own complaint is the only account of why a container will not play. Both chain
    /// paths used to point its stderr at `/dev/null`, so an unreadable file produced no frames and no
    /// words — pressing Play on it did nothing at all, which is exactly how it was reported.
    final class StderrTail: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        private static let limit = 4000

        func attach(_ pipe: Pipe) {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; return }
                self?.append(String(decoding: chunk, as: UTF8.self))
            }
        }

        func append(_ chunk: String) {
            lock.lock()
            text += chunk
            if text.count > Self.limit { text = String(text.suffix(Self.limit / 2)) }
            lock.unlock()
        }

        var value: String { lock.lock(); defer { lock.unlock() }; return text }
    }

    /// Whether a raw clip can be opened at any frame at once.
    public static var startsAnywhere: Bool { Engine.resolve().map { Engine.startsAnywhere($0.executable) } ?? false }

    /// Source geometry and rate, straight from mcraw4vulkan without decoding any frames.
    public static func probe(path: String) throws -> (width: Int, height: Int, fps: Double, frames: Int) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: mcraw4vulkan)
        p.arguments = ["pipe", "--metadata", path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw Err.spawn("\(error)") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let w = obj["frame_width"] as? Int, let h = obj["frame_height"] as? Int,
              let num = obj["fps_num"] as? Int, let den = obj["fps_den"] as? Int, den > 0, w > 0, h > 0
        else { throw Err.probe("no geometry in metadata") }
        return (w, h, Double(num) / Double(den), obj["frame_count"] as? Int ?? 0)
    }

    /// Start decoding. Frames arrive on a background queue, `geometry` size: BGRA bytes via `onFrame`
    /// (ffmpeg), or a BGRA pixel buffer via `onPixelBuffer` (Metal; see `activeRenderer`).
    /// `width`/`height`/`fps` come from the catalogue. Calling mcraw4vulkan for metadata instead
    /// costs ~8 s of startup, which would be the entire first-frame latency.
    ///
    /// `frameCount` (also from the catalogue; 0 = unknown) matters for the tail: ffmpeg holds its last
    /// output frame until its input hits EOF, and mcraw4vulkan spends ~2.2 s after the final frame
    /// before closing stdout. Told the count, ffmpeg emits the last frame on time and `onEnd` fires as
    /// soon as it is read, instead of the clip freezing on its penultimate frame every loop.
    ///
    /// The one colour argument is the look: Standard (`ColourLUT.standardURL()`) unless told otherwise, so
    /// the app, `mcindex preview` and `mcindex lookcheck` cannot disagree about the transform. `log: true`
    /// is shorthand for `look: .log`; an explicit `look` wins.
    public func start(path: String, width: Int, height: Int, fps: Double,
                      rotationDegrees: Int, maxWidth: Int = LiveFrameSource.previewMaxWidth,
                      frameCount: Int = 0, log: Bool = false, look: ResolvedLook? = nil,
                      startFrame: Int = 0, input: DirectLogCST.Profile? = nil) throws {
        stop()
        stopped = false
        self.input = input
        self.look = movieLook(look ?? (log ? .log : .standard))
        // A user look whose cube went missing or unreadable since it was resolved (deleted behind the app's
        // back between two seeks) plays Standard: a frame, never a failure card.
        lookFellBack = false
        if case .user = self.look.source,
           self.look.cubeURL().flatMap({ try? LookTableCache.table(for: $0) }) == nil {
            lastLog += "look cube unreadable; playing Standard\n"
            self.look = movieLook(.standard)
            lookFellBack = true
        }
        // An engine that can begins at `startFrame`. With another, the frames before it are decoded and discarded,
        // so the first delivered frame carries the right index and PTS either way.
        let seek = max(0, startFrame)
        let jumps = input == nil && seek > 0 && Self.startsAnywhere
        frameIndex = seek

        let movieTool = Tool.locate("ffmpeg")
        if input != nil {
            guard FileManager.default.isExecutableFile(atPath: movieTool) else { throw Err.tool("ffmpeg") }
        } else {
            try Self.requireEngine()
        }

        let rotated = ((rotationDegrees % 360) + 360) % 360
        let swap = rotated == 90 || rotated == 270
        let srcW = swap ? height : width
        let srcH = swap ? width : height

        // Even dimensions. maxWidth <= 0 means native: the pop-out player uses this to show the clip at
        // full resolution instead of the pane's 720 pt preview width.
        let scale = maxWidth <= 0 ? 1.0 : min(1.0, Double(maxWidth) / Double(srcW))
        let outW = max(2, Int((Double(srcW) * scale).rounded()) & ~1)
        let outH = max(2, Int((Double(srcH) * scale).rounded()) & ~1)
        geometry = Geometry(width: outW, height: outH, fps: fps > 1 ? fps : 24)

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        workDir = work
        let run = DecoderRun(work: work, onAudio: onAudio)
        self.run = run
        let tail = StderrTail()
        decoderTail = tail

        activeRenderer = .ffmpeg
        readSeconds = 0
        framesRead = 0
        framesDelivered = 0
        // A movie's frames only exist on the GPU path: there is no second chain to fall back to.
        if renderer == .metal || input != nil {
            do {
                try startMetal(path: path, width: width, height: height, rotation: rotated,
                               outW: outW, outH: outH, frameCount: frameCount, seek: seek,
                               run: run, tail: tail)
                activeRenderer = .metal
                return
            } catch {
                if input != nil || Tool.find("ffmpeg") == nil { throw error }
                // Falls through to the ffmpeg chain below: same geometry, same cube, slower.
                lastLog = "metal unavailable (\(error)); using ffmpeg\n"
            }
        }

        // Only this chain needs ffmpeg for a RAW clip: a Mac without it plays them all the same.
        guard let ffmpeg = Tool.find("ffmpeg") else { throw Err.tool("ffmpeg") }
        // Two processes joined by one pipe: decoder out -> filter in.
        let link = Pipe()
        let dump = Process()
        dump.executableURL = URL(fileURLWithPath: Self.mcraw4vulkan)
        dump.arguments = ["pipe", "--gpu"] + (jumps ? ["--start-frame", "\(seek)"] : []) + [path]
        dump.currentDirectoryURL = work          // the audio sidecar WAV lands here, not in ~/
        dump.standardOutput = link
        // The decoder's stderr is its only account of a container it refuses; it used to go to
        // /dev/null, which is why an unplayable clip played nothing and said nothing.
        let decoderErr = Pipe()
        dump.standardError = decoderErr
        tail.attach(decoderErr)
        dump.terminationHandler = { _ in run.exited() }

        let filter = Process()
        filter.executableURL = URL(fileURLWithPath: ffmpeg)
        filter.arguments = [
            "-hide_banner", "-loglevel", "error", "-filter_threads", "4",
            "-f", "rawvideo", "-pix_fmt", "yuv444p12le",
            "-s", "\(width)x\(height)",
            "-framerate", String(format: "%.6f", fps > 1 ? fps : 24),
            "-i", "pipe:0",
            "-vf", (seek > 0 && !jumps ? "select='gte(n\\,\(seek))'," : "")
                + Self.filterChain(rotation: rotated, width: outW, height: outH, look: self.look,
                                   recovery: highlightRecovery),
        ] + (frameCount > 0 ? ["-frames:v", "\(max(0, frameCount - seek))"] : []) + [
            "-f", "rawvideo", "-pix_fmt", "bgra", "pipe:1",
        ]
        filter.currentDirectoryURL = work
        filter.standardInput = link
        let frames = Pipe()
        filter.standardOutput = frames
        // Drain stderr. A Process whose stderr pipe is never read blocks once the 64 KB buffer fills,
        // which stalls the whole chain a few frames in — the cause of an 8 s wait for frame one.
        let errPipe = Pipe()
        filter.standardError = errPipe
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil; return }
            self.lastLog += String(decoding: chunk, as: UTF8.self)
            if self.lastLog.count > 4000 { self.lastLog = String(self.lastLog.suffix(2000)) }
        }

        do {
            try dump.run()
            try filter.run()
        } catch {
            dump.terminate()
            throw Err.spawn("\(error)")
        }
        self.dump = dump
        self.filter = filter

        let handle = frames.fileHandleForReading
        // BGRA, not NV12: 4:2:0 subsampling loses chroma at every edge, which measurably pulled green and
        // blue 5-6 levels below the reference on a colour-critical check. Full chroma costs 4 bytes per
        // pixel at preview size and removes the subsampling and range guesswork in one go.
        let frameBytes = outW * outH * 4
        queue.async { [weak self] in
            guard let self else { return }
            let firstWanted = self.frameIndex
            while !self.stopped && (frameCount <= 0 || self.frameIndex < frameCount) {
                let data = handle.readData(ofLength: frameBytes)
                if data.count < frameBytes { break }   // EOF or truncated tail
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    self.onFrame?(UnsafeMutableRawPointer(mutating: base), frameBytes)
                }
                self.frameIndex += 1
                self.framesDelivered += 1
            }
            // Nothing at all came through: that is a container the decoder refused, not a short clip.
            // Report it with the decoder's own words instead of letting the pane sit idle.
            if !self.stopped && self.frameIndex == firstWanted {
                let why = DecoderFailure.explanation(stderr: Self.settled(tail))
                self.onError?(why)
                return
            }
            // Every frame out (or the decoder closed its end): it is in its tail, writing the audio.
            if frameCount > 0 ? self.frameIndex >= frameCount : !self.stopped { run.decodedAll() }
            if !self.stopped { self.onEnd?() }
        }
    }

    /// Frames in flight in Metal mode: one being read, one on the GPU, one waiting on the presenter.
    private static let metalSlots = 3

    /// The pipe straight into GPU memory: no ffmpeg. Everything that can fail (device, shader, cube,
    /// ~216 MB of slots at 4000x3000) is set up before the decoder is spawned, so a failure leaves
    /// nothing running and the caller can fall back cleanly.
    private func startMetal(path: String, width: Int, height: Int, rotation: Int, outW: Int, outH: Int,
                            frameCount: Int, seek: Int, run: DecoderRun,
                            tail: StderrTail) throws {
        guard let lut = look.cubeURL() else {
            throw MetalFrameRenderer.Err.lut("cube could not be written")
        }
        // Through the table cache: every seek, loop and resume builds a new renderer, and none of them
        // should re-read and re-parse the cube the previous one was already playing.
        let table: CubeFile
        do { table = try LookTableCache.table(for: lut) }
        catch { throw MetalFrameRenderer.Err.lut("\(lut.lastPathComponent): \(error)") }
        // A movie is scaled by ffmpeg to the size asked for (still unrotated), so a small preview never
        // moves full-size frames; the engine only delivers full frames.
        let turned = rotation == 90 || rotation == 270
        let inW = input == nil ? width : (turned ? outH : outW)
        let inH = input == nil ? height : (turned ? outW : outH)
        let renderer = try MetalFrameRenderer(sourceWidth: inW, sourceHeight: inH,
                                              outWidth: outW, outHeight: outH, rotation: rotation,
                                              table: table, analytic: look.analytic,
                                              recovery: look.analytic ? highlightRecovery : 0, local: look.local,
                                              input: input, film: look.film)
        renderer.filmEngine = filmEngine
        renderer.filmIsRequired = filmIsRequired
        let slots = try (0 ..< Self.metalSlots).map { _ in try renderer.makeSlot() }

        let link = Pipe()
        let dump = Process()
        // ffmpeg seeks, and so does an engine that can. Another streams from the top, and the frames before are read and dropped.
        let startedAt = seek
        var seek = seek, frameCount = frameCount
        if input != nil {
            let left = frameCount > 0 ? max(1, frameCount - seek) : 0
            dump.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
            dump.arguments = MovieDecode.frameArguments(path: path, width: inW, height: inH,
                                                        fps: geometry?.fps ?? 24, startFrame: seek, count: left)
            seek = 0
            frameCount = left
        } else {
            dump.executableURL = URL(fileURLWithPath: Self.mcraw4vulkan)
            dump.arguments = ["pipe", "--gpu", path]
            if seek > 0, Self.startsAnywhere {
                dump.arguments = ["pipe", "--gpu", "--start-frame", "\(seek)", path]
                if frameCount > 0 { frameCount = max(1, frameCount - seek) }
                seek = 0
            }
        }
        dump.currentDirectoryURL = run.work
        dump.standardOutput = link
        // Captured, not discarded: this is where the engine says why it refused the container.
        let decoderErr = Pipe()
        dump.standardError = decoderErr
        tail.attach(decoderErr)
        dump.terminationHandler = { _ in run.exited() }
        do { try dump.run() } catch { throw Err.spawn("\(error)") }
        self.dump = dump
        metal = renderer
        if input != nil, wantsMovieSound, let onAudio { Self.fetchSound(path: path, onAudio: onAudio) }
        let (skip, total) = (seek, frameCount)
        let pastEnd = input != nil && startedAt > 0

        // The reader owns the handle: `stop()` drops the Process and with it the Pipe, and a FileHandle
        // closes its descriptor on dealloc. Reading a bare fd number after that could read another file.
        let handle = link.fileHandleForReading
        let fd = handle.fileDescriptor
        let frameBytes = renderer.frameBytes
        let free = DispatchSemaphore(value: slots.count)
        // Delivery is its own serial queue so the reader keeps the pipe drained while a frame waits on
        // the GPU or on the presenter's clock. The slot semaphore bounds how far ahead it gets.
        let deliver = DispatchQueue(label: "mcvault.live.present", qos: .userInitiated)
        var failed = false   // touched only on `deliver`

        queue.async { [weak self] in
            guard let self else { return }
            var raw = 0
            var eof = false
            while !self.stopped && (total <= 0 || raw < total) {
                free.wait()
                let slot = slots[raw % slots.count]
                let t0 = CFAbsoluteTimeGetCurrent()
                let ok = Self.readFully(fd, into: slot.bytes, count: frameBytes)
                self.readSeconds += CFAbsoluteTimeGetCurrent() - t0
                if !ok { free.signal(); eof = true; break }   // EOF or truncated tail
                raw += 1
                self.framesRead = raw
                // Before `startFrame`: read and dropped, no GPU work. Only happens before the first
                // delivered frame, so no slot is still on the GPU.
                if raw <= skip { free.signal(); continue }
                let pending: MetalFrameRenderer.Pending
                do { pending = try renderer.render(slot, frame: startedAt + raw - skip - 1) } catch {
                    let message = "\(error)"
                    deliver.async { failed = true; if !self.stopped { self.onError?(message) } }
                    free.signal()
                    break
                }
                deliver.async {
                    defer { free.signal() }
                    guard !failed else { return }
                    do {
                        let pb = try pending.wait()
                        if !self.stopped {
                            self.framesDelivered += 1
                            self.tap?.take(slot.bytes, width: inW, height: inH, rotation: rotation, input: self.input,
                                           frame: startedAt + self.framesDelivered - 1)
                            self.onPixelBuffer?(pb)
                        }
                    } catch {
                        failed = true
                        if !self.stopped { self.onError?("\(error)") }
                    }
                }
            }
            withExtendedLifetime((slots, handle)) {}
            if (total > 0 && raw >= total) || (eof && !self.stopped) { run.decodedAll() }
            // Not one frame off the pipe: the decoder refused the container. Say why, from its own
            // stderr, rather than letting the pane sit on an empty viewport with no explanation.
            // A movie asked for a frame past its last one (an older row counts frames the file lacks) has ended.
            if eof && !self.stopped && raw == 0 && !pastEnd {
                let why = DecoderFailure.explanation(stderr: Self.settled(tail))
                deliver.async { failed = true; if !self.stopped { self.onError?(why) } }
            }
            deliver.async { if !self.stopped && !failed { self.onEnd?() } }
        }
    }

    /// A movie's sound is in the file, so it is ready at once rather than when the decoder exits.
    private static func fetchSound(path: String, onAudio: @escaping (PCMAudio) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-sound-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            guard MovieDecode.extractSound(path: path, bits: 16, stereo: true, to: url),
                  let pcm = try? PCMAudio.load(url), pcm.frameCount > 0 else { return }
            onAudio(pcm)
        }
    }

    /// The stderr handler is asynchronous and the decoder can exit before its last words are read, so
    /// give the tail a moment to arrive. Only called when nothing played, so it costs a working clip
    /// no time at all.
    private static func settled(_ tail: StderrTail) -> String {
        let deadline = Date().addingTimeInterval(1.0)
        while tail.value.isEmpty && Date() < deadline { usleep(20_000) }
        return tail.value
    }

    /// Fill `count` bytes from a pipe, straight into GPU-visible memory. Read this way the decoder
    /// delivers 4000x3000 at ~37-39 fps; the 22.9 fps "pipe only" ceiling was ffmpeg's rawvideo demuxer.
    static func readFully(_ fd: Int32, into p: UnsafeMutableRawPointer, count: Int) -> Bool {
        var got = 0
        while got < count {
            let n = read(fd, p.advanced(by: got), count - got)
            if n > 0 { got += n } else if n < 0 && errno == EINTR { continue } else { return false }
        }
        return true
    }

    public func stop() {
        stopped = true
        filter?.terminate()
        if let run, let dump {
            if run.release(decoder: dump) {
                // Finished decoding: let it write the audio and exit; the run removes the directory.
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.tailLimit) {
                    if dump.isRunning { dump.terminate() }
                }
            } else {
                dump.terminate()
            }
        } else if let work = workDir {
            try? FileManager.default.removeItem(at: work)
        }
        filter = nil
        dump = nil
        run = nil
        metal = nil
        workDir = nil
    }

    /// Decoders still finishing their audio after their source let go. Waits up to `timeout` for them to
    /// exit (delivering their audio), then kills the rest and removes their work directories. For the app's
    /// quit and for harnesses about to exit: an exiting process would otherwise orphan them, and each would
    /// leave its directory, WAV and all, behind.
    public static func settleTails(timeout: Double) {
        let deadline = Date().addingTimeInterval(timeout)
        while DecoderRun.lingeringCount > 0 && Date() < deadline { usleep(20_000) }
        DecoderRun.abandonLingering()
    }

    /// Rotate and downscale first (cheap), then the one 3D LUT carrying the whole colour transform, then
    /// BGRA. Public so the lookcheck harness can print exactly what it measured.
    ///
    /// in_color_matrix/in_range are explicit because the pipe is BT.2020 NCL at video levels (its sidecar
    /// says so); out_range=pc hands lut3d full-range Apple Log R'G'B', the domain the cube is built over.
    /// 16-bit into lut3d so the cube is never applied to values already quantised to 8 bits.
    /// flags=area, not fast_bilinear: a ~5x downscale with fast_bilinear point-samples and aliases, which
    /// measured rmse 0.0179 vs 0.0144 against the reference still, at the same 33 fps.
    ///
    /// `recovery` > 0 swaps in the standard cube's highlight-recovery variant (ignored with `log`).
    public static func filterChain(rotation: Int, width: Int, height: Int, log: Bool = false,
                                   recovery: Double = 0) -> String {
        filterChain(rotation: rotation, width: width, height: height, look: log ? .log : .standard,
                    recovery: recovery)
    }

    /// The same chain for any look: its cube replaces the standard one in the single lut3d slot.
    public static func filterChain(rotation: Int, width: Int, height: Int, look: ResolvedLook,
                                   recovery: Double = 0) -> String {
        filterChain(rotation: rotation, width: width, height: height,
                    lutURL: look.cubeURL(recovery: look.analytic ? recovery : 0))
    }

    /// The chain with an explicit cube (nil: no cube at all, as when the standard one could not be written).
    public static func filterChain(rotation: Int, width: Int, height: Int, lutURL: URL?) -> String {
        let rot: String
        switch rotation {
        case 90: rot = "transpose=1,"
        case 180: rot = "hflip,vflip,"
        case 270: rot = "transpose=2,"
        default: rot = ""
        }
        var chain = "\(rot)scale=\(width):\(height):in_color_matrix=bt2020nc"
            + ":in_range=tv:out_range=pc:flags=area"
        if let lut = lutURL {
            chain += ",format=rgb48le,lut3d=\(filtergraphEscaped(lut.path))"
        }
        return chain + ",format=bgra"
    }

    /// A path as a filter option value inside a filtergraph: escaped once for the option parser (`\`, `'`,
    /// `:`) and once for the graph (`\`, `'`, `[`, `]`, `,`, `;`). The app's own cubes have plain names; this
    /// is the safety net for a home folder or data root whose path does not.
    public static func filtergraphEscaped(_ path: String) -> String {
        var level1 = ""
        for ch in path {
            if ch == "\\" || ch == "'" || ch == ":" { level1.append("\\") }
            level1.append(ch)
        }
        var level2 = ""
        for ch in level1 {
            if "\\'[],;".contains(ch) { level2.append("\\") }
            level2.append(ch)
        }
        return level2
    }
}

/// One decoder process's work directory and the audio it leaves there.
///
/// Two events decide when the directory can go: the source releasing the run (`stop()`), and the decoder
/// exiting. Whichever comes second removes it; the exit also reads the sidecar first, if there is one.
final class DecoderRun: @unchecked Sendable {
    let work: URL
    private let onAudio: ((PCMAudio) -> Void)?
    private let lock = NSLock()
    private var finished = false
    private var hasExited = false
    private var released = false

    /// Runs released while their decoder finishes its tail, with that decoder.
    private static let registryLock = NSLock()
    private static var lingering: [ObjectIdentifier: (run: DecoderRun, decoder: Process)] = [:]

    static var lingeringCount: Int { registryLock.lock(); defer { registryLock.unlock() }; return lingering.count }

    static func abandonLingering() {
        registryLock.lock()
        let all = Array(lingering.values)
        lingering.removeAll()
        registryLock.unlock()
        for (run, decoder) in all {
            if decoder.isRunning { decoder.terminate() }
            try? FileManager.default.removeItem(at: run.work)
        }
    }

    init(work: URL, onAudio: ((PCMAudio) -> Void)?) {
        self.work = work
        self.onAudio = onAudio
    }

    /// The reader has every frame: the decoder has nothing left to do but write the audio and exit.
    func decodedAll() { lock.lock(); finished = true; lock.unlock() }

    /// The source is done with this run. True if the decoder should be left running to finish its tail
    /// (the directory is then removed when it exits); false if it should be killed now, in which case
    /// the directory has already been removed.
    func release(decoder: Process) -> Bool {
        lock.lock()
        released = true
        let tail = finished && !hasExited
        if tail {
            Self.registryLock.lock(); Self.lingering[ObjectIdentifier(self)] = (self, decoder); Self.registryLock.unlock()
        }
        lock.unlock()
        if !tail { try? FileManager.default.removeItem(at: work) }
        return tail
    }

    /// Termination handler: harvest the sidecar, then clean up if the source has already let go.
    func exited() {
        if let url = PCMAudio.sidecar(in: work), let pcm = try? PCMAudio.load(url), pcm.frameCount > 0 {
            onAudio?(pcm)
        }
        lock.lock()
        hasExited = true
        let remove = released
        lock.unlock()
        if remove { try? FileManager.default.removeItem(at: work) }
        Self.registryLock.lock(); Self.lingering[ObjectIdentifier(self)] = nil; Self.registryLock.unlock()
    }
}

/// ffmpeg `bgra` -> CVPixelBuffer.
///
/// The copy is row-by-row on purpose: CoreVideo pads bytes-per-row for alignment, so a flat `memcpy`
/// of width*height shears the picture into scanline stripes.
public enum BGRA {
    /// ffmpeg `bgra` bytes into a 32BGRA CVPixelBuffer, honouring the buffer's row padding.
    public static func write(_ src: UnsafeMutableRawPointer, width: Int, height: Int,
                             into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let rowBytes = width * 4
        for row in 0 ..< height {
            memcpy(base.advanced(by: row * stride),
                   src.advanced(by: row * rowBytes),
                   min(rowBytes, stride))
        }
    }

    /// The inverse of `write`: a 32BGRA buffer's pixels as tightly packed ffmpeg-style `bgra` bytes.
    /// For harnesses and diagnostics, which compare both renderers byte for byte.
    public static func read(_ buffer: CVPixelBuffer) -> Data {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return Data() }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var out = Data(count: w * h * 4)
        out.withUnsafeMutableBytes { dst in
            for row in 0 ..< h {
                memcpy(dst.baseAddress!.advanced(by: row * w * 4), base.advanced(by: row * stride), w * 4)
            }
        }
        return out
    }

    public static func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA,
                                  attrs as CFDictionary, &pb) == kCVReturnSuccess else { return nil }
        return pb
    }
}

public enum NV12 {
    public static func write(_ src: UnsafeRawPointer, width: Int, height: Int, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let lumaBytes = width * height
        if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let rowBytes = min(width, stride)
            for row in 0 ..< height {
                memcpy(base.advanced(by: row * stride),
                       src.advanced(by: row * width),
                       rowBytes)
            }
        }
        if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            let rowBytes = min(width, stride)
            for row in 0 ..< (height / 2) {
                memcpy(base.advanced(by: row * stride),
                       src.advanced(by: lumaBytes + row * width),
                       rowBytes)
            }
        }
    }

    public static func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                         kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                         attrs as CFDictionary, &pb)
        guard status == kCVReturnSuccess, let pb else { return nil }
        // Tag as Rec.709 and say so loudly: the renderer picks BT.601 for small images, which shifts hues
        // on screen while the decoded bytes are right. CoreVideo propagates these to the format
        // description when one is made from the buffer.
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey,
                              kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey,
                              kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        return pb
    }
}
