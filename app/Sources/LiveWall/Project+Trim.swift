import Foundation
import LiveWallCore

/// 裁剪视频 (the kept part of the source) and the lock-screen preview of one frame (user 12-01: 「我很难判断现在选的时间
/// 范围在原视频长度的哪里」「选起点的时候点击默认是预览点击位置的帧，而不是选起点，拖动箭头才是」).
extension Project {
    /// Less than the whole video is kept.
    var isTrimmed: Bool { limits.isTrimmed }

    /// I / O in the 裁剪视频 view: the kept part starts or ends at the play head.
    func trimStartToPlayhead() {
        beginEdit(); changeTrim { $0.trimStart(to: playhead) }; endEdit("裁剪视频")
    }

    func trimEndToPlayhead() {
        beginEdit(); changeTrim { $0.trimEnd(to: playhead) }; endEdit("裁剪视频")
    }

    /// 还原整段: the whole video again; the stretch stays where it is.
    func keepWholeVideo() {
        beginEdit(); changeTrim { $0.trimStart(to: 0); $0.trimEnd(to: .infinity) }; endEdit("裁剪视频")
    }

    // MARK: preview

    /// Shows the source frame at `t` (inside the kept part) on the lock screen as a still; the start and the cover stay.
    /// It stays until the next action: space, a click on the lock screen, Esc, any change to the stretch, another view.
    /// Rides on the scrub machinery (`scrub(at:)`), held for as long as the preview is up, so a click's one seek is not
    /// dropped on mouse-up and the exact frame replaces the copy's.
    func preview(at t: Double) {
        pause()                         // playback started in 裁剪视频 would run on under the still
        let t = min(max(trim.lowerBound, t), trim.upperBound)
        previewTime = t
        playhead = t
        scrub(at: t)
    }

    /// Back to the animation (the plan plays once, as the picture changes back).
    func endPreview() {
        guard previewTime != nil else { return }
        previewTime = nil
        endScrub(keepPicture: false)
    }

    /// ← / → while previewing: the next or the previous source frame, inside the kept part.
    func stepPreview(frames n: Int) {
        guard let t = previewTime else { return }
        let fps = max(1, source?.frameRate ?? 30)
        // on the middle of a frame, so rounding never lands on the one before
        preview(at: ((t * fps + 1e-6).rounded(.down) + Double(n) + 0.5) / fps)
    }

    /// I / O while previewing: the start or the cover goes to the previewed frame, and the preview ends.
    func setStartToPreview() {
        guard let t = previewTime else { return }
        endPreview()
        beginEdit(); moveStart(to: t); endEdit("设定起点")
    }

    func setCoverToPreview() {
        guard let t = previewTime else { return }
        endPreview()
        beginEdit(); moveCover(to: t); endEdit("设定封面")
    }
}

// MARK: keys (the canvas and the 播放 menu)

extension Project {
    /// ← / →: the previewed frame on the lock screen while there is one; otherwise the play head in 裁剪视频.
    func stepFrame(_ n: Int) {
        if viewMode == .lockScreen, previewTime != nil { stepPreview(frames: n); return }
        viewMode = .source
        step(frames: n)
    }

    /// I: in 裁剪视频 the kept part starts at the play head; on the lock screen the start goes to the previewed frame.
    func markIn() {
        if viewMode == .source { trimStartToPlayhead() } else { setStartToPreview() }
    }

    /// O: in 裁剪视频 the kept part ends at the play head; on the lock screen the cover goes to the previewed frame.
    func markOut() {
        if viewMode == .source { trimEndToPlayhead() } else { setCoverToPreview() }
    }
}
