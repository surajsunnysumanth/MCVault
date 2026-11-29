import AVFoundation
import CoreMedia
import XCTest
@testable import MCRAWCore

final class ClipAudioTests: XCTestCase {
    // MARK: WAV

    /// A WAV the way the decoder writes it (BW64 + ds64, sizes in the 64-bit chunk), or plain RIFF.
    private func wav(container: String = "BW64", frames: Int, channels: Int = 2, rate: Int = 48_000,
                     bits: Int = 16, extensible: Bool = false, junk: Int = 0, truncateBy: Int = 0) -> Data {
        func le32(_ v: Int) -> [UInt8] { (0 ..< 4).map { UInt8((v >> (8 * $0)) & 0xFF) } }
        func le16(_ v: Int) -> [UInt8] { (0 ..< 2).map { UInt8((v >> (8 * $0)) & 0xFF) } }
        let dataBytes = frames * channels * bits / 8
        var pcm = [UInt8]()
        for i in 0 ..< frames * channels { pcm += le16(i & 0x7FFF) }
        var body = Array("WAVE".utf8)
        if container != "RIFF" {
            body += Array("ds64".utf8) + le32(28) + le32(0) + le32(0) + le32(dataBytes) + le32(0) + le32(frames) + le32(0) + le32(0)
        }
        if extensible {
            body += Array("fmt ".utf8) + le32(40) + le16(0xFFFE) + le16(channels) + le32(rate)
                + le32(rate * channels * bits / 8) + le16(channels * bits / 8) + le16(bits)
                + le16(22) + le16(bits) + le32(3) + le16(1) + [UInt8](repeating: 0, count: 14)
        } else {
            body += Array("fmt ".utf8) + le32(16) + le16(1) + le16(channels) + le32(rate)
                + le32(rate * channels * bits / 8) + le16(channels * bits / 8) + le16(bits)
        }
        if junk > 0 { body += Array("JUNK".utf8) + le32(junk) + [UInt8](repeating: 0, count: junk + (junk & 1)) }
        body += Array("data".utf8) + (container == "RIFF" ? le32(dataBytes) : le32(-1 & 0xFFFF_FFFF)) + pcm
        let file = Array(container.utf8) + le32(body.count) + body
        return Data(file.dropLast(truncateBy))
    }

    func testDecoderSidecarLayoutParses() throws {
        let a = try PCMAudio.parseWAV(wav(frames: 4800, junk: 41))
        XCTAssertEqual(a.container, "BW64")
        XCTAssertEqual(a.sampleRate, 48_000)
        XCTAssertEqual(a.channels, 2)
        XCTAssertEqual(a.bitsPerSample, 16)
        XCTAssertEqual(a.frameCount, 4800)
        XCTAssertEqual(a.duration, 0.1, accuracy: 1e-12)
        XCTAssertEqual(a.formatName, "pcm_s16le, 48000 Hz, 2 ch (BW64)")
        XCTAssertEqual(Array(a.samples.prefix(4)), [0, 0, 1, 0], "data starts after the odd-sized JUNK and its pad byte")
    }

    func testRIFFRF64AndExtensibleParse() throws {
        XCTAssertEqual(try PCMAudio.parseWAV(wav(container: "RIFF", frames: 10)).frameCount, 10)
        XCTAssertEqual(try PCMAudio.parseWAV(wav(container: "RF64", frames: 10)).frameCount, 10)
        XCTAssertEqual(try PCMAudio.parseWAV(wav(container: "RIFF", frames: 10, channels: 1, extensible: true)).channels, 1)
    }

    func testAFileStillBeingWrittenYieldsItsWholeFrames() throws {
        let a = try PCMAudio.parseWAV(wav(frames: 1000, truncateBy: 4 * 100 + 3))
        XCTAssertEqual(a.frameCount, 899, "100 frames missing and a partial one dropped")
        XCTAssertEqual(a.samples.count % a.bytesPerFrame, 0)
        XCTAssertThrowsError(try PCMAudio.parseWAV(Data("RIFF".utf8)))
        XCTAssertThrowsError(try PCMAudio.parseWAV(wav(frames: 10).prefix(60)), "header only, no data chunk yet")
        XCTAssertThrowsError(try PCMAudio.parseWAV(wav(container: "RIFF", frames: 10, bits: 24)))
    }

    func testSidecarIsFoundByItsSuffix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-sidecar-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(PCMAudio.sidecar(in: dir))
        try Data().write(to: dir.appendingPathComponent("x-BT2020-AppleLog.json"))
        try wav(frames: 4).write(to: dir.appendingPathComponent("x-BT2020-AppleLog-audio.wav"))
        XCTAssertEqual(PCMAudio.sidecar(in: dir)?.lastPathComponent, "x-BT2020-AppleLog-audio.wav")
        XCTAssertEqual(try PCMAudio.load(XCTUnwrap(PCMAudio.sidecar(in: dir))).frameCount, 4)
    }

    // MARK: audio <-> frame mapping

    func testFrameToSampleMapping() {
        XCTAssertEqual(AVSync.sample(forFrame: 0, fps: 23.994, sampleRate: 48_000), 0)
        XCTAssertEqual(AVSync.sample(forFrame: 30, fps: 30, sampleRate: 48_000), 48_000)
        XCTAssertEqual(AVSync.sample(forFrame: 1, fps: 24, sampleRate: 48_000), 2_000)
        // The measured clip: 84 frames at 23.994 fps end at sample ~168,040 of its 169,268.
        XCTAssertEqual(AVSync.sample(forFrame: 84, fps: 23.99409150295558, sampleRate: 48_000), 168_041, accuracy: 1)
        XCTAssertEqual(AVSync.sample(at: -1, sampleRate: 48_000), 0)
        // A frame's PTS and its first audio sample are the same instant to within one sample.
        for fps in [23.976, 23.994, 24, 25, 29.97, 30, 59.94] {
            for frame in [0, 1, 7, 42, 83, 1000, 54_321] {
                let video = CMTimeGetSeconds(FrameTiming.presentationTime(frameIndex: frame, fps: fps))
                let s = AVSync.sample(forFrame: frame, fps: fps, sampleRate: 48_000)
                let audio = CMTimeGetSeconds(AVSync.time(ofSample: s, sampleRate: 48_000))
                XCTAssertEqual(audio, video, accuracy: 0.5 / 48_000 + 1e-9, "frame \(frame) at \(fps)")
                XCTAssertEqual(audio, Double(frame) / fps, accuracy: 1e-4)
            }
        }
    }

    func testSampleBuffersCarryTheirClipTime() throws {
        let pcm = try PCMAudio.parseWAV(wav(frames: 9600))
        let format = try XCTUnwrap(AudioPlayback.formatDescription(pcm))
        let sb = try XCTUnwrap(AudioPlayback.sampleBuffer(pcm, from: 2400, count: 1200, format: format))
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sb), CMTime(value: 2400, timescale: 48_000))
        XCTAssertEqual(CMSampleBufferGetNumSamples(sb), 1200)
        XCTAssertEqual(CMTimeGetSeconds(CMSampleBufferGetDuration(sb)), 0.025, accuracy: 1e-9)
        let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sb))
        var first = [UInt8](repeating: 0, count: 4)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 4, destination: &first)
        XCTAssertEqual(first, Array(pcm.samples[2400 * 4 ..< 2400 * 4 + 4]))
        let asbd = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee)
        XCTAssertEqual(asbd.mSampleRate, 48_000)
        XCTAssertEqual(asbd.mChannelsPerFrame, 2)
        XCTAssertEqual(asbd.mBitsPerChannel, 16)
    }

    // MARK: feeding

    private func waitFor(_ timeout: Double = 2, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; usleep(10_000) }
        return cond()
    }

    func testPlaybackQueuesAudioFromTheStartTimeNotZero() throws {
        let sync = AVSampleBufferRenderSynchronizer()
        let audio = AudioPlayback(synchronizer: sync)
        XCTAssertFalse(sync.delaysRateChangeUntilHasSufficientMediaData, "a silent clip must not hold the clock")
        audio.setAudio(try PCMAudio.parseWAV(wav(frames: 96_000)))
        let start = CMTimeGetSeconds(FrameTiming.presentationTime(frameIndex: 36, fps: 23.994))
        audio.start(at: start)
        XCTAssertTrue(waitFor { audio.enqueuedEnd != nil })
        let at = CMTime(seconds: start, preferredTimescale: 48_000)
        XCTAssertEqual(audio.scheduledSample(at: at), AVSync.sample(forFrame: 36, fps: 23.994, sampleRate: 48_000))
        XCTAssertNil(audio.scheduledSample(at: CMTime(seconds: start - 0.1, preferredTimescale: 48_000)),
                     "nothing before the frame playback started at")
        audio.stop()
        XCTAssertTrue(waitFor { audio.enqueuedEnd == nil }, "stop drops everything queued")
        // Restart (a loop): from the top.
        audio.start(at: 0)
        XCTAssertTrue(waitFor { audio.scheduledSample(at: .zero) == 0 })
        audio.stop()
    }

    func testLateAudioJoinsAndNoAudioIsHarmless() throws {
        let sync = AVSampleBufferRenderSynchronizer()
        let audio = AudioPlayback(synchronizer: sync)
        audio.start(at: 1.0)
        audio.setAudio(nil)
        usleep(100_000)
        XCTAssertNil(audio.enqueuedEnd, "silent clip: nothing queued, nothing thrown")
        audio.setAudio(try PCMAudio.parseWAV(wav(frames: 96_000)))   // the sidecar turns up mid-run
        XCTAssertTrue(waitFor { audio.enqueuedEnd != nil })
        XCTAssertEqual(audio.scheduledSample(at: CMTime(value: 48_000, timescale: 48_000)), 48_000)
        audio.stop()
        audio.setAudio(try PCMAudio.parseWAV(wav(frames: 10)))       // arriving while stopped queues nothing
        usleep(100_000)
        XCTAssertNil(audio.enqueuedEnd)
    }

    func testPresenterStartsAudioAtTheFirstFramesTime() throws {
        let presenter = FramePresenter(layer: AVSampleBufferDisplayLayer())
        presenter.audio.setAudio(try PCMAudio.parseWAV(wav(frames: 96_000)))
        let pb = try XCTUnwrap(BGRA.makeBuffer(width: 16, height: 16))
        let fps = 23.994
        presenter.enqueue(try XCTUnwrap(FrameTiming.sampleBuffer(for: pb, frameIndex: 30, fps: fps)), isCancelled: { false })
        let pts = FrameTiming.presentationTime(frameIndex: 30, fps: fps)
        XCTAssertTrue(waitFor { presenter.audio.scheduledSample(at: pts) != nil })
        XCTAssertEqual(presenter.audio.scheduledSample(at: pts), AVSync.sample(forFrame: 30, fps: fps, sampleRate: 48_000))
        // Later frames of the same run do not move the audio; a reset and a new first frame (seek) does.
        presenter.enqueue(try XCTUnwrap(FrameTiming.sampleBuffer(for: pb, frameIndex: 31, fps: fps)), isCancelled: { false })
        presenter.reset()
        presenter.enqueue(try XCTUnwrap(FrameTiming.sampleBuffer(for: pb, frameIndex: 5, fps: fps)), isCancelled: { false })
        let seekPTS = FrameTiming.presentationTime(frameIndex: 5, fps: fps)
        XCTAssertTrue(waitFor { presenter.audio.scheduledSample(at: seekPTS) != nil })
        XCTAssertEqual(presenter.audio.scheduledSample(at: seekPTS), AVSync.sample(forFrame: 5, fps: fps, sampleRate: 48_000))
        XCTAssertNil(presenter.audio.scheduledSample(at: CMTime(seconds: CMTimeGetSeconds(seekPTS) - 0.05,
                                                                preferredTimescale: 48_000)),
                     "audio restarts at the seek target, nothing from before it")
        presenter.reset()
    }

    func testCacheKeepsAudioPerClip() {
        let a = PCMAudio(sampleRate: 48_000, channels: 2, bitsPerSample: 16, samples: Data(count: 400))
        ClipAudioCache.store(a, for: "/clips/a.mcraw")
        XCTAssertEqual(ClipAudioCache.audio(for: "/clips/a.mcraw"), a)
        XCTAssertNil(ClipAudioCache.audio(for: "/clips/b.mcraw"))
    }

    // MARK: work directory

    private func makeRun(audio: @escaping (PCMAudio) -> Void = { _ in }) throws -> DecoderRun {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-live-test-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DecoderRun(work: dir, onAudio: audio)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testRunStoppedPartWayIsRemovedAtOnce() throws {
        let run = try makeRun()
        XCTAssertFalse(run.release(decoder: Process()), "not finished: kill it")
        XCTAssertFalse(exists(run.work))
        run.exited()                                   // the killed decoder's handler: nothing to harvest
    }

    func testFinishedRunKeepsItsDirectoryUntilTheDecoderHasWrittenTheAudio() throws {
        var got: PCMAudio?
        let run = try makeRun { got = $0 }
        run.decodedAll()
        XCTAssertTrue(run.release(decoder: Process()), "finished: let it write the sidecar")
        XCTAssertTrue(exists(run.work))
        try wav(frames: 480).write(to: run.work.appendingPathComponent("c-BT2020-AppleLog-audio.wav"))
        run.exited()
        XCTAssertEqual(got?.frameCount, 480)
        XCTAssertFalse(exists(run.work), "WAV removed with the work directory")
    }

    func testDecoderThatExitsBeforeStopLeavesCleanupToStop() throws {
        var got = 0
        let run = try makeRun { _ in got += 1 }
        try wav(frames: 48).write(to: run.work.appendingPathComponent("c-BT2020-AppleLog-audio.wav"))
        run.decodedAll()
        run.exited()
        XCTAssertEqual(got, 1)
        XCTAssertTrue(exists(run.work), "the source has not let go yet")
        XCTAssertFalse(run.release(decoder: Process()))
        XCTAssertFalse(exists(run.work))
    }
}
