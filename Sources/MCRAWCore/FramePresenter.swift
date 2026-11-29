import AVFoundation
import CoreMedia
import Foundation

/// Puts frames on an `AVSampleBufferDisplayLayer` at their presentation time.
///
/// The layer only honours PTS when a clock drives it. With no `controlTimebase` and no synchronizer its
/// timebase is the host clock (seconds since boot), so a stream whose PTS starts at zero is thousands of
/// seconds "late" on arrival and every sample is shown the moment it is enqueued: playback runs at
/// decode speed (~31 fps for 24 fps footage, ~29% fast). Here an `AVSampleBufferRenderSynchronizer` owns
/// the clock, started at the first frame's PTS once a short pre-roll is queued, so decoder start-up is
/// not counted as playback time and early decode hiccups don't make the opening frames late.
///
/// A frame that arrives after its time (a decoder stall: cold disk, GPU contention) is an underrun. The
/// clock pauses at that frame and pre-rolls again, so the picture holds and then resumes at clip speed;
/// left running, the clock would have the layer show every overdue frame at once, a fast-forward burst.
///
/// `enqueue` blocks the caller (the decode queue) until the renderer wants more data: the clock, not
/// the decoder, sets the pace, and memory stays flat.
///
/// Audio rides the same clock (`audio`, a renderer on this synchronizer). The first frame enqueued after
/// a `reset` starts it at that frame's PTS, so playing from frame 0, looping, seeking and resuming all
/// begin audio at `frameIndex / fps` with no separate bookkeeping; an underrun pauses both together.
public final class FramePresenter {
    public let layer: AVSampleBufferDisplayLayer
    public let synchronizer = AVSampleBufferRenderSynchronizer()
    public let audio: AudioPlayback
    private let lock = NSLock()
    private var gate: PlaybackGate

    public init(layer: AVSampleBufferDisplayLayer, prerollFrames: Int = 3) {
        self.layer = layer
        gate = PlaybackGate(prerollFrames: prerollFrames)
        synchronizer.addRenderer(layer)
        audio = AudioPlayback(synchronizer: synchronizer)
    }

    /// Current position of the playback clock.
    public var currentTime: CMTime { synchronizer.currentTime() }

    /// Returns false if `isCancelled` became true before the frame could be enqueued.
    @discardableResult
    public func enqueue(_ sample: CMSampleBuffer, isCancelled: () -> Bool) -> Bool {
        let renderer = layer.sampleBufferRenderer
        while !renderer.isReadyForMoreMediaData {
            // A full queue before pre-roll completes means the renderer wants the clock running now.
            startClockIfNeeded(force: true)
            if isCancelled() { return false }
            usleep(2000)
        }
        if isCancelled() { return false }

        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        lock.lock()
        let first = gate.firstPTS == nil
        let late = gate.isLate(pts: pts, clock: synchronizer.currentTime())
        if late { gate.underrun(at: pts) }
        lock.unlock()
        if late { synchronizer.setRate(0, time: pts) }
        if first { audio.start(at: CMTimeGetSeconds(pts)) }

        renderer.enqueue(sample)
        lock.lock()
        gate.enqueued(pts: pts, duration: CMSampleBufferGetDuration(sample))
        lock.unlock()
        startClockIfNeeded(force: false)
        return true
    }

    /// End of stream: start the clock if pre-roll never filled (a clip shorter than pre-roll), then wait
    /// until the last queued frame has had its full duration on screen. Returns false if cancelled.
    ///
    /// The wait is bounded. Restarting a loop used to hang off an unbounded wait for the presentation
    /// clock to pass the last frame; if that clock stops once the queue empties (rate 0, a stalled
    /// renderer), the wait never returns, the restart never runs and the preview simply ends — which is
    /// what "it wasn't looping" looked like. The tail is at most a few frames, so a couple of seconds is
    /// generous; past that we restart anyway rather than leave the clip dead.
    @discardableResult
    public func playOut(isCancelled: () -> Bool, maxWait: Double = 2.0) -> Bool {
        startClockIfNeeded(force: true)
        let deadline = Date().addingTimeInterval(maxWait)
        while true {
            if isCancelled() { return false }
            lock.lock(); let done = gate.playedOut(at: synchronizer.currentTime()); lock.unlock()
            if done { return true }
            if Date() >= deadline { return true }
            usleep(5000)
        }
    }

    /// Stop the clock and drop queued frames. The next `enqueue` pre-rolls again and restarts the clock at
    /// that frame's PTS, which is what a loop back to frame 0 needs.
    public func reset() {
        audio.stop()
        synchronizer.setRate(0, time: .zero)
        layer.sampleBufferRenderer.flush()
        lock.lock(); gate.reset(); lock.unlock()
    }

    /// Pause: audio stops now; the frames already queued finish playing, so the picture comes to rest on
    /// the last frame handed over, which is the one the transport resumes from.
    public func pause() {
        audio.stop()
    }

    private func startClockIfNeeded(force: Bool) {
        lock.lock()
        let start = gate.shouldStart(force: force)
        if start != nil { gate.started() }
        lock.unlock()
        if let start { synchronizer.setRate(1.0, time: start) }
    }
}

/// When the presentation clock starts and when a stream has finished playing — the decisions behind
/// `FramePresenter`, kept free of AVFoundation so they can be tested.
public struct PlaybackGate {
    public let prerollFrames: Int
    public private(set) var queued = 0
    public private(set) var running = false
    public private(set) var firstPTS: CMTime?
    public private(set) var endTime: CMTime?

    public init(prerollFrames: Int) { self.prerollFrames = max(1, prerollFrames) }

    public mutating func enqueued(pts: CMTime, duration: CMTime) {
        if firstPTS == nil { firstPTS = pts }
        queued += 1
        let end = duration.isValid ? pts + duration : pts
        if endTime == nil || end > endTime! { endTime = end }
    }

    /// The time to start the clock at, or nil if it should keep waiting (or is already running).
    /// `force` starts it with whatever is queued: the renderer is full, or the stream has ended.
    public func shouldStart(force: Bool) -> CMTime? {
        guard !running, let first = firstPTS else { return nil }
        return force || queued >= prerollFrames ? first : nil
    }

    public mutating func started() { running = true }

    /// A frame whose time has already passed on a running clock.
    public func isLate(pts: CMTime, clock: CMTime) -> Bool { running && pts < clock }

    /// Stop and pre-roll again from `pts`; the queue behind the clock is empty, so count afresh.
    public mutating func underrun(at pts: CMTime) {
        running = false
        queued = 0
        firstPTS = pts
    }

    /// True once the clock has passed the end of the last queued frame.
    public func playedOut(at clock: CMTime) -> Bool {
        guard let end = endTime else { return true }
        return running && clock >= end
    }

    public mutating func reset() { self = PlaybackGate(prerollFrames: prerollFrames) }
}

/// Measured presentation rate, from (frameIndex, wall-clock seconds) pairs of frames as they appeared.
///
/// The rate is a least-squares fit of time against index, so one late first frame or a coarse sample
/// at either end cannot skew it the way a first/last difference would.
public struct PacingStats {
    public let frameSpan: Int
    public let wallSeconds: Double
    public let expectedSeconds: Double
    /// Fitted seconds per frame; 0 when there are fewer than two points.
    public let secondsPerFrame: Double
    /// Worst deviation of any frame from the fitted line, seconds.
    public let maxJitter: Double
    /// The rate the frames were stamped for.
    public let fps: Double

    public init(displayed: [(index: Int, at: Double)], fps: Double) {
        let rate = fps > 0 ? fps : 24
        self.fps = rate
        guard let first = displayed.first, let last = displayed.last, displayed.count > 1 else {
            frameSpan = 0; wallSeconds = 0; expectedSeconds = 0; secondsPerFrame = 0; maxJitter = 0; return
        }
        frameSpan = last.index - first.index
        wallSeconds = last.at - first.at
        expectedSeconds = Double(frameSpan) / rate

        let n = Double(displayed.count)
        let mx = displayed.reduce(0.0) { $0 + Double($1.index) } / n
        let my = displayed.reduce(0.0) { $0 + $1.at } / n
        var sxy = 0.0, sxx = 0.0
        for p in displayed {
            sxy += (Double(p.index) - mx) * (p.at - my)
            sxx += (Double(p.index) - mx) * (Double(p.index) - mx)
        }
        let slope = sxx > 0 ? sxy / sxx : 0
        secondsPerFrame = slope
        maxJitter = displayed.map { abs($0.at - (my + slope * (Double($0.index) - mx))) }.max() ?? 0
    }

    public var presentedFPS: Double { secondsPerFrame > 0 ? 1 / secondsPerFrame : 0 }
    /// 1.0 = real time; >1 plays fast.
    public var speedRatio: Double { presentedFPS / fps }

    public func isRealTime(tolerance: Double = 0.01) -> Bool {
        frameSpan > 0 && abs(speedRatio - 1) <= tolerance
    }

    /// Split at any on-screen hold longer than `stall` seconds. A rebuffer after a decoder stall is a
    /// freeze, not a rate error, so each run between freezes is judged on its own.
    public static func segments(_ displayed: [(index: Int, at: Double)],
                                stall: Double = 0.5) -> [[(index: Int, at: Double)]] {
        var out: [[(index: Int, at: Double)]] = []
        var current: [(index: Int, at: Double)] = []
        for p in displayed {
            if let last = current.last, p.at - last.at > stall { out.append(current); current = [] }
            current.append(p)
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

extension FrameTiming {
    /// Wrap a pixel buffer in a sample buffer stamped for `frameIndex` at `fps`. No DisplayImmediately
    /// attachment: the presenter's clock decides when it shows.
    public static func sampleBuffer(for buffer: CVPixelBuffer, frameIndex: Int, fps: Double) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescriptionOut: &format) == noErr, let format else { return nil }

        var timing = CMSampleTimingInfo(
            duration: duration(fps: fps),
            presentationTimeStamp: presentationTime(frameIndex: frameIndex, fps: fps),
            decodeTimeStamp: .invalid)

        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sample) == noErr, let sample else { return nil }
        return sample
    }
}

/// Answers "am I running the build I think I am" without opening a debugger: the executable's own
/// modification time, shown in the status bar.
public enum BuildStamp {
    public static var text: String {
        let path = CommandLine.arguments.first ?? ""
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attrs[.modificationDate] as? Date else { return "dev" }
        let f = DateFormatter()
        f.dateFormat = "d MMM HH:mm"
        return "build " + f.string(from: date)
    }
}
