import AVFoundation
import AppKit
import CoreImage
import MCRAWCore
import SwiftUI

/// Drives a live preview: frames from `LiveFrameSource` are wrapped in pixel buffers and handed to a
/// `FramePresenter`, whose render synchronizer shows each one at its PTS. The layer on its own does not
/// pace: without a clock it shows frames as they arrive, which played clips ~29% fast (decode speed).
/// Nothing is written to disk, so the first frame appears as soon as the decoder starts.
///
/// Audio is the presenter's: it starts with the first frame after every (re)start, at that frame's time,
/// and follows the same clock. The PCM comes from the decoder's sidecar, which a run only leaves behind once
/// it has decoded to the end, so it is kept in `ClipAudioCache` and a clip's first pass is silent until
/// its decoder has exited (on a short clip, a couple of seconds into the second pass).
@MainActor
final class LivePlayerController: NSObject, ObservableObject {
    let displayLayer = AVSampleBufferDisplayLayer()
    private let presenter: FramePresenter

    @Published private(set) var isPlaying = false
    /// Frame currently on screen, so a timeline can follow playback.
    @Published private(set) var currentFrame = 0
    @Published private(set) var isStarting = false
    @Published private(set) var error: String?
    /// A cached frame shown while the decoder re-decodes to a scrubbed position.
    @Published private(set) var scrubPreview: NSImage?
    @Published private(set) var isSeeking = false
    @Published private(set) var geometry: LiveFrameSource.Geometry?

    static let mutedKey = "PreviewMuted"
    /// Retired: highlight recovery had three presets in the ⋯ menu and a persisted value. This library has
    /// almost nothing to recover — six sampled clips peaked 1.0–1.25 in linear, about a third of a stop — so
    /// the presets looked inert and are gone. The key is still named here so launch can delete it; a stale
    /// 1.0 would otherwise keep being read by anything that asks.
    static let recoveryKey = "HighlightRecovery"

    /// Persisted, shared by every player (the views bind the same defaults key).
    var isMuted: Bool = UserDefaults.standard.bool(forKey: LivePlayerController.mutedKey) {
        didSet { presenter.audio.isMuted = isMuted }
    }

    /// Highlight recovery 0...1 (0 = the approved CST). No shipped control sets it any more; `mcindex
    /// highlight`'s harness and `mcindex preview --recovery` still measure it, which is how the decision to
    /// drop the control was made.
    var highlightRecovery: Double = 0 {
        didSet {
            guard highlightRecovery != oldValue, look.analytic else { return }   // only Standard has a linear stage
            if isPlaying, let source, source.activeRenderer == .metal {
                source.highlightRecovery = highlightRecovery
            } else if !path.isEmpty {
                seek(to: currentFrame)
            }
        }
    }

    /// The frames just shown, as the decoder gave them: what Auto and the grey picker read. One per clip.
    private(set) var tap = FrameTap()
    private var source: LiveFrameSource?
    private var path: String = ""
    private var sourceWidth: Int = 0
    private var sourceHeight: Int = 0
    private var sourceFPS: Double = 24
    private var rotation: Int = 0
    private var frameCount: Int = 0
    /// A DirectLog movie's log; nil for a raw container.
    private var input: DirectLogCST.Profile?

    /// The look being played. Setting it re-renders with the new cube: on a playing Metal chain the table is
    /// swapped from the next frame, with no decoder restart; otherwise (ffmpeg, or paused) the controller
    /// seeks to the frame on screen, which re-decodes it and holds it. The scrub cache is always emptied:
    /// its frames were rendered through the old look.
    var look: ResolvedLook = .standard {
        didSet {
            guard look != oldValue else { return }
            scrubCache.reset(frameCount: frameCount)
            guard !path.isEmpty else { return }
            if isPlaying, let source, source.activeRenderer == .metal, source.setLook(look) { return }
            // A decoder that refused the clip refuses it in any look: no point re-running it.
            if error == nil { seek(to: currentFrame) }
        }
    }
    /// 0 = native resolution (the expanded player), otherwise the preview width.
    private var maxWidth = LiveFrameSource.previewMaxWidth
    /// With a film: a clip paused at half size is drawn once more at full size.
    var fullWhenPaused = false
    /// That drawing is under way. The player counts as paused throughout, so Play plays.
    private var sharpening = false
    /// Where the timeline is being dragged to, and whether the clip was playing when that began.
    private var scrubTarget: Int?
    private var playAfterScrub = false
    /// The decoder can start at any frame, so the picture can follow the drag. Found out as the clip opens.
    private var followsDrag = false
    private var startFrame = 0
    /// The marked part of the clip: playback begins at its first frame and goes back there after its last. Nil is all of it.
    var range: ClosedRange<Int>? {
        didSet {
            guard range != oldValue else { return }
            outPoint.value = range?.upperBound
            if range != nil, isPlaying { fetchSound() }
        }
    }
    /// Read by the decode queue between frames, so a point set while the clip plays counts at once.
    private let outPoint = OutPoint()
    /// The clip whose sound is being read on its own: a loop that never reaches the end never gets it from the player.
    private var soundFor = ""
    private var holdAfterFirstFrame = false
    /// Metal unless overridden (`LiveFrameSource.Renderer.preferred`). Drops to ffmpeg for the rest of
    /// this controller's life if the GPU path fails mid-stream.
    private var renderer = LiveFrameSource.Renderer.preferred
    /// What the current loop actually runs, for the status line and for diagnosing a slow player.
    @Published private(set) var activeRenderer: LiveFrameSource.Renderer?
    /// Which loop is current. The decode queue checks it to bail out of a stopped or replaced loop
    /// instead of enqueuing a stale frame onto the new one.
    private let run = RunToken()
    /// A small, evenly sampled set of frames kept while the clip plays. It makes a scrub show the nearest
    /// cached picture immediately while the exact frame is decoded.
    private let scrubCache = ScrubCache()

    override init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        presenter = FramePresenter(layer: displayLayer)
        super.init()
        presenter.audio.isMuted = isMuted
    }

    /// One colour argument, the resolved look (Standard, Log or a user look's derived cube): the same
    /// transform `mcindex lookcheck` measures for that look.
    func play(path: String, width: Int, height: Int, fps: Double, frameCount: Int, rotation: Int,
              look: ResolvedLook, maxWidth: Int = LiveFrameSource.previewMaxWidth,
              input: DirectLogCST.Profile? = nil) {
        self.maxWidth = maxWidth
        stop()
        self.input = input
        tap = FrameTap()
        self.frameCount = frameCount
        self.path = path
        self.sourceWidth = width
        self.sourceHeight = height
        self.sourceFPS = fps
        self.rotation = rotation
        self.path = ""          // no seek from the didSet: the loop below starts with this look
        self.look = look
        self.path = path
        self.startFrame = range?.lowerBound ?? 0
        error = nil
        isStarting = true
        scrubCache.reset(frameCount: frameCount)
        scrubPreview = nil
        isSeeking = false
        presenter.audio.setAudio(ClipAudioCache.audio(for: path))
        followsDrag = input != nil
        if input == nil {
            Task.detached(priority: .userInitiated) { [weak self] in
                let can = LiveFrameSource.startsAnywhere
                await MainActor.run { if let self, self.path == path { self.followsDrag = can } }
            }
        }
        startLoop()
    }

    private func fetchSound() {
        let path = self.path, frames = frameCount
        guard input == nil, soundFor != path, ClipAudioCache.audio(for: path) == nil else { return }
        soundFor = path
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let pcm = PCMAudio.ofRaw(path: path, frames: frames) else { return }
            ClipAudioCache.store(pcm, for: path)
            await MainActor.run { if let self, self.path == path { self.presenter.audio.setAudio(pcm) } }
        }
    }

    private func startLoop() {
        if range != nil, !holdAfterFirstFrame { fetchSound() }
        let src = LiveFrameSource()
        src.renderer = renderer
        src.tap = tap
        src.highlightRecovery = highlightRecovery
        src.wantsMovieSound = ClipAudioCache.audio(for: path) == nil
        source = src
        error = nil   // a fresh run gets a fresh verdict; the previous one must not outlive it
        let generation = run.next()
        let run = self.run
        let presenter = self.presenter
        let cancelled = { run.current != generation }
        var frameIndex = startFrame   // only touched on the source's serial queue
        let startFrameSnapshot = startFrame
        let outPoint = self.outPoint
        var ended = false

        // Background queue. `enqueue` blocks until the renderer wants another frame, so the clock, not
        // the decoder, sets the pace.
        // Dump the first frame exactly as it is handed to the display layer. If the window ever looks
        // wrong while the baked path measures right, this file is the thing to compare, not a screenshot.
        func dumpFirst(_ bytes: @autoclosure () -> Data) {
            // Opt-in: a dump exists to answer "does the display layer match the baked path?", and writing
            // 1.5 MB on every preview to answer a question nobody asked is how cache directories rot.
            guard UserDefaults.standard.bool(forKey: "dumpFrames") else { return }
            let dir = VaultPaths.frameDumps
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? bytes().write(to: dir.appendingPathComponent("first-frame.bgra"))
        }
        // Both renderers end here with a BGRA pixel buffer: ffmpeg's bytes copied into one, or Metal's
        // render target as is. From this point on the frame is timed and paced identically.
        func present(_ buffer: CVPixelBuffer, fps: Double) {
            guard !ended else { return }
            // Played from beyond the out point, the clip runs to its own end.
            if let last = outPoint.value, frameIndex > last, startFrameSnapshot <= last { end(); return }
            guard let sample = FrameTiming.sampleBuffer(for: buffer, frameIndex: frameIndex, fps: fps)
            else { return }
            let shown = frameIndex
            scrubCache.capture(buffer, at: shown)
            if presenter.enqueue(sample, isCancelled: cancelled) {
                frameIndex += 1
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.currentFrame != shown { self.currentFrame = shown }
                    if shown == startFrameSnapshot {
                        self.scrubPreview = nil
                        self.isSeeking = false
                    }
                    if self.holdAfterFirstFrame {
                        self.holdAfterFirstFrame = false
                        self.settle()
                        self.follow()
                    }
                }
            }
        }
        src.onFrame = { [weak src] ptr, bytes in
            guard !cancelled(), let geo = src?.geometry,
                  let buffer = BGRA.makeBuffer(width: geo.width, height: geo.height) else { return }
            BGRA.write(ptr, width: geo.width, height: geo.height, into: buffer)
            if frameIndex == startFrameSnapshot { dumpFirst(Data(bytes: ptr, count: bytes)) }
            present(buffer, fps: geo.fps)
        }
        src.onPixelBuffer = { [weak src] buffer in
            guard !cancelled(), let geo = src?.geometry else { return }
            if frameIndex == startFrameSnapshot { dumpFirst(BGRA.read(buffer)) }
            present(buffer, fps: geo.fps)
        }

        src.onError = { [weak self, weak src] message in
            let wasMetal = src?.activeRenderer == .metal
            // Only a GPU path that had frames flowing is worth retrying on ffmpeg. A run that never
            // delivered one was refused the container itself, and the second chain will refuse it too.
            let deliveredAny = (src?.framesDelivered ?? 0) > 0
            Task { @MainActor in
                guard let self, self.run.current == generation else { return }
                if wasMetal && deliveredAny && self.input == nil {
                    // The GPU path failed mid-stream: carry on from the frame on screen through ffmpeg.
                    self.renderer = .ffmpeg
                    self.startFrame = self.currentFrame
                    self.restart()
                    return
                }
                self.error = message
                self.isPlaying = false
                self.sharpening = false
                self.scrubPreview = nil
                self.isSeeking = false
            }
        }

        // Arrives when this run's decoder exits, usually after the run has been replaced by the next loop.
        // It is the same clip's audio either way: keep it, and join playback if the clip is still open.
        let clipPath = path
        src.onAudio = { [weak self] pcm in
            ClipAudioCache.store(pcm, for: clipPath)
            Task { @MainActor in
                guard let self, self.path == clipPath else { return }
                self.presenter.audio.setAudio(pcm)
            }
        }

        func end() {
            guard !ended else { return }
            ended = true
            // Still on the decode queue: let the queued tail play out at its own pace, then loop. A
            // six-second take is easier to judge repeating than stopped.
            guard presenter.playOut(isCancelled: cancelled) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.run.current == generation else { return }
                if self.isPlaying {
                    self.startFrame = self.range?.lowerBound ?? 0     // a loop goes back to the top, not to where play was pressed
                    self.restart()
                } else {
                    self.isStarting = false
                }
            }
        }
        src.onEnd = { end() }

        do {
            try src.start(path: path, width: sourceWidth, height: sourceHeight,
                          fps: sourceFPS, rotationDegrees: rotation,
                          maxWidth: holdAfterFirstFrame && fullWhenPaused && scrubTarget == nil ? 0 : maxWidth, frameCount: frameCount,
                          look: look, startFrame: startFrame, input: input)
            geometry = src.geometry
            activeRenderer = src.activeRenderer
            isPlaying = !sharpening && scrubTarget == nil
            isStarting = false
        } catch {
            sharpening = false
            self.error = "\(error)"
            isPlaying = false
            isStarting = false
        }
    }

    /// Go to a frame. A decoder that cannot start there re-decodes from the top and drops the frames before it, which
    /// takes about as long as they do. One seek at a time: a newer request cancels the older loop.
    func seek(to frame: Int) {
        guard frameCount > 0 else { return }
        // Paused stays paused, also when the frame asked for before this one has not come yet.
        let hold = scrubTarget != nil ? !playAfterScrub : isSeeking ? holdAfterFirstFrame : !isPlaying
        scrubTarget = nil
        go(to: frame, hold: hold)
    }

    private func go(to frame: Int, hold: Bool) {
        sharpening = false
        startFrame = min(max(0, frame), frameCount - 1)
        currentFrame = startFrame
        // Show the nearest frame captured during playback at once; the decoder follows with the exact one.
        if scrubTarget == nil { scrubPreview = scrubCache.nearest(to: startFrame)?.image }
        isSeeking = true
        // Scrubbing while paused must leave the player paused on the frame that was scrubbed to.
        holdAfterFirstFrame = hold
        run.next()
        source?.stop()
        source = nil
        presenter.reset()
        startLoop()
    }

    /// The timeline is being dragged. A decoder that can start anywhere draws the frames it passes, one at a time and always
    /// the newest asked for; until one comes, and with any other decoder, the nearest small frame seen so far is shown.
    func previewScrub(_ frame: Int) {
        guard frameCount > 0 else { return }
        let target = min(max(0, frame), frameCount - 1), near = scrubCache.nearest(to: target)
        guard error == nil, followsDrag else { scrubPreview = near?.image; return }
        if scrubTarget == nil { playAfterScrub = isSeeking ? !holdAfterFirstFrame : isPlaying }
        scrubTarget = target
        if let near, abs(near.frame - target) < abs(currentFrame - target) { scrubPreview = near.image }
        if !isSeeking { follow() }
    }

    private func follow() {
        guard let target = scrubTarget, target != currentFrame else { return }
        go(to: target, hold: true)
    }

    private func restart() {
        source?.stop()
        presenter.reset()
        startLoop()
    }

    /// Freeze on the current frame without tearing the layer down, so the timeline stays usable.
    func pause() {
        guard isPlaying || sharpening else { return }
        settle()
    }

    private func settle() {
        run.next()
        isPlaying = false
        sharpening = false
        source?.stop()
        source = nil
        presenter.pause()
    }

    /// Come to rest on the frame on screen. A seek still decoding its frame is let finish, then held: pausing it would
    /// leave the old picture up.
    func hold() {
        if isSeeking { holdAfterFirstFrame = true } else { rest() }
    }

    private func rest() {
        guard isPlaying else { return }
        pause()
        // From the decoder's start again, so it takes a moment on a long clip.
        if fullWhenPaused, maxWidth > 0, error == nil {
            startFrame = currentFrame
            holdAfterFirstFrame = true
            sharpening = true
            presenter.reset()   // the frame on screen stays up
            startLoop()
        }
    }

    /// Plays or rests at another size, from the frame on screen.
    func resize(maxWidth new: Int) {
        guard new != maxWidth else { return }
        maxWidth = new
        if !path.isEmpty { seek(to: currentFrame) }
    }

    /// Continue from the frame that is on screen. The presenter restarts its clock (and the audio) at
    /// that frame, rather than treating it as an underrun on a clock that kept running while paused.
    func resume() {
        guard !isPlaying, frameCount > 0 else { return }
        if sharpening { settle() }
        scrubTarget = nil
        holdAfterFirstFrame = false
        startFrame = currentFrame
        if let range, !range.contains(startFrame) || startFrame == range.upperBound {
            startFrame = range.lowerBound
            currentFrame = startFrame
        }
        isStarting = false
        presenter.reset()
        startLoop()
    }

    func togglePlayback() { isPlaying ? rest() : resume() }

    func stop() {
        sharpening = false
        scrubTarget = nil
        run.next()
        isPlaying = false
        isStarting = false
        scrubPreview = nil
        isSeeking = false
        source?.stop()
        source = nil
        presenter.reset()
    }
}

private final class OutPoint: @unchecked Sendable {
    private let lock = NSLock()
    private var frame: Int?
    var value: Int? {
        get { lock.lock(); defer { lock.unlock() }; return frame }
        set { lock.lock(); frame = newValue; lock.unlock() }
    }
}

/// A small set of evenly spaced frames captured while the clip plays. Nothing here touches the source:
/// the images are downscaled copies, and the exact frame is still decoded on seek. It exists so the
/// scrubber can show a relevant picture at pointer speed before the decoder has the exact one.
private final class ScrubCache: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "mcvault.scrub.cache", qos: .utility)
    private var images: [Int: NSImage] = [:]
    private var step = 1
    private static let context = CIContext(options: [.cacheIntermediates: false])

    func reset(frameCount: Int) {
        lock.lock()
        images.removeAll()
        step = max(1, frameCount / 96)
        lock.unlock()
    }

    func nearest(to frame: Int) -> (frame: Int, image: NSImage)? {
        lock.lock(); defer { lock.unlock() }
        guard !images.isEmpty else { return nil }
        return images.min { abs($0.key - frame) < abs($1.key - frame) }.map { ($0.key, $0.value) }
    }

    func capture(_ buffer: CVPixelBuffer, at frame: Int) {
        lock.lock()
        let wanted = frame % step == 0
        let already = images[frame] != nil
        lock.unlock()
        guard wanted, !already else { return }
        queue.async { [self] in
            guard let image = Self.thumbnail(buffer) else { return }
            lock.lock()
            if images[frame] == nil { images[frame] = image }
            lock.unlock()
        }
    }

    private static func thumbnail(_ buffer: CVPixelBuffer) -> NSImage? {
        let source = CIImage(cvPixelBuffer: buffer)
        let extent = source.extent
        let longest = max(extent.width, extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 320 / longest)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// A generation counter readable from any thread.
private final class RunToken: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var current: Int { lock.lock(); defer { lock.unlock() }; return value }

    @discardableResult
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}

/// Hosts the display layer; SwiftUI cannot place an AVSampleBufferDisplayLayer directly.
struct LivePreviewLayerView: NSViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeNSView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.host(displayLayer)
        return view
    }

    func updateNSView(_ nsView: LayerHost, context: Context) {}

    final class LayerHost: NSView {
        override var isFlipped: Bool { true }

        /// Clicks must never land here: this is an AppKit view hosting a video layer, and an NSView
        /// returns itself from hitTest for any point in its bounds. If SwiftUI's slot and the AppKit
        /// frame ever disagree by a point, the view silently eats the clicks aimed at the button strip
        /// above it. Returning nil makes the whole preview transparent to the pointer.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func host(_ layer: AVSampleBufferDisplayLayer) {
            wantsLayer = true
            self.layer = CALayer()
            self.layer?.masksToBounds = true
            self.layer?.backgroundColor = NSColor.black.cgColor
            layer.removeFromSuperlayer()
            self.layer?.addSublayer(layer)
            layer.frame = bounds
        }

        override func layout() {
            super.layout()
            layer?.sublayers?.forEach { $0.frame = bounds }
        }
    }
}
