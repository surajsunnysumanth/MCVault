import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MCRAWCore
import Metal
import QuartzCore

/// Headless presentation-timing probe.
///
/// Enqueues frames into a real `AVSampleBufferDisplayLayer`, composites its layer tree with a `CARenderer`
/// into a Metal texture (no window, nothing on screen), and polls the renderer's `displayedPixelBuffer()`
/// to record the wall-clock moment each frame is actually the displayed image. Every frame carries its
/// index in its first luma bytes, so the observer knows exactly which one it is looking at. This measures
/// presentation, not enqueueing — the two differ precisely when the layer is unpaced.
@available(macOS 14.4, *)
enum PacingProbe {
    /// `baseline` reproduces the pre-fix controller (no clock); `fixed` goes through `FramePresenter`.
    enum Mode: String { case baseline, fixed }

    struct Result {
        var displayed: [(index: Int, at: Double)] = []
        var enqueued = 0
        var dropped = 0
        /// PTS minus renderer clock at the moment of enqueue. Negative = the frame is already late, so the
        /// layer shows it on arrival instead of at its time.
        var leads: [Double] = []
    }

    /// Something that yields frames: synthetic at a fixed rate, or the real decode chain.
    enum Feed {
        case synthetic(frames: Int, producerFPS: Double)
        /// `renderer` .metal feeds the GPU path's own pixel buffers; `maxWidth` 0 is native resolution.
        case clip(path: String, width: Int, height: Int, rotation: Int, frames: Int,
                  renderer: LiveFrameSource.Renderer = .ffmpeg, maxWidth: Int = PacingProbe.width)
    }

    static let width = 720
    static let height = 540

    /// First bytes of the image: plane 0 of NV12, or the first pixel of a BGRA buffer.
    static func head(_ pb: CVPixelBuffer) -> UnsafeMutableRawPointer? {
        CVPixelBufferIsPlanar(pb) ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb)
    }

    static func stamp(_ pb: CVPixelBuffer, index: Int) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        if let y = head(pb) {
            var v = UInt32(index)
            memcpy(y, &v, 4)
        }
    }

    static func readStamp(_ pb: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let y = head(pb) else { return nil }
        var v: UInt32 = 0
        memcpy(&v, y, 4)
        return Int(v)
    }

    static func grey(width: Int, height: Int) -> CVPixelBuffer? {
        guard let pb = NV12.makeBuffer(width: width, height: height) else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        for plane in 0 ..< 2 {
            if let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane) {
                memset(base, 128, CVPixelBufferGetBytesPerRowOfPlane(pb, plane) * CVPixelBufferGetHeightOfPlane(pb, plane))
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return pb
    }

    static func run(mode: Mode, feed: Feed, fps: Double) throws -> Result {
        let layer = AVSampleBufferDisplayLayer()
        let presenter = mode == .fixed ? FramePresenter(layer: layer) : nil
        let renderer = layer.sampleBufferRenderer
        let lock = NSLock()
        var result = Result()
        var done = false
        var producing = true
        var lastIndex = -1
        let t0 = CACurrentMediaTime()

        // One frame in, timestamped and handed to the layer the way the controller does it.
        let submit: (CVPixelBuffer, Int) -> Void = { pb, i in
            stamp(pb, index: i)
            guard let sample = FrameTiming.sampleBuffer(for: pb, frameIndex: i, fps: fps) else { return }
            switch mode {
            case .baseline:
                // The pre-fix LivePlayerController: no clock, spin up to 800 ms, then drop.
                var spins = 0
                while !layer.isReadyForMoreMediaData {
                    if spins > 400 { lock.lock(); result.dropped += 1; lock.unlock(); return }
                    usleep(2000); spins += 1
                }
                layer.enqueue(sample)
            case .fixed:
                guard presenter!.enqueue(sample, isCancelled: { false }) else { return }
            }
            let lead = CMTimeGetSeconds(FrameTiming.presentationTime(frameIndex: i, fps: fps))
                - CMTimeGetSeconds(renderer.timebase.time)
            lock.lock(); result.enqueued += 1; result.leads.append(lead); lastIndex = i; lock.unlock()
        }

        // Observer: what is the renderer displaying right now?
        let observer = Thread {
            var last = -1
            while true {
                lock.lock(); let finished = done; lock.unlock()
                if finished { break }
                if let pb = renderer.displayedPixelBuffer(), let idx = readStamp(pb), idx != last {
                    last = idx
                    lock.lock(); result.displayed.append((idx, CACurrentMediaTime() - t0)); lock.unlock()
                }
                usleep(1000)
            }
        }
        observer.start()

        var source: LiveFrameSource?
        switch feed {
        case .synthetic(let frames, let producerFPS):
            // PACING_STALL=<frame>:<ms> freezes the producer before that frame, like a cold disk read.
            let stall = ProcessInfo.processInfo.environment["PACING_STALL"]?.split(separator: ":")
                .compactMap { Int($0) }
            Thread {
                var shift = 0.0
                for i in 0 ..< frames {
                    if let st = stall, st.count == 2, st[0] == i {
                        usleep(useconds_t(st[1] * 1000)); shift += Double(st[1]) / 1000
                    }
                    let wait = t0 + shift + Double(i) / producerFPS - CACurrentMediaTime()
                    if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                    if let pb = grey(width: width, height: height) { submit(pb, i) }
                }
                lock.lock(); producing = false; lock.unlock()
            }.start()
        case .clip(let path, let w, let h, let rotation, let frames, let renderer, let maxWidth):
            let src = LiveFrameSource()
            src.renderer = renderer
            source = src
            var i = 0
            src.onPixelBuffer = { pb in
                guard i < frames else { return }
                submit(pb, i)
                i += 1
                if i == frames { lock.lock(); producing = false; lock.unlock() }
            }
            src.onFrame = { ptr, _ in
                guard i < frames, let geo = src.geometry,
                      let pb = NV12.makeBuffer(width: geo.width, height: geo.height) else { return }
                NV12.write(ptr, width: geo.width, height: geo.height, into: pb)
                submit(pb, i)
                i += 1
                if i == frames { lock.lock(); producing = false; lock.unlock() }
            }
            src.onEnd = { lock.lock(); producing = false; lock.unlock() }
            try src.start(path: path, width: w, height: h, fps: fps, rotationDegrees: rotation, maxWidth: maxWidth,
                          frameCount: frames)
            print("feed: \(src.geometry.map { "\($0.width)x\($0.height)" } ?? "?"), renderer \(src.activeRenderer.rawValue)")
        }

        // Headless compositor: render the layer tree into a Metal texture, no window.
        var compositor: CARenderer?
        if let device = MTLCreateSystemDefaultDevice() {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                height: height, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            if let tex = device.makeTexture(descriptor: desc) {
                let root = CALayer()
                root.frame = CGRect(x: 0, y: 0, width: width, height: height)
                layer.frame = root.bounds
                root.addSublayer(layer)
                let r = CARenderer(mtlTexture: tex, options: nil)
                r.layer = root
                r.bounds = root.bounds
                compositor = r
            }
        }

        // Main thread: composite and turn the run loop until the last enqueued frame has been shown.
        var tailDeadline: Double?
        while true {
            CATransaction.flush()
            if let r = compositor {
                r.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                r.addUpdate(r.bounds)
                r.render()
                r.endFrame()
            }
            CFRunLoopRunInMode(.defaultMode, 0.004, false)

            lock.lock()
            let stillProducing = producing
            let shownLast = result.displayed.last?.index
            let last = lastIndex
            lock.unlock()
            if !stillProducing {
                if tailDeadline == nil { tailDeadline = CACurrentMediaTime() + 3 }
                if shownLast == last || CACurrentMediaTime() > tailDeadline! { break }
            }
            if CACurrentMediaTime() - t0 > 120 { break }
        }
        usleep(60_000)
        lock.lock(); done = true; lock.unlock()
        source?.stop()
        presenter?.reset()
        lock.lock(); defer { lock.unlock() }
        return result
    }

    static func report(_ r: Result, mode: Mode, fps: Double) -> (text: String, ok: Bool) {
        // Frame 0 goes up as soon as it is enqueued and is held through pre-roll while the clock is
        // stopped. That is start-up, not playback rate, so fit from frame 1 and report the hold apart.
        let running = r.displayed.filter { $0.index > 0 }
        let stats = PacingStats(displayed: running, fps: fps)
        let hold = r.displayed.first.flatMap { f in running.first.map { $0.at - f.at } } ?? 0
        // Frame-to-frame gaps between consecutive indices: quantised by the compositor loop, but their
        // median should sit on the nominal frame duration.
        var gaps: [Double] = []
        for (a, b) in zip(running, running.dropFirst()) where b.index == a.index + 1 { gaps.append(b.at - a.at) }
        gaps.sort()
        let median = gaps.isEmpty ? 0 : gaps[gaps.count / 2]
        let shown = Set(r.displayed.map(\.index))
        let missing = r.enqueued - shown.count
        let late = r.leads.filter { $0 < 0 }.count
        let minLead = r.leads.min() ?? 0
        let segments = PacingStats.segments(running).filter { $0.count >= 24 }
        let segmentStats = segments.map { PacingStats(displayed: $0, fps: fps) }
        let ok = (segments.count > 1 ? segmentStats.allSatisfy { $0.isRealTime() } : stats.isRealTime())
            && missing <= 1
        var segText = ""
        if segments.count > 1 {
            for (seg, st) in zip(segments, segmentStats) {
                segText += String(format: "\n  segment #%d..#%d (between stalls): %.3f fps -> %.1f%% speed",
                                  seg.first!.index, seg.last!.index, st.presentedFPS, st.speedRatio * 100)
            }
        }
        if let dump = ProcessInfo.processInfo.environment["PACING_DUMP"] {
            var out = "index,shown_at,lead_at_enqueue\n"
            for d in r.displayed {
                out += String(format: "%d,%.4f,%.4f\n", d.index, d.at, d.index < r.leads.count ? r.leads[d.index] : .nan)
            }
            try? out.write(toFile: dump, atomically: true, encoding: .utf8)
        }
        let text = String(format: """
            %@: enqueued %d, displayed %d distinct (missing %d), dropped %d
              frame 0 held %.0f ms before frame 1 (pre-roll; nominal frame %.1f ms)
              frames 1..%d: %.3fs wall for %d intervals; real time would be %.3fs
              fitted presentation rate %.3f fps vs clip %.3f fps -> %.1f%% speed
              frame gap median %.1f ms, max deviation from fit %.1f ms
              renderer lead at enqueue: min %+.3fs, %d/%d frames already late%@
            """, mode.rawValue, r.enqueued, shown.count, missing, r.dropped,
            hold * 1000, 1000 / fps,
            running.last?.index ?? 0, stats.wallSeconds, stats.frameSpan, stats.expectedSeconds,
            stats.presentedFPS, fps, stats.speedRatio * 100,
            median * 1000, stats.maxJitter * 1000,
            minLead, late, r.leads.count,
            segText + (ok ? "\n  RESULT: real time" : "\n  RESULT: WRONG SPEED"))
        return (text, ok)
    }
}
