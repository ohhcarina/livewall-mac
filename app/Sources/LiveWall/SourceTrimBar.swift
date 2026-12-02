import AppKit
import LiveWallCore
import SharedUI
import SwiftUI

/// The 视频 view's timeline: the whole video in one row with the kept part between two trim handles, like trimming
/// in Photos or QuickTime (user 12-01: 「视频tab改成裁剪视频，裁剪完了之后锁屏tab就只能应用这部分」), and under it where the
/// wallpaper animation's stretch lies (「我很难判断现在选的时间范围在原视频长度的哪里」), once the person has picked one in 壁纸
/// (12-02: 「在改了先进视频之后，可以不加这个，等锁屏调整过之后再加」). Clicking or dragging in the pictures moves the play head and
/// shows that frame; only the handles change what is kept, showing the frame under the handle while dragged. A handle that
/// comes near the stretch's edge sits on it, and pushing the stretch is undone by dragging back (`Project.changeTrim`).
struct SourceTrimBar: View {
    @Bindable var project: Project

    private let stripHeight: CGFloat = 76
    private let handleWidth: CGFloat = 14
    /// The lane under the pictures that marks the animation's stretch.
    private let laneGap: CGFloat = 10
    private let laneHeight: CGFloat = 18

    private enum Drag: Equatable { case start, end, playhead }
    @State private var dragging: Drag?
    /// How far from the trim edge the pointer took the handle, so the edge does not jump to the pointer.
    @State private var grab: CGFloat = 0
    /// The dragged handle is held on the stretch's edge (for the one tap of feedback when it takes hold).
    @State private var stuck = false
    /// How far from the stretch's edge, in points, a handle is taken onto it.
    private let snapReach: Double = 9
    /// The edges the handles stick to, taken once when a drag begins: the stretch is pushed by the dragged handle itself,
    /// so edges read again on every move would run along with it and the handle would hop a reach at a time.
    @State private var grabbedEdges: (lo: Double, hi: Double)?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            playButton
            VStack(alignment: .leading, spacing: 6) {
                header
                row.frame(height: stripHeight + laneGap + laneHeight)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("裁剪视频").fontWeight(.semibold)
            Spacer()
            Text(keptLabel).foregroundStyle(.secondary).monospacedDigit()
            if project.isTrimmed {
                Button("还原整段", systemImage: "arrow.uturn.backward") { project.keepWholeVideo() }
                    .controlSize(.small)
                    .help("保留整段视频；壁纸动画取的那一段不变")
                    .transition(.opacity)
            }
        }
        .font(.caption)
        .frame(height: 20)
    }

    /// 「0:05.0 – 0:12.5 · 保留 7.5 秒，共 30.0 秒」
    private var keptLabel: String {
        let kept = project.trim
        if !project.isTrimmed { return String(format: "整段 %.1f 秒 · 拖动两端的把手裁剪", project.duration) }
        return String(format: "%@ – %@ · 保留 %.1f 秒，共 %.1f 秒", Project.clock(kept.lowerBound), Project.clock(kept.upperBound),
                      kept.upperBound - kept.lowerBound, project.duration)
    }

    private var playButton: some View {
        Button { project.togglePlay() } label: {
            // a plain circle: the bar itself is the glass, no glass on glass
            Image(systemName: project.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.12), in: Circle())
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(project.isPlaying ? "暂停" : "播放")
        .help(project.isPlaying ? "暂停（空格键）" : "播放保留的部分（空格键）")
    }

    // MARK: the row

    private var row: some View {
        GeometryReader { geo in
            let inner = max(1, geo.size.width - 2 * handleWidth)
            let total = max(project.duration, 0.001)
            let x = { (t: Double) -> CGFloat in handleWidth + CGFloat(t / total) * inner }
            let time = { (px: CGFloat) -> Double in Double(min(max(0, (px - handleWidth) / inner), 1)) * total }
            let kept = project.trim
            let loX = x(kept.lowerBound), hiX = x(kept.upperBound)

            ZStack(alignment: .topLeading) {
                // the whole video; outside the kept part dimmed
                ZStack(alignment: .topLeading) {
                    if project.filmstrip.isEmpty {
                        LoadingStrip(slots: 16).frame(width: inner, height: stripHeight)
                    } else {
                        filmstrip(project.filmstrip, width: inner, height: stripHeight)
                    }
                    Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, loX - handleWidth), height: stripHeight)
                    Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, handleWidth + inner - hiX), height: stripHeight)
                        .offset(x: hiX - handleWidth)
                }
                .frame(width: inner, height: stripHeight, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .gesture(playheadDrag(time: time))
                .help("点按或拖动，查看这一帧；拖动黄色把手裁剪")
                .offset(x: handleWidth)

                trimFrame(loX: loX, hiX: hiX)
                handle(leading: true).offset(x: loX - handleWidth)
                    .gesture(handleDrag(.start, edgeX: loX, time: time, secondsPerPoint: total / Double(inner)))
                    .help("裁剪起点（I 设在播放头）")
                    .accessibilityElement()
                    .accessibilityLabel("裁剪起点")
                    .accessibilityValue(Project.clock(kept.lowerBound))
                    .accessibilityAdjustableAction { nudge(.start, $0) }
                handle(leading: false).offset(x: hiX)
                    .gesture(handleDrag(.end, edgeX: hiX, time: time, secondsPerPoint: total / Double(inner)))
                    .help("裁剪终点（O 设在播放头）")
                    .accessibilityElement()
                    .accessibilityLabel("裁剪终点")
                    .accessibilityValue(Project.clock(kept.upperBound))
                    .accessibilityAdjustableAction { nudge(.end, $0) }

                Capsule().fill(.white).frame(width: 2, height: stripHeight + 6)
                    .shadow(color: .black.opacity(0.45), radius: 2)
                    .offset(x: x(project.playhead) - 1, y: -3)
                    .allowsHitTesting(false)

                stretchLane(x: x, width: geo.size.width)
                    .offset(y: stripHeight + laneGap)
                    .opacity(project.animationPicked ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: project.animationPicked)
            }
            .coordinateSpace(name: "trimRow")
        }
    }

    /// The yellow frame around the kept part, between the handles.
    private func trimFrame(loX: CGFloat, hiX: CGFloat) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.yellow).frame(height: 3)
            Spacer(minLength: 0)
            Rectangle().fill(Color.yellow).frame(height: 3)
        }
        .frame(width: max(0, hiX - loX), height: stripHeight)
        .offset(x: loX)
        .allowsHitTesting(false)
    }

    private func handle(leading: Bool) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: leading ? 7 : 0, bottomLeadingRadius: leading ? 7 : 0,
                               bottomTrailingRadius: leading ? 0 : 7, topTrailingRadius: leading ? 0 : 7)
            .fill(Color.yellow)
            .frame(width: handleWidth, height: stripHeight)
            .overlay(Image(systemName: leading ? "chevron.compact.left" : "chevron.compact.right")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.7)))
            // 26 pt wide to point at, not just the 14 drawn
            .contentShape(Rectangle().inset(by: -6))
            .trimHandleCursor(leading: leading)
    }

    /// Where the wallpaper's animation comes from in the whole video, once the person has picked it in 壁纸: a bar over its
    /// stretch and the cover's yellow pin, with the words beside it: 「壁纸动画 0:08.2 → 封面 0:10.0」 (forward; in reverse
    /// the cover is the earlier time, 「壁纸动画 0:10.0 → 封面 0:08.2」: always from where it starts to where it stops).
    private func stretchLane(x: (Double) -> CGFloat, width: CGFloat) -> some View {
        let clip = project.clip
        let loX = x(clip.lo), hiX = x(clip.hi)
        let barWidth = max(6, hiX - loX)
        let barX = (loX + hiX - barWidth) / 2
        let coverX = x(clip.cover)
        let start = Project.clock(clip.start), cover = Project.clock(clip.cover)
        let words = Text("壁纸动画 ").foregroundStyle(.secondary)
            + Text("\(start) → ").foregroundStyle(.secondary)
            + Text("封面 \(cover)").foregroundStyle(Color.yellow)
        // the words on whichever side has room
        let labelWidth: CGFloat = 190
        let onLeft = barX + barWidth + labelWidth + 8 > width
        return ZStack(alignment: .topLeading) {
            Capsule().fill(.white.opacity(0.85)).frame(width: barWidth, height: 6)
                .offset(x: barX, y: (laneHeight - 6) / 2)
            Capsule().fill(Color.yellow).frame(width: 4, height: laneHeight)
                .shadow(color: .black.opacity(0.5), radius: 1.5)
                .offset(x: coverX - 2)
            words.font(.caption2).monospacedDigit()
                .fixedSize()
                .frame(width: labelWidth, height: laneHeight, alignment: onLeft ? .trailing : .leading)
                .offset(x: onLeft ? barX - labelWidth - 8 : barX + barWidth + 8)
        }
        .frame(width: width, height: laneHeight, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("壁纸动画取自视频的这一段")
        .accessibilityValue("从 \(start) 到封面 \(cover)")
        .accessibilityHidden(!project.animationPicked)
    }

    private func filmstrip(_ images: [CGImage], width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: width / CGFloat(max(1, images.count)), height: height).clipped()
            }
        }
        .frame(width: width, height: height, alignment: .leading)
    }

    // MARK: dragging

    /// In the pictures: the play head goes there and the video shows that frame; the kept part stays.
    private func playheadDrag(time: @escaping (CGFloat) -> Double) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimRow"))
            .onChanged { g in
                if dragging == nil { dragging = .playhead; project.pause() }
                project.seek(to: time(g.location.x))
            }
            .onEnded { _ in dragging = nil }
    }

    /// A trim handle: its edge follows the pointer (one undo step per drag) and the video shows the frame there.
    private func handleDrag(_ which: Drag, edgeX: CGFloat, time: @escaping (CGFloat) -> Double,
                            secondsPerPoint: Double) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("trimRow"))
            .onChanged { g in
                if dragging == nil {
                    dragging = which
                    grab = g.startLocation.x - edgeX
                    grabbedEdges = project.snapEdges
                    project.pause()
                    project.beginEdit()
                }
                // near the edge of the stretch shown below, the handle sits on it; a push past the reach moves the stretch along
                let edge = grabbedEdges.map { which == .start ? $0.lo : $0.hi }
                let raw = time(g.location.x - grab)
                let fps = max(1, project.source?.frameRate ?? 30)
                let t = TrimSnap.snapped(raw, to: edge, within: snapReach * secondsPerPoint, frameRate: which == .end ? fps : nil)
                let holding = edge != nil && t != raw
                if holding != stuck {
                    stuck = holding
                    if holding { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
                }
                if which == .start {
                    project.changeTrim { $0.trimStart(to: t) }
                    project.seek(to: project.trim.lowerBound)
                } else {
                    project.changeTrim { $0.trimEnd(to: t) }
                    // the last frame kept: the one shown at the end (`ClipRange.Limits.bounds`), or the video's last
                    let half = 0.5 / max(1, project.source?.frameRate ?? 30)
                    project.seek(to: min(project.trim.upperBound + half, project.duration - half))
                }
            }
            .onEnded { _ in
                project.endEdit("裁剪视频")
                dragging = nil
                grabbedEdges = nil
                stuck = false
            }
    }

    /// VoiceOver: one source frame per step.
    private func nudge(_ which: Drag, _ direction: AccessibilityAdjustmentDirection) {
        let d = (direction == .increment ? 1.0 : -1.0) / max(1, project.source?.frameRate ?? 30)
        project.beginEdit()
        if which == .start {
            let t = project.trim.lowerBound + d
            project.changeTrim { $0.trimStart(to: t) }
        } else {
            let t = project.trim.upperBound + d
            project.changeTrim { $0.trimEnd(to: t) }
        }
        project.endEdit("裁剪视频")
    }
}

extension View {
    /// The system's pointer for dragging one edge of a range sideways (a trim handle): the frame-resize arrows for that
    /// edge on macOS 15+, the left-right resize cursor before.
    @ViewBuilder
    func trimHandleCursor(leading: Bool) -> some View {
        if #available(macOS 15, *) {
            self.pointerStyle(.frameResize(position: leading ? .leading : .trailing))
        } else {
            self.resizeCursor()
        }
    }
}
