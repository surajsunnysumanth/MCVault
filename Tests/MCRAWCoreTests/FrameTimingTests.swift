import CoreMedia
import XCTest
@testable import MCRAWCore

/// PTS is what makes playback run at clip speed. Get it wrong and the clip plays at whatever rate the
/// decode pipeline happens to manage, which is what "arbitrary FPS" looked like.
final class FrameTimingTests: XCTestCase {

    func testOneSecondOfFramesLandsOnOneSecond() {
        XCTAssertEqual(FrameTiming.presentationTime(frameIndex: 0, fps: 24), .zero)
        let oneSecond = FrameTiming.presentationTime(frameIndex: 24, fps: 24)
        XCTAssertEqual(CMTimeGetSeconds(oneSecond), 1.0, accuracy: 0.0001)
    }

    func testFractionalRateStaysExact() {
        // 23.976 fps: 24 frames must take slightly more than a second, not exactly one.
        let pts = FrameTiming.presentationTime(frameIndex: 24, fps: 23.976)
        XCTAssertEqual(CMTimeGetSeconds(pts), 24.0 / 23.976, accuracy: 0.0001)
        XCTAssertGreaterThan(CMTimeGetSeconds(pts), 1.0)
    }

    func testDurationMatchesRate() {
        for rate in [23.976, 24.0, 25.0, 29.97, 30.0] {
            let seconds = CMTimeGetSeconds(FrameTiming.duration(fps: rate))
            XCTAssertEqual(seconds, 1.0 / rate, accuracy: 0.0001, "duration wrong at \(rate) fps")
        }
    }

    func testTimestampsIncreaseMonotonically() {
        var previous = CMTime.zero
        for i in 1 ..< 500 {
            let pts = FrameTiming.presentationTime(frameIndex: i, fps: 24.004)
            XCTAssertGreaterThan(pts, previous)
            previous = pts
        }
    }

    func testZeroOrNegativeRateFallsBackSafely() {
        XCTAssertEqual(CMTimeGetSeconds(FrameTiming.presentationTime(frameIndex: 24, fps: 0)), 1.0, accuracy: 0.001)
    }
}
