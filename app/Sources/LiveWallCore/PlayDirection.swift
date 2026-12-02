// Which side of the cover the animation's 10 frames come from.
//
// The lock screen plays the 10 frames before the cover and stops on it (docs/research-notes.md 一.2); which source
// frames those are is ours to choose. Forward (all the engine did before 11-23) takes them from before the cover, in
// time order. Reverse takes them from after the cover, latest first: the clip runs backwards into the cover. On many
// looping clips the two differ in content, not only in direction (something is on screen in the first half only; an
// action disappears in one half and appears in the other), so either can be the better wallpaper.
//
// Everything downstream works on the frames in playback order, whatever the direction: the last frame is the cover,
// the device rules (small last step, the tail closing in, no back-and-forth) are measured on that order, and only the
// source times differ. The engine still decodes only the frames it picks, so reverse costs the same as forward.
import Foundation

public enum PlayDirection: String, CaseIterable, Sendable {
    /// Frames from before the cover, earliest first: the clip plays forward into the cover.
    case forward
    /// Frames from after the cover, latest first: the clip plays backwards into the cover.
    case reverse
}

/// Frame numbers in playback order for one direction: playback frame `p` is source frame `source(p)`. Forward it is the
/// same number; reverse it is mirrored about the last frame, so frames after the cover come before it in playback
/// order and the planners' "earlier = farther from the cover" holds in both.
struct FrameAxis {
    let reverse: Bool
    let fps: Double
    /// Last source frame (the planners' convention: never fewer than 11 frames).
    let lastFrame: Int

    init(_ direction: PlayDirection, frameRate: Double, duration: Double) {
        reverse = direction == .reverse
        fps = max(1, frameRate)
        lastFrame = max(10, Int((duration * fps).rounded()) - 1)
    }

    func source(_ p: Int) -> Int { reverse ? lastFrame - p : p }
    /// Mid-frame source time of playback frame `p`.
    func time(_ p: Int) -> Double { (Double(source(p)) + 0.5) / fps }
}
