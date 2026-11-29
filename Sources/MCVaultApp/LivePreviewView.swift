import AVFoundation
import AppKit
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
            guard highlightRecovery != oldValue, !log else { return }   // the LOG cube has no linear stage
            if isPlaying, let source, source.activeRenderer == .metal {
                source.highlightRecovery = highlightRecovery
            } else if !path.isEmpty {
                seek(to: currentFrame)
            }
        }
    }

    private var source: LiveFrameSource?
    private var path: String = ""
    private var sourceWidth: Int = 0
    private var sourceHeight: Int = 0
    private var sourceFPS: Double = 24
    private var rotation: Int = 0
    private var frameCount: Int = 0
    private var log = false
    /// 0 = native resolution (the pop-out player), otherwise the preview width.
    private var maxWidth = LiveFrameSource.previewMaxWidth
    private var startFrame = 0
    private var holdAfterFirstFrame = false
    /// Metal unless overridden (`LiveFrameSource.Renderer.preferred`). Drops to ffmpeg for the rest of
    /// this controller's life if the GPU path fails mid-stream.
    private var renderer = LiveFrameSource.Renderer.preferred
    /// What the current loop actually runs, for the status line and for diagnosing a slow player.
    @Published private(set) var activeRenderer: LiveFrameSource.Renderer?
    /// Which loop is current. The decode queue checks it to bail out of a stopped or replaced loop
    /// instead of enqueuing a stale frame onto the new one.
    private let run = RunToken()

    override init() {
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        presenter = FramePresenter(layer: displayLayer)
        super.init()
        presenter.audio.isMuted = isMuted
    }

    /// No colour arguments: the source always applies the standard look, the same transform
    /// `mcindex lookcheck` measures.
    func play(path: String, width: Int, height: Int, fps: Double, frameCount: Int, rotation: Int,
              log: Bool, maxWidth: Int = LiveFrameSource.previewMaxWidth) {
        self.maxWidth = maxWidth
        stop()
        self.frameCount = frameCount
        self.path = path
        self.sourceWidth = width
        self.sourceHeight = height
        self.sourceFPS = fps
        self.rotation = rotation
        self.log = log
        self.startFrame = 0
        error = nil
        isStarting = true
        presenter.audio.setAudio(ClipAudioCache.audio(for: path))
        startLoop()
    }

    private func startLoop() {
        let src = LiveFrameSource()
        src.renderer = renderer
        src.highlightRecovery = highlightRecovery
        source = src
        error = nil   // a fresh run gets a fresh verdict; the previous one must not outlive it
        let generation = run.next()
        let run = self.run
        let presenter = self.presenter
        let cancelled = { run.current != generation }
        var frameIndex = startFrame   // only touched on the source's serial queue
        let startFrameSnapshot = startFrame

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
            guard let sample = FrameTiming.sampleBuffer(for: buffer, frameIndex: frameIndex, fps: fps)
            else { return }
            let shown = frameIndex
            if presenter.enqueue(sample, isCancelled: cancelled) {
                frameIndex += 1
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.currentFrame != shown { self.currentFrame = shown }
                    if self.holdAfterFirstFrame {
                        self.holdAfterFirstFrame = false
                        self.pause()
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
                if wasMetal && deliveredAny {
                    // The GPU path failed mid-stream: carry on from the frame on screen through ffmpeg.
                    self.renderer = .ffmpeg
                    self.startFrame = self.currentFrame
                    self.restart()
                    return
                }
                self.error = message
                self.isPlaying = false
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

        src.onEnd = { [weak self] in
            // Still on the decode queue: let the queued tail play out at its own pace, then loop. A
            // six-second take is easier to judge repeating than stopped.
            guard presenter.playOut(isCancelled: cancelled) else { return }
            Task { @MainActor in
                guard let self, self.run.current == generation else { return }
                if self.isPlaying {
                    self.startFrame = 0     // a loop goes back to the top, not to where play was pressed
                    self.restart()
                } else {
                    self.isStarting = false
                }
            }
        }

        do {
            try src.start(path: path, width: sourceWidth, height: sourceHeight,
                          fps: sourceFPS, rotationDegrees: rotation,
                          maxWidth: maxWidth, frameCount: frameCount,
                          log: log, startFrame: startFrame)
            geometry = src.geometry
            activeRenderer = src.activeRenderer
            isPlaying = true
            isStarting = false
        } catch {
            self.error = "\(error)"
            isPlaying = false
            isStarting = false
        }
    }

    /// Scrub. The decoder has no random access, so this re-decodes from the start and drops frames up to
    /// the target; measured 1.9 s for frame 60 of a 124-frame clip. One seek at a time: a newer request
    /// cancels the older loop rather than queueing behind it.
    func seek(to frame: Int) {
        guard frameCount > 0 else { return }
        startFrame = min(max(0, frame), frameCount - 1)
        currentFrame = startFrame
        // Scrubbing while paused must leave the player paused on the frame that was scrubbed to.
        holdAfterFirstFrame = !isPlaying
        run.next()
        source?.stop()
        source = nil
        presenter.reset()
        startLoop()
    }

    private func restart() {
        source?.stop()
        presenter.reset()
        startLoop()
    }

    /// Freeze on the current frame without tearing the layer down, so the timeline stays usable.
    func pause() {
        guard isPlaying else { return }
        run.next()
        isPlaying = false
        source?.stop()
        source = nil
        presenter.pause()
    }

    /// Continue from the frame that is on screen. The presenter restarts its clock (and the audio) at
    /// that frame, rather than treating it as an underrun on a clock that kept running while paused.
    func resume() {
        guard !isPlaying, frameCount > 0 else { return }
        startFrame = currentFrame
        isStarting = false
        presenter.reset()
        startLoop()
    }

    func togglePlayback() { isPlaying ? pause() : resume() }

    func stop() {
        run.next()
        isPlaying = false
        isStarting = false
        source?.stop()
        source = nil
        presenter.reset()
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
