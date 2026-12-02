import XCTest
@testable import LiveWallCore

/// The stretch the person picks, and which of its ends is the cover (user 12-01: switching direction keeps the time
/// range). A 23 s clip at 24 fps: 552 frames, the last is 551.
final class ClipRangeTests: XCTestCase {
    private let limits = ClipRange.Limits(duration: 23, frameRate: 24)

    private func assertRange(_ clip: ClipRange, _ lo: Double, _ hi: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(clip.lo, lo, accuracy: 1e-9, "lo", file: file, line: line)
        XCTAssertEqual(clip.hi, hi, accuracy: 1e-9, "hi", file: file, line: line)
    }

    func testNewVideoPlaysForwardOverTheHalfSecondBeforeTheCover() {
        let clip = ClipRange(cover: 23, limits: limits)
        XCTAssertEqual(clip.direction, .forward)
        assertRange(clip, 22.5, 23)
        XCTAssertEqual(clip.cover, 23)
        XCTAssertEqual(clip.start, 22.5)
        XCTAssertEqual(clip.span, 0.5, accuracy: 1e-9)
    }

    func testSwitchingDirectionKeepsTheStretchAndPutsTheCoverOnItsOtherEnd() {
        var clip = ClipRange(cover: 3.5, limits: limits)
        clip.direction = .reverse
        assertRange(clip, 3, 3.5)
        XCTAssertEqual(clip.cover, 3)
        XCTAssertEqual(clip.start, 3.5)
    }

    func testTheStartStaysTenSourceFramesFromTheCoverSoNeitherDirectionMovesTheOtherEnd() {
        var clip = ClipRange(cover: 23, limits: limits)
        clip.moveStart(to: 22.99, limits: limits)
        // the cover at 23 s shows the last frame, 551: ten frames before it is 541
        assertRange(clip, 541.0 / 24, 23)
        clip.direction = .reverse
        XCTAssertEqual(clip.cover, 541.0 / 24, accuracy: 1e-9)

        var back = ClipRange(cover: 12, limits: limits)
        back.direction = .reverse
        back.moveStart(to: back.cover + 0.01, limits: limits)
        // cover on frame 276 (11.5 s): ten frames after it is 286
        assertRange(back, 11.5, 286.0 / 24)
    }

    func testMovingTheCoverCarriesTheStretchAndShortensItOnlyAgainstAnEnd() {
        var clip = ClipRange(cover: 12, limits: limits)
        clip.moveStart(to: 10, limits: limits)
        clip.moveCover(to: 5, limits: limits)
        assertRange(clip, 3, 5)
        clip.moveCover(to: 1, keeping: 2, limits: limits)
        assertRange(clip, 0, 1)
        // a drag passes the length it began with: back to 2 s once there is room again
        clip.moveCover(to: 6, keeping: 2, limits: limits)
        assertRange(clip, 4, 6)
    }

    func testReverseCarriesTheStretchAfterTheCoverAndShortensItAgainstTheEndOfTheVideo() {
        var clip = ClipRange(cover: 12, limits: limits)
        clip.moveStart(to: 10, limits: limits)
        clip.direction = .reverse
        clip.moveCover(to: 20, limits: limits)
        assertRange(clip, 20, 22)
        clip.moveCover(to: 22.9, limits: limits)
        // no later cover than ten frames before the last one
        assertRange(clip, 541.0 / 24, 23)
    }

    func testTheForwardCoverStaysTenFramesIn() {
        var clip = ClipRange(cover: 12, limits: limits)
        clip.moveCover(to: 0, limits: limits)
        assertRange(clip, 0, 10.0 / 24)
    }

    func testAReverseCoverCanBeTheFirstFrame() {
        var clip = ClipRange(cover: 12, limits: limits)
        clip.direction = .reverse
        clip.moveCover(to: 0, limits: limits)
        assertRange(clip, 0, 0.5)
        XCTAssertEqual(clip.cover, 0)
    }

    func testSlowVideosGetTenFramesRatherThanHalfASecond() {
        let slow = ClipRange.Limits(duration: 10, frameRate: 10)
        let clip = ClipRange(cover: 10, limits: slow)
        assertRange(clip, 8.9, 10)
    }

    func testTheStartCannotLeaveTheVideo() {
        var clip = ClipRange(cover: 12, limits: limits)
        clip.moveStart(to: -3, limits: limits)
        assertRange(clip, 0, 12)
        clip.direction = .reverse
        clip.moveStart(to: 99, limits: limits)
        assertRange(clip, 0, 23)
    }
}
