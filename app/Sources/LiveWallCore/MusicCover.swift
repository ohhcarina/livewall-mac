// A music cover with its side file: a looping video with `<same name>.json` beside it naming a "motionKey", whose
// last frame is the picture the loop rests on.
//
// So its last frame is the picture the wallpaper should rest on and all of it may lead there: a new wallpaper plays
// forward from the middle of the video to the last frame, which is the cover (user 12-01: 「默认时间范围是从视频的中间到
// 末尾」). Any other video opens on the cover before its fade-out with `ClipRange.defaultSpan` before it.
import Foundation

public enum MusicCover {
    /// `video` has the side file: `<name>.json` next to it, a JSON object whose "motionKey" is a non-empty text.
    public static func isOne(_ video: URL) -> Bool {
        guard let data = try? Data(contentsOf: video.deletingPathExtension().appendingPathExtension("json")),
              let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = info["motionKey"] as? String else { return false }
        return !key.isEmpty
    }

    /// A music cover's first stretch: forward, from the middle of the video to its last frame (ten frames where half the
    /// video holds fewer).
    public static func defaultRange(limits: ClipRange.Limits) -> ClipRange {
        var clip = ClipRange(cover: limits.duration, limits: limits)
        clip.moveStart(to: limits.duration / 2, limits: limits)
        return clip
    }

    /// The stretch a newly opened video starts with, and whether it is a music cover.
    public static func opening(_ source: FrameSource) async -> (clip: ClipRange, isMusicCover: Bool) {
        let limits = ClipRange.Limits(duration: source.duration, frameRate: source.frameRate)
        if isOne(source.url) { return (defaultRange(limits: limits), true) }
        return (ClipRange(cover: await AutoChoices.coverBeforeFadeOut(source), limits: limits), false)
    }
}
