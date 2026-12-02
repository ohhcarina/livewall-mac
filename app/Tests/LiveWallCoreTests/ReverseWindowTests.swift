import CoreGraphics
import XCTest
@testable import LiveWallCore

/// Reverse windows (`PlayDirection.reverse`): frames from after the cover, played backwards into it.
/// The clips are flat grey frames whose level says which frame they are, so a decoded frame names its own number.
final class ReverseWindowTests: XCTestCase {
    private let fps = 30.0

    /// `count` flat grey 160x90 frames at `fps` (default 30), frame i at `level(i)`.
    private func clip(frames count: Int, fps: Int = 30, level: (Int) -> Double) async throws -> FrameSource {
        let w = 160, h = 90
        let frames: [RGB16Image] = (0..<count).map { i in
            var img = RGB16Image(width: w, height: h)
            let v = UInt16(min(255, max(0, level(i))) * 257)
            for p in 0..<(w * h) { img.pixels[p * 4] = v; img.pixels[p * 4 + 1] = v; img.pixels[p * 4 + 2] = v }
            return img
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lw-rev-\(UUID().uuidString).mov")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try await HEVCWriter.write(frames: frames, settings: .init(width: w, height: h, fps: fps), to: url)
        return try await FrameSource(url: url)
    }

    private func level(_ image: RGB16Image) -> Double {
        var s = 0.0
        for p in 0..<(image.width * image.height) { s += Double(image.pixels[p * 4]) }
        return s / Double(image.width * image.height) / 257
    }

    /// Ramp: frame i at 40 + 2 i, so a level names its frame.
    private func ramp(_ i: Int) -> Double { 40 + 2 * Double(i) }
    private func frameNumber(_ level: Double) -> Int { Int(((level - 40) / 2).rounded()) }
    private func mid(_ i: Int) -> Double { (Double(i) + 0.5) / fps }

    func testReverseFrameNumbersMirrorForward() {
        let fwd = FrameAxis(.forward, frameRate: 30, duration: 100 / 30)
        let rev = FrameAxis(.reverse, frameRate: 30, duration: 100 / 30)
        // forward is the old numbering, untouched
        XCTAssertEqual(SegmentPlanner.playbackFrameIndices(start: mid(9), cover: mid(69), axis: fwd, duration: 100 / 30),
                       SegmentPlanner.frameIndices(start: mid(9), cover: mid(69), frameRate: 30, duration: 100 / 30))
        // reverse: cover 30, start 90 -> playback frames 9...69, which are source frames 90...30
        let picks = SegmentPlanner.playbackFrameIndices(start: mid(90), cover: mid(30), axis: rev, duration: 100 / 30)
        XCTAssertEqual(picks.map(rev.source), [90, 84, 78, 72, 66, 60, 54, 48, 42, 36, 30])
        XCTAssertEqual(rev.time(picks[10]), mid(30), accuracy: 1e-12)
    }

    /// The plan: descending times, all after the cover, ending on it, the last step small and the tail closing in.
    func testReversePlanPlaysBackIntoTheCover() async throws {
        let source = try await clip(frames: 100, level: ramp)
        let plan = try await SegmentPlanner.plan(source: source, start: mid(90), cover: mid(30), direction: .reverse)
        XCTAssertEqual(plan.times.count, 11)
        XCTAssertEqual(plan.times.last!, mid(30), accuracy: 1e-9, "the last frame is the cover")
        XCTAssertEqual(plan.times.first!, mid(90), accuracy: 1e-9, "the whole span plays")
        for k in 0..<10 { XCTAssertGreaterThanOrEqual(plan.times[k], plan.times[k + 1], "descending: \(plan.times)") }
        XCTAssertTrue(plan.times.allSatisfy { $0 >= mid(30) - 1e-9 }, "all at or after the cover")
        XCTAssertLessThan(plan.times[9] - plan.times[10], plan.times[0] - plan.times[1], "the last frames close in")
        XCTAssertLessThanOrEqual(plan.report.lastStep, WindowAnalysis.lastStepComfortable)
        XCTAssertEqual(plan.blend.max() ?? 0, 0)
        // the frames really are the ones named, in that order
        let frames = try await source.frames(at: plan.times)
        let numbers = frames.map { frameNumber(level($0)) }
        XCTAssertEqual(numbers, plan.times.map { Int(($0 * fps).rounded(.down)) })
        XCTAssertEqual(numbers.last, 30)
    }

    /// Reverse on a clip = forward on the same clip played backwards: the same frames, mirrored.
    func testReversePlanIsTheForwardPlanOfTheMirroredClip() async throws {
        let a = try await clip(frames: 100, level: ramp)
        let b = try await clip(frames: 100) { self.ramp(99 - $0) }
        let rev = try await SegmentPlanner.plan(source: a, start: mid(90), cover: mid(30), direction: .reverse)
        let fwd = try await SegmentPlanner.plan(source: b, start: mid(9), cover: mid(69))
        XCTAssertEqual(rev.times.map { 99 - Int(($0 * fps).rounded(.down)) }, fwd.times.map { Int(($0 * fps).rounded(.down)) })
        for (r, f) in zip(rev.report.stepDiffs, fwd.report.stepDiffs) { XCTAssertEqual(r, f, accuracy: 0.5) }
    }

    /// WindowPlanner (the CLI's default path) too: descending, ending on the cover, after it.
    func testReverseWindowPlanner() async throws {
        let source = try await clip(frames: 100, level: ramp)
        let times = try await WindowPlanner.plan(source: source, start: mid(90), end: mid(30), direction: .reverse)
        XCTAssertEqual(times.count, 11)
        XCTAssertEqual(times.last!, mid(30), accuracy: 1e-9)
        for k in 0..<10 { XCTAssertGreaterThan(times[k], times[k + 1]) }
        XCTAssertTrue(times.allSatisfy { $0 >= mid(30) - 1e-9 && $0 <= mid(90) + 1e-9 })
        let report = try await WindowPlanner.measure(source: source, times: times)
        XCTAssertLessThanOrEqual(report.lastStep, WindowAnalysis.lastStepComfortable)
        XCTAssertLessThanOrEqual(report.stepDiffs.last!, report.stepDiffs.first!)
    }

    /// Calm after the cover for 3 s, then flicker: the reverse smoothest start stops before the flicker, and the colour
    /// bar lies after the cover, nearest first, smooth near and rough beyond.
    func testReverseSmoothestStartAndBands() async throws {
        let source = try await clip(frames: 200) { i in i < 100 ? 100 + 0.5 * Double(i) : (i % 2 == 0 ? 60 : 180) }
        let cover = mid(5)
        let start = try await SegmentPlanner.smoothestStart(source: source, cover: cover, direction: .reverse)
        XCTAssertGreaterThan(start, 2.6, "should use most of the calm part")
        XCTAssertLessThan(start, 100 / fps, "must not reach into the flicker")
        let plan = try await SegmentPlanner.plan(source: source, start: start, cover: cover, direction: .reverse)
        XCTAssertEqual(plan.feel, .smooth)

        let bands = try await SegmentPlanner.feelBands(source: source, cover: cover, direction: .reverse)
        XCTAssertFalse(bands.isEmpty)
        XCTAssertEqual(bands.first!.from, cover, accuracy: 0.05, "nearest the cover first")
        XCTAssertEqual(bands.first!.feel, .smooth)
        XCTAssertEqual(bands.last!.to, source.duration, accuracy: 1e-6, "out to the end of the video")
        for b in bands { XCTAssertLessThan(b.from, b.to) }
        for (x, y) in zip(bands, bands.dropFirst()) { XCTAssertEqual(x.to, y.from, accuracy: 1e-9) }
        XCTAssertNotEqual(bands.last!.feel, .smooth, "the flicker is rough")
    }

    /// The App's stretch (`ClipRange`) is planned as it says in both directions, also at its shortest against either
    /// end of the video: the planner takes the cover the model names instead of moving it to make ten frames.
    func testAClipRangeIsPlannedWithItsCoverWhereItSaysBothWays() async throws {
        let source = try await clip(frames: 100, level: ramp)
        let limits = ClipRange.Limits(duration: source.duration, frameRate: source.frameRate)
        var atEnd = ClipRange(cover: source.duration, limits: limits)
        atEnd.moveStart(to: source.duration, limits: limits)
        var atStart = ClipRange(cover: 1, limits: limits)
        atStart.direction = .reverse
        atStart.moveCover(to: 0, limits: limits)
        atStart.moveStart(to: 0, limits: limits)
        for (range, earlier, later) in [(atEnd, 89, 99), (atStart, 0, 10)] {
            for direction in PlayDirection.allCases {
                var range = range
                range.direction = direction
                let plan = try await SegmentPlanner.plan(source: source, start: range.start, cover: range.cover,
                                                         direction: direction)
                XCTAssertEqual(plan.times.last!, mid(direction == .forward ? later : earlier), accuracy: 1e-9,
                               "\(direction) \(earlier)...\(later)")
                XCTAssertEqual(Int((plan.times.last! * fps).rounded(.down)), min(99, Int((range.cover * fps + 1e-6).rounded(.down))),
                               "the cover the stretch names, \(direction) \(earlier)...\(later)")
                XCTAssertTrue(plan.times.allSatisfy { $0 >= mid(earlier) - 1e-9 && $0 <= mid(later) + 1e-9 }, "\(plan.times)")
            }
        }
    }

    /// The exported video plays the frames backwards and ends on the cover.
    func testReverseExportPlaysBackwards() async throws {
        let source = try await clip(frames: 100, level: ramp)
        let plan = try await SegmentPlanner.plan(source: source, start: mid(90), cover: mid(30), direction: .reverse)
        var recipe = WallpaperRecipe(sourceTimes: plan.times, aspect: 16.0 / 9)
        recipe.coverBlend = plan.blend
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("lw-rev-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: out) }
        let result = try await WallpaperBuilder.build(source: source, recipe: recipe, name: "rev", outputDirectory: out)
        let video = try await FrameSource(url: result.packageURL.appendingPathComponent("rev.mov"))
        let played = try await video.frames(at: (0..<11).map { (Double(recipe.leadFrames + $0) + 0.25) / Double(recipe.fps) })
        // grey stays grey through the P3 conversion, so the level still names the source frame
        let numbers = played.map { frameNumber(level($0)) }
        XCTAssertEqual(numbers, plan.times.map { Int(($0 * fps).rounded(.down)) })
        XCTAssertEqual(numbers.last, 30, "ends on the cover")
        for k in 0..<10 { XCTAssertGreaterThanOrEqual(numbers[k], numbers[k + 1]) }
    }
}
