import XCTest
@testable import LiveWallCore

/// The kept part of the source (裁剪视频, user 12-01: 「裁剪完了之后锁屏tab就只能应用这部分」): `ClipRange.Limits.bounds`.
/// The same 23 s clip at 24 fps as `ClipRangeTests`: 552 frames, the last is 551.
final class ClipTrimTests: XCTestCase {
    private let whole = ClipRange.Limits(duration: 23, frameRate: 24)

    private func assertRange(_ clip: ClipRange, _ lo: Double, _ hi: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(clip.lo, lo, accuracy: 1e-9, "lo", file: file, line: line)
        XCTAssertEqual(clip.hi, hi, accuracy: 1e-9, "hi", file: file, line: line)
    }

    private func kept(_ from: Double, _ to: Double) -> ClipRange.Limits {
        ClipRange.Limits(duration: 23, frameRate: 24, bounds: from...to)
    }

    func testANewVideoKeepsItAll() {
        XCTAssertEqual(whole.bounds, 0...23)
        XCTAssertFalse(whole.isTrimmed)
        XCTAssertTrue(kept(5, 10).isTrimmed)
    }

    func testTheTrimSnapsToWholeFramesAndStaysInTheVideo() {
        var limits = whole
        limits.trimStart(to: 5.01)
        XCTAssertEqual(limits.bounds.lowerBound, 120.0 / 24, accuracy: 1e-9, "the frame shown at 5.01 s starts at 5 s")
        limits.trimStart(to: -2)
        XCTAssertEqual(limits.bounds.lowerBound, 0)
        limits.trimEnd(to: 10.03)
        XCTAssertEqual(limits.bounds.upperBound, 240.0 / 24, accuracy: 1e-9)
        limits.trimEnd(to: 99)
        XCTAssertEqual(limits.bounds.upperBound, 23, "the end of the video, not a frame boundary before it")
        XCTAssertFalse(limits.isTrimmed)
    }

    /// 还原整段 asks for "the end, wherever it is": any time past the video, infinity included, is its end.
    func testTheWholeVideoComesBackFromAnEndAskedForAtInfinity() {
        var limits = kept(5, 10)
        limits.trimStart(to: 0)
        limits.trimEnd(to: .infinity)
        XCTAssertEqual(limits.bounds, 0...23)
        XCTAssertFalse(limits.isTrimmed)
    }

    func testTheKeptPartHoldsAtLeastTenFrames() {
        var limits = kept(5, 10)
        limits.trimStart(to: 9.99)
        XCTAssertEqual(limits.bounds.lowerBound, 230.0 / 24, accuracy: 1e-9, "ten frames before frame 240")
        limits = kept(5, 10)
        limits.trimEnd(to: 0)
        XCTAssertEqual(limits.bounds.upperBound, 130.0 / 24, accuracy: 1e-9, "ten frames after frame 120")
        // asked for less when made: widened, never past the video
        XCTAssertEqual(ClipRange.Limits(duration: 23, frameRate: 24, bounds: 22.99...23).bounds.lowerBound, 541.0 / 24, accuracy: 1e-9)
    }

    func testANewStretchLiesInsideTheKeptPart() {
        let limits = kept(5, 10)
        assertRange(ClipRange(cover: 20, limits: limits), 9.5, 10)
        assertRange(ClipRange(cover: 1, limits: limits), 5, 130.0 / 24)
    }

    func testTheCoverAndTheStartCannotLeaveTheKeptPart() {
        let limits = kept(5, 10)
        var clip = ClipRange(cover: 8, limits: limits)
        clip.moveStart(to: 1, limits: limits)
        assertRange(clip, 5, 8)
        clip.moveCover(to: 12, limits: limits)
        assertRange(clip, 7, 10)
        clip.moveCover(to: 2, keeping: 3, limits: limits)
        assertRange(clip, 5, 130.0 / 24)

        var back = ClipRange(cover: 6, limits: limits)
        back.direction = .reverse
        back.moveStart(to: 15, limits: limits)
        assertRange(back, 5.5, 10)
        back.moveCover(to: 1, limits: limits)
        assertRange(back, 5, 9.5)
        back.moveCover(to: 9.99, limits: limits)
        assertRange(back, 230.0 / 24, 10)
    }

    func testAStretchInsideANewTrimIsUntouched() {
        var clip = ClipRange(cover: 8, limits: whole)
        clip.moveStart(to: 7, limits: whole)
        clip.direction = .reverse
        let before = clip
        clip.fit(into: kept(5, 10))
        XCTAssertEqual(clip, before)
        clip.fit(into: kept(7, 8))
        XCTAssertEqual(clip, before, "exactly at both ends")
    }

    /// 12-02 「视频推动动画的时候，不应该一并推动封面」: a trim moves only the end of the stretch it reaches.
    func testATrimIntoTheStretchMovesOnlyTheEndItReaches() {
        var picked = ClipRange(cover: 8, limits: whole)
        picked.moveStart(to: 6, limits: whole)                          // 6–8, the cover on 8
        let fromTheStart = picked.fitted(into: kept(7, 15))
        assertRange(fromTheStart, 7, 8)
        XCTAssertEqual(fromTheStart.cover, 8, accuracy: 1e-9, "the cover stays")
        assertRange(picked.fitted(into: kept(0, 7)), 6, 7)              // from the cover's side: the start stays

        var back = picked
        back.direction = .reverse                                       // the cover on 6
        let fromTheEnd = back.fitted(into: kept(0, 7.5))
        assertRange(fromTheEnd, 6, 7.5)
        XCTAssertEqual(fromTheEnd.cover, 6, accuracy: 1e-9)
        XCTAssertEqual(fromTheEnd.direction, .reverse)
    }

    /// 「只有动画的时间范围被压缩到这个时间长度才推动封面」: ten frames is the least a stretch holds.
    func testTheOtherEndIsPushedOnlyOnceTheStretchIsTenFramesLong() {
        var picked = ClipRange(cover: 8, limits: whole)
        picked.moveStart(to: 6, limits: whole)
        let least = 10.0 / 24
        assertRange(picked.fitted(into: kept(8 - least, 23)), 8 - least, 8)         // exactly ten frames left: the cover stays
        assertRange(picked.fitted(into: kept(7.75, 23)), 7.75, 7.75 + least)        // closer: the cover goes along
        assertRange(picked.fitted(into: kept(15, 23)), 15, 15 + least)              // far past it
        assertRange(picked.fitted(into: kept(0, 6.25)), 6.25 - least, 6.25)         // from the end side, the start goes along
        assertRange(picked.fitted(into: kept(0, 2)), 2 - least, 2)
    }

    /// 12-02 「即使拖动后再动画范围之内了，也要能返回」: a trim only pushes the stretch for as long as it is in the way; fitting
    /// the stretch picked before the trim again (not the pushed one) brings it back when the trim widens.
    func testThePickedStretchComesBackWhenTheTrimWidensAgain() {
        var picked = ClipRange(cover: 8, limits: whole)
        picked.moveStart(to: 6, limits: whole)
        let pushed = picked.fitted(into: kept(7, 15))
        assertRange(pushed, 7, 8)
        assertRange(picked.fitted(into: kept(5, 15)), 6, 8)
        assertRange(picked.fitted(into: whole), 6, 8)
        assertRange(pushed.fitted(into: kept(5, 15)), 7, 8)       // the pushed one cannot come back: that is why the pick is kept
    }

    /// 12-02 「拖动裁剪两端的时候应该默认能优先吸附而不是直接推着动画范围走」: a handle near the stretch's edge sits on it.
    func testAHandleNearTheStretchEdgeSitsOnIt() {
        XCTAssertEqual(TrimSnap.snapped(7.96, to: 8, within: 0.1), 8)
        XCTAssertEqual(TrimSnap.snapped(8.09, to: 8, within: 0.1), 8, "past the edge too: it takes a push to leave")
        XCTAssertEqual(TrimSnap.snapped(8.11, to: 8, within: 0.1), 8.11)
        XCTAssertEqual(TrimSnap.snapped(7.5, to: 8, within: 0.1), 7.5)
        XCTAssertEqual(TrimSnap.snapped(7.95, to: nil, within: 0.1), 7.95, "no stretch shown: nothing to stick to")
        XCTAssertEqual(TrimSnap.snapped(7.95, to: 8, within: 0), 7.95, "zero reach: no snapping")
    }

    /// Review of the 12-02 batch: the end of the kept part is the start of a whole frame, so an end handle that sits on a
    /// stretch edge between two frames has to take the frame after it, or the stretch is pushed by less than a frame.
    func testTheEndHandleOnAnEdgeBetweenFramesLeavesTheStretchWhereItIs() {
        var picked = ClipRange(cover: 12.51, limits: whole)
        picked.moveStart(to: 10.02, limits: whole)
        XCTAssertNotEqual(picked.hi * 24, (picked.hi * 24).rounded(), accuracy: 0.01, "the case under test: the end is between two frames")
        var limits = whole
        limits.trimEnd(to: TrimSnap.snapped(12.52, to: picked.hi, within: 0.1, frameRate: 24))
        assertRange(picked.fitted(into: limits), picked.lo, picked.hi)
        // on a frame it is the same frame, and the start handle never needs the rounding
        XCTAssertEqual(TrimSnap.snapped(12.52, to: 12.5, within: 0.1, frameRate: 24), 12.5, accuracy: 1e-9)
        XCTAssertEqual(TrimSnap.snapped(10.0, to: 10.02, within: 0.1), 10.02)
    }

    /// Review of the 12-02 batch: the handle that did not push the stretch sticks to the edge drawn in the 视频 view, which
    /// is the pushed stretch's, and the handle that did sticks to where the pick was.
    func testAHandleSticksToTheEdgeThatIsShownOrWasPicked() {
        var picked = ClipRange(cover: 8, limits: whole)
        picked.moveStart(to: 6, limits: whole)                          // picked 6–8
        var edges = TrimSnap.edges(picked: picked, shown: picked.fitted(into: kept(0, 6.25)))    // end handle at 6.25, past the start
        XCTAssertEqual(edges.lo, 6.25 - 10.0 / 24, accuracy: 1e-9, "the start handle: the start pushed along, as drawn")
        XCTAssertEqual(edges.hi, 8, accuracy: 1e-9, "the end handle: back to the picked end")
        edges = TrimSnap.edges(picked: picked, shown: picked.fitted(into: kept(7.75, 23)))       // start handle at 7.75, near the end
        XCTAssertEqual(edges.lo, 6, accuracy: 1e-9)
        XCTAssertEqual(edges.hi, 7.75 + 10.0 / 24, accuracy: 1e-9)
        edges = TrimSnap.edges(picked: picked, shown: picked)
        XCTAssertEqual(edges.lo, 6, accuracy: 1e-9)
        XCTAssertEqual(edges.hi, 8, accuracy: 1e-9)
    }

    func testAStretchLongerThanTheKeptPartFillsIt() {
        var clip = ClipRange(cover: 12, limits: whole)
        clip.moveStart(to: 2, limits: whole)
        clip.fit(into: kept(5, 8))
        assertRange(clip, 5, 8)
        // a part away from the stretch altogether: it goes there at its least length
        clip.fit(into: kept(15, 23))
        assertRange(clip, 15, 15 + 10.0 / 24)
    }

    func testTheSmoothestStartSearchStaysInTheKeptPart() async throws {
        // the sweep's room: from the cover to the trim on the start's side, not to the video's end
        let source = try await FrameSource(url: try await Self.flatClip(frames: 120))
        let forward = SegmentPlanner.StartSweep(source: source, cover: 3, within: 1...3.5)
        XCTAssertEqual(forward.room, 2, accuracy: 1e-9)
        let reverse = SegmentPlanner.StartSweep(source: source, cover: 1.5, direction: .reverse, within: 1...3)
        XCTAssertEqual(reverse.room, 1.5, accuracy: 1e-9)
        var sweep = forward
        while !sweep.isComplete { try await sweep.measureNextTier(source: source) }
        XCTAssertTrue(sweep.points.allSatisfy { $0.start >= 1 - 1e-9 }, "\(sweep.points.map(\.start))")
        let bands = SegmentPlanner.feelBands(sweep)
        XCTAssertEqual(bands.last!.from, 1, accuracy: 1e-9, "the colour bar ends at the trim")
        let start = try await SegmentPlanner.smoothestStart(source: source, sweep: sweep)
        XCTAssertGreaterThanOrEqual(start, 1 - 1e-9)
    }

    /// `frames` flat grey frames at 30 fps, slowly brightening (smooth everywhere).
    private static func flatClip(frames count: Int) async throws -> URL {
        let w = 160, h = 90
        let frames: [RGB16Image] = (0..<count).map { i in
            var img = RGB16Image(width: w, height: h)
            let v = UInt16(Double(60 + i / 2) * 257)
            for p in 0..<(w * h) { img.pixels[p * 4] = v; img.pixels[p * 4 + 1] = v; img.pixels[p * 4 + 2] = v }
            return img
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lw-trim-\(UUID().uuidString).mov")
        try await HEVCWriter.write(frames: frames, settings: .init(width: w, height: h, fps: 30), to: url)
        return url
    }
}
