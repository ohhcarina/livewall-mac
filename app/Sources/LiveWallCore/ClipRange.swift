// The stretch of the source the person picked for the animation, and which way it plays.
//
// The pick is a stretch of time, not a cover with something before or after it (user 12-01: 「时间范围不变」):
// forward plays it in time order and stops on its later end, reverse plays it backwards and stops on its earlier
// end. Switching direction keeps the stretch and moves the cover to the other end. Both ends stay at least ten source
// frames apart, counted in the planners' frame numbers, so that either direction can be planned as it is: asked for
// less, `SegmentPlanner` would quietly move an end, in one direction the cover.
//
// The stretch lies in the kept part of the source (`Limits.bounds`, set in the App's 裁剪视频 view, user 12-01:
// 「裁剪完了之后锁屏tab就只能应用这部分」), the whole video unless trimmed. The kept part holds at least ten frames too.
import Foundation

public struct ClipRange: Equatable, Sendable {
    /// Length of a new video's stretch, in source seconds (ten frames where that is longer).
    public static let defaultSpan = 0.5

    /// What of the source the stretch has to fit.
    public struct Limits: Equatable, Sendable {
        public var duration: Double
        public var frameRate: Double
        /// The kept part, source seconds: its start on the start of a frame, its end too or the end of the video. The
        /// frame shown at the end is kept (a cover there shows it, as at the end of the video).
        public private(set) var bounds: ClosedRange<Double>
        /// Less than the whole video is kept.
        public var isTrimmed: Bool { bounds.lowerBound > 0 || bounds.upperBound < duration }

        /// `bounds` nil: the whole video. Otherwise snapped and widened like a trim handle's (`trimStart`, `trimEnd`).
        public init(duration: Double, frameRate: Double, bounds: ClosedRange<Double>? = nil) {
            self.duration = duration
            self.frameRate = max(1, frameRate)
            self.bounds = 0...duration
            if let bounds {
                // the start first: the end then moves only where the start could not leave room (the start of the video)
                self.bounds = 0...snappedEnd(bounds.upperBound)
                trimStart(to: bounds.lowerBound)
                trimEnd(to: bounds.upperBound)
            }
        }

        /// Puts the kept part's start on the frame shown at `t`, at least ten frames before its end.
        public mutating func trimStart(to t: Double) {
            let lo = min(Double(frame(t)), Double(max(0, frame(bounds.upperBound) - 10))) / frameRate
            bounds = lo...max(lo, bounds.upperBound)
        }

        /// Puts the kept part's end on the frame shown at `t` (the end of the video from its last frame on), at least
        /// ten frames after its start.
        public mutating func trimEnd(to t: Double) {
            let hi = max(snappedEnd(t), min(duration, Double(frame(bounds.lowerBound) + 10) / frameRate))
            bounds = min(bounds.lowerBound, hi)...hi
        }

        private func snappedEnd(_ t: Double) -> Double {
            frame(t) >= lastFrame ? duration : Double(frame(t)) / frameRate
        }

        /// The last frame the planners count (`FrameAxis.lastFrame`).
        private var lastFrame: Int { max(10, Int((duration * frameRate).rounded()) - 1) }
        /// The frame shown at `t`: any time, infinity included (clamped before it becomes a whole number, which traps
        /// on infinity).
        private func frame(_ t: Double) -> Int { Int(min(Double(lastFrame), max(0, (t * frameRate + 1e-6).rounded(.down)))) }
        /// The latest earlier end that leaves ten frames up to `hi`.
        func latestLo(for hi: Double) -> Double { max(bounds.lowerBound, Double(max(0, frame(hi) - 10)) / frameRate) }
        /// The earliest later end that leaves ten frames from `lo`.
        func earliestHi(for lo: Double) -> Double { Double(frame(lo) + 10) / frameRate }
        /// The latest earlier end there can be at all.
        var latestLo: Double { latestLo(for: bounds.upperBound) }
        /// The earliest later end there can be at all.
        var earliestHi: Double { earliestHi(for: bounds.lowerBound) }
    }

    /// The stretch's earlier and later end, source seconds.
    public private(set) var lo: Double
    public private(set) var hi: Double
    public var direction: PlayDirection

    /// Where the animation stops, and what the lock screen shows at rest.
    public var cover: Double { direction == .forward ? hi : lo }
    /// Where the animation starts: the other end.
    public var start: Double { direction == .forward ? lo : hi }
    public var span: Double { hi - lo }

    /// A new video: forward, `defaultSpan` ending on `cover`.
    public init(cover: Double, limits: Limits) {
        let b = limits.bounds
        direction = .forward
        hi = min(b.upperBound, max(limits.earliestHi, cover))
        lo = min(max(b.lowerBound, hi - Self.defaultSpan), limits.latestLo(for: hi))
    }

    /// Puts the cover at `t` and carries the stretch with it: the length stays (`keeping` another one, for a drag
    /// that began with it), shorter only where the kept part ends.
    public mutating func moveCover(to t: Double, keeping span: Double? = nil, limits: Limits) {
        let length = span ?? self.span, b = limits.bounds
        if direction == .forward {
            hi = min(b.upperBound, max(limits.earliestHi, t))
            lo = min(max(b.lowerBound, hi - length), limits.latestLo(for: hi))
        } else {
            lo = min(max(b.lowerBound, t), limits.latestLo)
            hi = max(min(b.upperBound, lo + length), limits.earliestHi(for: lo))
        }
    }

    /// Puts the start at `t`; the cover stays.
    public mutating func moveStart(to t: Double, limits: Limits) {
        if direction == .forward {
            lo = min(max(limits.bounds.lowerBound, t), limits.latestLo(for: hi))
        } else {
            hi = max(min(limits.bounds.upperBound, t), limits.earliestHi(for: lo))
        }
    }

    /// `fit(into:)` on a copy. While the kept part is being trimmed the App fits the stretch picked before the trim, not the
    /// one pushed by the last handle position, so a trim that widens again gives the pick back (user 12-02: 「即使拖动后
    /// 再动画范围之内了，也要能返回」).
    public func fitted(into limits: Limits) -> ClipRange {
        var copy = self
        copy.fit(into: limits)
        return copy
    }

    /// The kept part changed: a stretch inside it stays as it is. An end it no longer holds comes to the kept part's
    /// end, and the other end stays (user 12-02: 「视频推动动画的时候，不应该一并推动封面」) until the stretch is down to ten
    /// frames; only then is that one pushed along. The direction is unchanged.
    public mutating func fit(into limits: Limits) {
        let b = limits.bounds
        let cutStart = lo < b.lowerBound, cutEnd = hi > b.upperBound
        guard cutStart || cutEnd else { return }
        if cutEnd { hi = b.upperBound }
        if cutStart {
            lo = b.lowerBound
            hi = max(hi, limits.earliestHi(for: lo))
        }
        if cutEnd { lo = min(lo, limits.latestLo(for: hi)) }
    }
}

/// A trim handle dragged near the edge of the stretch sits on it instead of pushing the stretch along (user 12-02:
/// 「拖动裁剪两端的时候应该默认能优先吸附而不是直接推着动画范围走」). The reach is on both sides of the edge, so leaving
/// takes a deliberate push and coming back finds the edge again.
public enum TrimSnap {
    /// `t` (seconds), or `edge` when `t` lies within `tolerance` of it; `edge` nil: no stretch to stick to. The end of the
    /// kept part is the start of a whole frame (`Limits.trimEnd`), so the end handle passes `frameRate` and sits on the
    /// first frame at or after the edge: the stretch ends inside the kept part instead of a fraction of a frame past it.
    public static func snapped(_ t: Double, to edge: Double?, within tolerance: Double, frameRate: Double? = nil) -> Double {
        guard let edge, tolerance > 0, abs(t - edge) <= tolerance else { return t }
        guard let frameRate else { return edge }
        return (edge * frameRate - 1e-6).rounded(.up) / frameRate
    }

    /// The edges the two handles stick to while the stretch is shown in 视频: the one that did not push it sticks to the
    /// edge drawn there (the pushed stretch's), the one that did to where the pick was, so dragging back finds it.
    public static func edges(picked: ClipRange, shown: ClipRange) -> (lo: Double, hi: Double) {
        (min(picked.lo, shown.lo), max(picked.hi, shown.hi))
    }
}
