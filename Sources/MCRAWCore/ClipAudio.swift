import AVFoundation
import CoreMedia
import Foundation

/// A clip's audio as the decoder writes it: interleaved little-endian signed PCM, whole sample frames only.
///
/// `mcraw4vulkan pipe` drops `<stem>-BT2020-AppleLog-audio.wav` into its working directory. Measured: it
/// is a BW64 file (RF64 layout, sizes in a `ds64` chunk), pcm_s16le 48 kHz stereo, and it appears when the
/// decoder exits, ~2.3 s after the last frame, not while frames are flowing. The parser takes RIFF, RF64
/// and BW64, and a file cut short (still being written, or killed) yields the whole frames it has.
public struct PCMAudio: Equatable {
    public let container: String
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let samples: Data

    public var bytesPerFrame: Int { channels * bitsPerSample / 8 }
    public var frameCount: Int { bytesPerFrame > 0 ? samples.count / bytesPerFrame : 0 }
    public var duration: Double { sampleRate > 0 ? Double(frameCount) / Double(sampleRate) : 0 }
    /// What `ffprobe` would call it.
    public var formatName: String { "pcm_s\(bitsPerSample)le, \(sampleRate) Hz, \(channels) ch (\(container))" }

    public enum Err: Error, CustomStringConvertible {
        case notWAV, noFormat, unsupported(String), noData

        public var description: String {
            switch self {
            case .notWAV: return "not a RIFF/RF64/BW64 WAVE file"
            case .noFormat: return "no fmt chunk before data"
            case .unsupported(let m): return "unsupported: \(m)"
            case .noData: return "no data chunk"
            }
        }
    }

    public init(container: String = "RIFF", sampleRate: Int, channels: Int, bitsPerSample: Int, samples: Data) {
        self.container = container
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.samples = samples
    }

    /// A plain RIFF WAV of these samples. The decoder writes its sidecar as a stream (sizes left open, or
    /// RF64), which AVFoundation will not open; this is the same sound with a header it reads.
    public func wavData() -> Data {
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + samples.count))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16)
        put16(1); put16(UInt16(channels)); put32(UInt32(sampleRate))
        put32(UInt32(sampleRate * bytesPerFrame)); put16(UInt16(bytesPerFrame)); put16(UInt16(bitsPerSample))
        d.append(contentsOf: Array("data".utf8)); put32(UInt32(samples.count))
        d.append(samples)
        return d
    }

    public static func load(_ url: URL) throws -> PCMAudio {
        try parseWAV(try Data(contentsOf: url))
    }

    /// The sound that belongs with `frames` of a clip shown at `fps`.
    public func part(_ frames: ClosedRange<Int>, fps: Double) -> PCMAudio {
        let a = min(frameCount, AVSync.sample(forFrame: frames.lowerBound, fps: fps, sampleRate: sampleRate))
        let b = min(frameCount, AVSync.sample(forFrame: frames.upperBound + 1, fps: fps, sampleRate: sampleRate))
        let at = samples.startIndex
        return PCMAudio(container: container, sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample,
                        samples: samples.subdata(in: at + a * bytesPerFrame ..< at + max(a, b) * bytesPerFrame))
    }

    /// A raw clip's whole sound without playing it through. The decoder writes all of it after its last frame, whatever
    /// frame it began at, so it is asked for the last one only. Nil without sound, or with a decoder that cannot begin there.
    public static func ofRaw(path: String, frames: Int) -> PCMAudio? {
        guard frames > 0, LiveFrameSource.startsAnywhere else { return nil }
        let fm = FileManager.default, work = fm.temporaryDirectory.appendingPathComponent("mcvault-sound-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? fm.removeItem(at: work) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: LiveFrameSource.mcraw4vulkan)
        p.arguments = ["pipe", "--gpu", "--start-frame", "\(frames - 1)", path]
        p.currentDirectoryURL = work
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let deadline = Date().addingTimeInterval(60)
        while p.isRunning, Date() < deadline { usleep(20_000) }
        if p.isRunning { p.terminate(); return nil }
        guard let wav = sidecar(in: work), let pcm = try? load(wav), pcm.frameCount > 0 else { return nil }
        return pcm
    }

    /// The decoder's audio sidecar in `directory`, if it has written one.
    public static func sidecar(in directory: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.first { $0.hasSuffix("-audio.wav") }.map { directory.appendingPathComponent($0) }
    }

    public static func parseWAV(_ d: Data) throws -> PCMAudio {
        let bytes = [UInt8](d)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> UInt64 { (0 ..< 4).reduce(0) { $0 | UInt64(bytes[at + $1]) << (8 * $1) } }
        func u64(_ at: Int) -> UInt64 { u32(at) | u32(at + 4) << 32 }
        func tag(_ at: Int) -> String { String(decoding: bytes[at ..< at + 4], as: UTF8.self) }

        guard bytes.count >= 12, ["RIFF", "RF64", "BW64"].contains(tag(0)), tag(8) == "WAVE" else { throw Err.notWAV }
        var dataSize64: UInt64?
        var fmt: (rate: Int, channels: Int, bits: Int)?
        var pos = 12
        while pos + 8 <= bytes.count {
            let id = tag(pos)
            var size = u32(pos + 4)
            let body = pos + 8
            switch id {
            case "ds64" where body + 16 <= bytes.count:
                dataSize64 = u64(body + 8)        // riffSize, then dataSize, then sampleCount
            case "fmt " where body + 16 <= bytes.count:
                var format = u16(body)
                if format == 0xFFFE, size >= 26, body + 26 <= bytes.count { format = u16(body + 24) }  // extensible
                let bits = u16(body + 14)
                guard format == 1, bits == 16 else { throw Err.unsupported("format \(format), \(bits) bits") }
                fmt = (Int(u32(body + 4)), u16(body + 2), bits)
            case "data":
                guard let f = fmt else { throw Err.noFormat }
                guard f.channels > 0, f.rate > 0 else { throw Err.unsupported("\(f.channels) ch at \(f.rate) Hz") }
                if size == 0xFFFF_FFFF, let ds = dataSize64 { size = ds }
                let frameBytes = f.channels * f.bits / 8
                let available = min(UInt64(bytes.count - body), size)
                let whole = Int(available) / frameBytes * frameBytes
                return PCMAudio(container: tag(0), sampleRate: f.rate, channels: f.channels, bitsPerSample: f.bits,
                                samples: d.subdata(in: d.startIndex + body ..< d.startIndex + body + whole))
            default:
                break
            }
            pos = body + Int(min(size, UInt64(Int.max / 2))) + Int(size & 1)
        }
        throw Err.noData
    }
}

/// Where audio sits relative to frames. Both are positions on the presenter's clock: frame `n` is shown at
/// `n / fps` (`FrameTiming`), and sample `s` is stamped `s / sampleRate`, so the two line up by
/// construction and a playback that starts at frame `n` starts its audio at the sample for `n / fps`.
public enum AVSync {
    /// The first audio sample to play when the clock starts at `time` (seconds).
    public static func sample(at time: Double, sampleRate: Int) -> Int {
        max(0, Int((time * Double(sampleRate)).rounded()))
    }

    /// The audio sample that belongs with frame `frameIndex`: its PTS, in samples.
    public static func sample(forFrame frameIndex: Int, fps: Double, sampleRate: Int) -> Int {
        sample(at: CMTimeGetSeconds(FrameTiming.presentationTime(frameIndex: frameIndex, fps: fps)),
               sampleRate: sampleRate)
    }

    public static func time(ofSample sample: Int, sampleRate: Int) -> CMTime {
        CMTime(value: CMTimeValue(sample), timescale: CMTimeScale(sampleRate))
    }
}

/// Feeds a clip's PCM to an `AVSampleBufferAudioRenderer` on the presenter's synchronizer.
///
/// No second clock: the renderer is attached to the same `AVSampleBufferRenderSynchronizer` that paces the
/// frames, every buffer carries its clip-time PTS, and the synchronizer plays each one when its clock
/// gets there. So audio starts when the clock starts at the first frame, stops when an underrun stops it,
/// and lines up with `frameIndex / fps` without anything here measuring time.
///
/// Audio may turn up after playback has begun (the sidecar is written at decoder exit, so on a clip's
/// first pass it arrives during the second); it then joins at the clock's current position. With no audio
/// at all, `start` just records where playback began and nothing else happens.
public final class AudioPlayback {
    public let renderer = AVSampleBufferAudioRenderer()
    private let synchronizer: AVSampleBufferRenderSynchronizer
    private let queue = DispatchQueue(label: "mcvault.audio.feed", qos: .userInitiated)
    /// 50 ms per sample buffer.
    static let chunkSeconds = 0.05
    /// How far ahead of a running clock audio that arrives mid-playback is joined.
    static let joinLead = 0.1

    // Touched only on `queue`.
    private var pcm: PCMAudio?
    private var format: CMAudioFormatDescription?
    private var origin: Double?       // clip time playback started at; nil when stopped
    private var next = 0              // next sample frame to enqueue
    private var observer: NSObjectProtocol?

    /// Enqueued since the last flush, for diagnostics: (first sample, count), in order.
    private let logLock = NSLock()
    private var chunks: [(start: Int, count: Int)] = []
    private var rate = 48_000

    public init(synchronizer: AVSampleBufferRenderSynchronizer) {
        self.synchronizer = synchronizer
        // The default would hold the clock until the audio renderer has data. A silent clip, or one whose
        // sidecar has not arrived yet, must not stall the picture.
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        synchronizer.addRenderer(renderer)
        // An output device change makes the renderer drop what it holds; refill from where it stopped.
        observer = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferAudioRendererWasFlushedAutomatically, object: renderer, queue: nil
        ) { [weak self] note in
            let at = (note.userInfo?[AVSampleBufferAudioRendererFlushTimeKey] as? NSValue)?.timeValue
            self?.queue.async { self?.refill(from: at.map(CMTimeGetSeconds)) }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        renderer.stopRequestingMediaData()
    }

    public var isMuted: Bool {
        get { renderer.isMuted }
        set { renderer.isMuted = newValue }
    }

    /// Hand over (or replace) the clip's audio. If playback is running it joins at the clock.
    public func setAudio(_ audio: PCMAudio?) {
        queue.async { [self] in
            guard audio != pcm else { return }
            pcm = audio
            format = audio.flatMap(Self.formatDescription)
            logLock.lock(); rate = audio?.sampleRate ?? 48_000; logLock.unlock()
            if origin != nil { refill(from: nil) }
        }
    }

    /// Playback has started (or restarted) at clip time `time`: the first frame's PTS.
    public func start(at time: Double) {
        queue.async { [self] in
            origin = time
            refill(from: time)
        }
    }

    /// Pause, stop, or the moment before a seek: nothing queued survives.
    public func stop() {
        queue.async { [self] in
            origin = nil
            renderer.stopRequestingMediaData()
            renderer.flush()
            logLock.lock(); chunks.removeAll(); logLock.unlock()
        }
    }

    /// Diagnostics: the sample stamped for clock time `time`, if it is in the renderer's queue right now.
    public func scheduledSample(at time: CMTime) -> Int? {
        logLock.lock(); defer { logLock.unlock() }
        let s = AVSync.sample(at: CMTimeGetSeconds(time), sampleRate: rate)
        return chunks.contains { s >= $0.start && s < $0.start + $0.count } ? s : nil
    }

    /// Diagnostics: the PTS just past the last enqueued sample.
    public var enqueuedEnd: CMTime? {
        logLock.lock(); defer { logLock.unlock() }
        return chunks.last.map { AVSync.time(ofSample: $0.start + $0.count, sampleRate: rate) }
    }

    /// Diagnostics: the format the renderer is being fed.
    public var streamDescription: AudioStreamBasicDescription? {
        queue.sync { format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee } }
    }

    /// Restart the feed at `time`, or wherever the clock is now if nil (or ahead of `time`).
    private func refill(from time: Double?) {
        renderer.stopRequestingMediaData()
        renderer.flush()
        logLock.lock(); chunks.removeAll(); logLock.unlock()
        guard let origin, let pcm, format != nil else { return }
        var at = max(origin, time ?? origin)
        let clock = CMTimeGetSeconds(synchronizer.currentTime())
        if time == nil, clock >= origin { at = max(at, clock + (synchronizer.rate > 0 ? Self.joinLead : 0)) }
        next = AVSync.sample(at: at, sampleRate: pcm.sampleRate)
        renderer.requestMediaDataWhenReady(on: queue) { [weak self] in self?.feed() }
    }

    private func feed() {
        guard origin != nil, let pcm, let format else { renderer.stopRequestingMediaData(); return }
        let chunk = max(1, Int(Double(pcm.sampleRate) * Self.chunkSeconds))
        while renderer.isReadyForMoreMediaData {
            guard next < pcm.frameCount else { renderer.stopRequestingMediaData(); return }
            let n = min(chunk, pcm.frameCount - next)
            guard let sample = Self.sampleBuffer(pcm, from: next, count: n, format: format) else {
                renderer.stopRequestingMediaData(); return
            }
            renderer.enqueue(sample)
            logLock.lock(); chunks.append((next, n)); if chunks.count > 400 { chunks.removeFirst(100) }; logLock.unlock()
            next += n
        }
    }

    static func formatDescription(_ pcm: PCMAudio) -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(pcm.sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(pcm.bytesPerFrame), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(pcm.bytesPerFrame), mChannelsPerFrame: UInt32(pcm.channels),
            mBitsPerChannel: UInt32(pcm.bitsPerSample), mReserved: 0)
        var desc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &desc) == noErr else { return nil }
        return desc
    }

    /// `count` frames from sample `start`, stamped with their clip time.
    static func sampleBuffer(_ pcm: PCMAudio, from start: Int, count: Int,
                             format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let length = count * pcm.bytesPerFrame
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: length, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = pcm.samples.withUnsafeBytes { raw -> OSStatus in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!.advanced(by: start * pcm.bytesPerFrame),
                                          blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: AVSync.time(ofSample: start, sampleRate: pcm.sampleRate),
            packetDescriptions: nil, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
}

/// Clip audio kept in memory between runs, keyed by clip path. The sidecar lives in the decoder's work
/// directory, which is deleted with each run, and only exists once a run has decoded to the end; holding
/// the PCM here is what gives a loop, a seek or a reopened clip its audio from the first frame.
public enum ClipAudioCache {
    private static let lock = NSLock()
    private static var entries: [(path: String, audio: PCMAudio)] = []
    /// ~20 minutes of 48 kHz stereo s16.
    static let byteBudget = 256 << 20

    public static func audio(for path: String) -> PCMAudio? {
        lock.lock(); defer { lock.unlock() }
        return entries.first { $0.path == path }?.audio
    }

    public static func store(_ audio: PCMAudio, for path: String) {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.path == path }
        entries.append((path, audio))
        while entries.count > 1, entries.reduce(0, { $0 + $1.audio.samples.count }) > byteBudget {
            entries.removeFirst()
        }
    }
}
