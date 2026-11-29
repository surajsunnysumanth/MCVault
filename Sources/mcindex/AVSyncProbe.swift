import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MCRAWCore
import Metal
import QuartzCore

/// Headless audio/video sync probe: the real decoder, `FramePresenter` and its `AudioPlayback`, driven
/// through the transport the app has (start mid-clip, loop, pause, resume, seek), with no window.
///
/// Video position is measured, not assumed: frames carry their index in their first bytes, the layer tree
/// is composited off screen, and the observer records the moment each frame becomes the displayed image
/// (as `PacingProbe` does). At that moment it reads the presenter's clock and asks the audio renderer's
/// feed which WAV sample is queued for that clock time. Audio position is that sample over the sample
/// rate; drift is audio position minus the displayed frame's own time, `frameIndex / fps`.
///
/// What this cannot see is the loudspeaker: the sample is the one the renderer holds for that instant on
/// the shared clock, not a capture of the output. Audibility is not verified here.
@available(macOS 14.4, *)
final class AVSyncProbe {
    struct Sample {
        let wall: Double
        let frame: Int
        let clock: Double
        let wavSample: Int?
        let phase: String
    }

    let clipPath: String
    let width: Int, height: Int, rotation: Int, frameCount: Int
    let fps: Double
    let silent: Bool

    private let layer = AVSampleBufferDisplayLayer()
    private let presenter: FramePresenter
    private let lock = NSLock()
    private var generation = 0
    private var source: LiveFrameSource?
    private var lastEnqueued = 0
    private(set) var samples: [Sample] = []
    private var phase = "start"
    private(set) var audio: PCMAudio?
    private(set) var audioArrivedAt: Double?
    private(set) var events: [String] = []
    private let t0 = CACurrentMediaTime()

    init(path: String, width: Int, height: Int, rotation: Int, frameCount: Int, fps: Double,
         silent: Bool, audible: Bool) {
        clipPath = path
        self.width = width; self.height = height; self.rotation = rotation
        self.frameCount = frameCount; self.fps = fps; self.silent = silent
        presenter = FramePresenter(layer: layer)
        presenter.audio.isMuted = !audible
    }

    var now: Double { CACurrentMediaTime() - t0 }
    private func note(_ s: String) { lock.lock(); events.append(String(format: "%6.3fs  %@", now, s)); lock.unlock() }
    private func setPhase(_ p: String) { lock.lock(); phase = p; lock.unlock() }

    // MARK: transport, as LivePlayerController does it

    func play(from frame: Int, phase p: String) {
        lock.lock(); generation += 1; let gen = generation; lock.unlock()
        source?.stop()
        presenter.reset()
        setPhase(p)
        note("play from frame \(frame) [\(p)]")
        let src = LiveFrameSource()
        src.renderer = .metal
        source = src
        let cancelled = { [unowned self] in self.lock.withLock { self.generation != gen } }
        var index = frame
        src.onPixelBuffer = { [unowned self] pb in
            guard !cancelled() else { return }
            PacingProbe.stamp(pb, index: index)
            guard let s = FrameTiming.sampleBuffer(for: pb, frameIndex: index, fps: fps) else { return }
            if presenter.enqueue(s, isCancelled: cancelled) {
                lock.lock(); lastEnqueued = index; lock.unlock()
                index += 1
            }
        }
        let path = clipPath
        src.onAudio = { [weak self] pcm in
            guard let self, !self.silent else { return }
            ClipAudioCache.store(pcm, for: path)
            self.lock.lock(); self.audio = pcm; self.audioArrivedAt = self.audioArrivedAt ?? self.now; self.lock.unlock()
            self.note("sidecar harvested: \(pcm.formatName), \(pcm.frameCount) frames")
            self.presenter.audio.setAudio(pcm)
        }
        src.onEnd = { [unowned self] in
            guard presenter.playOut(isCancelled: cancelled) else { return }
            DispatchQueue.main.async { if !cancelled() { self.onLoop?() } }
        }
        do {
            try src.start(path: clipPath, width: width, height: height, fps: fps, rotationDegrees: rotation,
                          frameCount: frameCount, startFrame: frame)
        } catch { note("start failed: \(error)") }
    }

    var onLoop: (() -> Void)?

    func pause() {
        lock.lock(); generation += 1; let last = lastEnqueued; lock.unlock()
        source?.stop(); source = nil
        presenter.pause()
        setPhase("paused")
        note("pause (last handed over: frame \(last))")
    }

    func resume(phase p: String) {
        lock.lock(); let from = lastEnqueued; lock.unlock()
        play(from: from, phase: p)
    }

    func stop() {
        lock.lock(); generation += 1; lock.unlock()
        source?.stop(); source = nil
        presenter.reset()
    }

    var displayedFrame: Int? { lock.withLock { samples.last?.frame } }
    var currentPhase: String { lock.withLock { phase } }

    // MARK: run

    /// Runs `script` on the main thread each turn until it returns false (or `limit` seconds pass).
    func run(limit: Double = 90, script: (AVSyncProbe) -> Bool) {
        let renderer = layer.sampleBufferRenderer
        var done = false
        let observer = Thread { [unowned self] in
            var last = -1
            while !self.lock.withLock({ done }) {
                if let pb = renderer.displayedPixelBuffer(), let idx = PacingProbe.readStamp(pb), idx != last {
                    last = idx
                    let clock = presenter.synchronizer.currentTime()
                    let wav = presenter.audio.scheduledSample(at: clock)
                    let s = Sample(wall: now, frame: idx, clock: CMTimeGetSeconds(clock), wavSample: wav,
                                   phase: currentPhase)
                    lock.lock(); samples.append(s); lock.unlock()
                }
                usleep(500)
            }
        }
        observer.start()

        var compositor: CARenderer?
        if let device = MTLCreateSystemDefaultDevice() {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 720, height: 540,
                                                                mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            if let tex = device.makeTexture(descriptor: desc) {
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: 720, height: 540)
                layer.frame = root.bounds
                root.addSublayer(layer)
                let r = CARenderer(mtlTexture: tex, options: nil)
                r.layer = root
                r.bounds = root.bounds
                compositor = r
            }
        }
        while now < limit {
            CATransaction.flush()
            if let r = compositor {
                r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                r.addUpdate(r.bounds)
                r.render()
                r.endFrame()
            }
            CFRunLoopRunInMode(.defaultMode, 0.004, false)
            if !script(self) { break }
            if presenter.synchronizer.rate > 0, CMTimeGetSeconds(presenter.synchronizer.currentTime()) > 0.5 {
                relativeRates.append(CMSyncGetRelativeRate(presenter.synchronizer.timebase,
                                                           relativeTo: CMClockGetHostTimeClock()))
            }
        }
        lock.lock(); done = true; lock.unlock()
        stop()
        usleep(50_000)
    }

    /// The shared clock's rate against the host clock while playing. With an audio renderer attached the
    /// synchronizer follows the audio device, so this sits a few ppm off 1.0 rather than exactly on it.
    private var relativeRates: [Double] = []
    var timebaseDescription: String {
        let running = relativeRates.filter { $0 > 0.5 }.sorted()
        guard !running.isEmpty else { return "never ran" }
        return String(format: "rate vs host clock while playing: median %.6f over %d readings",
                      running[running.count / 2], running.count)
    }

    var streamDescription: AudioStreamBasicDescription? { presenter.audio.streamDescription }
}
