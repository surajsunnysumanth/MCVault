import CoreMedia
import XCTest
@testable import MCRAWCore

/// The clock decisions behind `FramePresenter`. Without a running clock the display layer shows frames
/// on arrival, which is what made previews play at decode speed (~30% fast).
final class PlaybackGateTests: XCTestCase {
    private let fps = 24.004
    private func pts(_ i: Int) -> CMTime { FrameTiming.presentationTime(frameIndex: i, fps: fps) }
    private var dur: CMTime { FrameTiming.duration(fps: fps) }

    func testClockWaitsForPrerollThenStartsAtFirstFrame() {
        var gate = PlaybackGate(prerollFrames: 3)
        XCTAssertNil(gate.shouldStart(force: false), "nothing queued yet")
        gate.enqueued(pts: pts(0), duration: dur)
        gate.enqueued(pts: pts(1), duration: dur)
        XCTAssertNil(gate.shouldStart(force: false), "pre-roll not full")
        gate.enqueued(pts: pts(2), duration: dur)
        XCTAssertEqual(gate.shouldStart(force: false), pts(0), "starts at the first frame, not the latest")
        gate.started()
        XCTAssertNil(gate.shouldStart(force: false), "never restarts a running clock")
    }

    func testForceStartsEarlyWhenRendererIsFullOrStreamEnds() {
        var gate = PlaybackGate(prerollFrames: 5)
        XCTAssertNil(gate.shouldStart(force: true), "force with nothing queued has nothing to start at")
        gate.enqueued(pts: pts(0), duration: dur)
        XCTAssertEqual(gate.shouldStart(force: true), pts(0))
    }

    func testLateFrameOnRunningClockIsAnUnderrunAndRePrerolls() {
        var gate = PlaybackGate(prerollFrames: 2)
        for i in 0 ..< 2 { gate.enqueued(pts: pts(i), duration: dur) }
        gate.started()

        // Clock has run on to frame 10's time while the decoder stalled; frame 3 shows up.
        XCTAssertTrue(gate.isLate(pts: pts(3), clock: pts(10)))
        XCTAssertFalse(gate.isLate(pts: pts(11), clock: pts(10)), "a frame still in the future is fine")

        gate.underrun(at: pts(3))
        XCTAssertFalse(gate.running)
        XCTAssertFalse(gate.isLate(pts: pts(3), clock: pts(10)), "a stopped clock makes nothing late")
        gate.enqueued(pts: pts(3), duration: dur)
        XCTAssertNil(gate.shouldStart(force: false), "pre-roll is counted afresh after an underrun")
        gate.enqueued(pts: pts(4), duration: dur)
        XCTAssertEqual(gate.shouldStart(force: false), pts(3), "resumes from the late frame, no skip")
    }

    func testPlayedOutOnlyAfterLastFrameHasItsFullDuration() {
        var gate = PlaybackGate(prerollFrames: 1)
        for i in 0 ..< 24 { gate.enqueued(pts: pts(i), duration: dur) }
        XCTAssertFalse(gate.playedOut(at: pts(100)), "a clock that never started has played nothing")
        gate.started()
        XCTAssertFalse(gate.playedOut(at: pts(23)), "last frame has only just gone up")
        XCTAssertTrue(gate.playedOut(at: pts(24)))
    }

    func testResetForgetsTheStreamButKeepsPreroll() {
        var gate = PlaybackGate(prerollFrames: 3)
        for i in 0 ..< 3 { gate.enqueued(pts: pts(i), duration: dur) }
        gate.started()
        gate.reset()
        XCTAssertEqual(gate.prerollFrames, 3)
        XCTAssertFalse(gate.running)
        XCTAssertEqual(gate.queued, 0)
        XCTAssertNil(gate.firstPTS)
        XCTAssertTrue(gate.playedOut(at: .zero), "nothing queued, nothing to wait for")
    }
}

final class PacingStatsTests: XCTestCase {
    private func frames(_ n: Int, every interval: Double, from start: Double = 0) -> [(index: Int, at: Double)] {
        (0 ..< n).map { ($0, start + Double($0) * interval) }
    }

    func testClipSpeedIsRealTime() {
        let s = PacingStats(displayed: frames(120, every: 1 / 24.004), fps: 24.004)
        XCTAssertEqual(s.presentedFPS, 24.004, accuracy: 0.001)
        XCTAssertEqual(s.speedRatio, 1, accuracy: 0.0001)
        XCTAssertTrue(s.isRealTime())
    }

    func testDecodeSpeedIsFlaggedAsFast() {
        // The original bug: 24 fps footage shown at the ~31 fps the decoder manages.
        let s = PacingStats(displayed: frames(120, every: 1 / 31.0), fps: 24.004)
        XCTAssertEqual(s.speedRatio, 31.0 / 24.004, accuracy: 0.001)
        XCTAssertFalse(s.isRealTime())
    }

    func testFitShrugsOffQuantisationJitter() {
        // ±8 ms alternating error, like a compositor tick, must not move the rate.
        let jittered = frames(200, every: 1 / 24.0).map { ($0.index, $0.at + ($0.index % 2 == 0 ? 0.008 : -0.008)) }
        let s = PacingStats(displayed: jittered, fps: 24)
        XCTAssertTrue(s.isRealTime())
        XCTAssertEqual(s.maxJitter, 0.008, accuracy: 0.002)
    }

    func testOnePointOrNoneIsNotRealTime() {
        XCTAssertFalse(PacingStats(displayed: [], fps: 24).isRealTime())
        XCTAssertFalse(PacingStats(displayed: [(0, 0)], fps: 24).isRealTime())
    }

    func testSegmentsSplitAtStalls() {
        let before = frames(50, every: 1 / 24.0)
        let after = frames(50, every: 1 / 24.0, from: before.last!.at + 1.5).map { ($0.index + 50, $0.at) }
        let segs = PacingStats.segments(before + after)
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].count, 50)
        XCTAssertEqual(segs[1].first?.index, 50)
        XCTAssertTrue(segs.allSatisfy { PacingStats(displayed: $0, fps: 24).isRealTime() })
    }
}
