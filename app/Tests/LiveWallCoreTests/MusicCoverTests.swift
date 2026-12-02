import AVFoundation
import CoreVideo
import XCTest
@testable import LiveWallCore

final class MusicCoverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lw-music-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func put(_ text: String, _ name: String) throws { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }

    // MARK: which videos

    func testASideFileNamingAMotionKeyMakesTheVideoAMusicCover() throws {
        let video = dir.appendingPathComponent("A_B_square.mp4")
        XCTAssertFalse(MusicCover.isOne(video), "no side file")
        try put(#"{"title":"A","motionKey":"square","frames":362}"#, "A_B_square.json")
        XCTAssertTrue(MusicCover.isOne(video))
        XCTAssertFalse(MusicCover.isOne(dir.appendingPathComponent("other.mp4")), "someone else's side file")
        XCTAssertFalse(MusicCover.isOne(dir.appendingPathComponent("A_B_square.v2.mp4")))
    }

    func testAnyOtherJSONBesideAVideoChangesNothing() throws {
        let video = dir.appendingPathComponent("clip.v2.mov"), side = "clip.v2.json"
        for text in [#"{"title":"A"}"#, #"{"motionKey":""}"#, #"{"motionKey":null}"#, #"{"motionKey":7}"#, #"{"info":{"motionKey":"x"}}"#,
                     #"["motionKey"]"#, "motionKey", ""] {
            try put(text, side)
            XCTAssertFalse(MusicCover.isOne(video), text)
        }
        try put(#"{"motionKey":"x"}"#, "clip.v2.mov.json")
        XCTAssertFalse(MusicCover.isOne(video), "the side file takes the video's name, not its whole file name")
        try put(#"{"motionKey":"x"}"#, side)
        XCTAssertTrue(MusicCover.isOne(video))
    }

    // MARK: its stretch

    func testTheStretchRunsForwardFromTheMiddleToTheLastFrame() {
        // 362 frames at 30 fps: a 361-frame loop with its first picture once more at the end
        let limits = ClipRange.Limits(duration: 362.0 / 30, frameRate: 30)
        let clip = MusicCover.defaultRange(limits: limits)
        XCTAssertEqual(clip.direction, .forward)
        XCTAssertEqual(clip.lo, 181.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(clip.hi, 362.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(clip.cover, clip.hi)
        XCTAssertEqual(clip.start, clip.lo)
        let frames = SegmentPlanner.frameIndices(start: clip.start, cover: clip.cover, frameRate: 30, duration: limits.duration)
        XCTAssertEqual(frames.first, 181)
        XCTAssertEqual(frames.last, 361, "the cover is the very last frame")
    }

    func testAShortVideoKeepsTenFramesBetweenTheEnds() {
        let limits = ClipRange.Limits(duration: 1.5, frameRate: 8)              // 12 frames: half of it holds only six
        let clip = MusicCover.defaultRange(limits: limits)
        XCTAssertEqual(clip.hi, 1.5)
        XCTAssertEqual(clip.lo, 1.0 / 8, accuracy: 1e-9)
        let frames = SegmentPlanner.frameIndices(start: clip.start, cover: clip.cover, frameRate: 8, duration: 1.5)
        XCTAssertEqual(frames, Array(1...11))
    }

    // MARK: opening

    /// 3 s at 30 fps, bright and then black for the last second: an ordinary video rests before the fade.
    private func fadingClip(_ name: String) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 128])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<90 {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 128, 128, kCVPixelFormatType_32BGRA, nil, &pb)
            let buffer = try XCTUnwrap(pb)
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, i < 60 ? 200 : 0, CVPixelBufferGetBytesPerRow(buffer) * 128)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    func testAnOrdinaryVideoOpensAsBeforeAndAMusicCoverOnItsBackHalf() async throws {
        let source = try await FrameSource(url: try await fadingClip("v.mov"))
        let limits = ClipRange.Limits(duration: source.duration, frameRate: source.frameRate)
        let fade = await AutoChoices.coverBeforeFadeOut(source)
        XCTAssertLessThan(fade, source.duration - 0.5, "the fixture's fade is seen")

        let ordinary = await MusicCover.opening(source)
        XCTAssertFalse(ordinary.isMusicCover)
        XCTAssertEqual(ordinary.clip, ClipRange(cover: fade, limits: limits))

        try put(#"{"motionKey":"square"}"#, "v.json")
        let music = await MusicCover.opening(source)
        XCTAssertTrue(music.isMusicCover)
        XCTAssertEqual(music.clip, MusicCover.defaultRange(limits: limits))
        XCTAssertEqual(music.clip.cover, source.duration, "the last frame, fade or not")
        XCTAssertEqual(music.clip.lo, source.duration / 2, accuracy: 1e-9)
    }
}
