import LiveWallCore
import SharedUI
import SwiftUI

/// The lock-screen view's timeline in two rows, in the order people decide (11-12, the user picked this from three
/// mock-ups in `_archive/_handoff/1111-时间轴三版.html`), over the kept part of the video only (裁剪视频, 12-01):
/// 1. 选封面 — the kept part; pointing anywhere puts the cover (where the animation stops) there.
/// 2. 选起点 — the seconds between the cover and the start, enlarged so even a fraction of a second can be dragged, with
///    the start handle: before the cover forward (the cover at the right), after it in reverse (the cover at the left),
///    always at the same scale, empty past the kept part's ends. Clicking or dragging on its pictures previews that
///    frame on the lock screen; only the handle moves the start (12-01 「点击默认是预览点击位置的帧，而不是选起点，拖动箭头
///    才是」). Once 「找最顺的起点」 has run, the colour bar under it says how the animation feels for a start at each place
///    (hover for the words).
struct TrimBar: View {
    @Bindable var project: Project

    private let coverHeight: CGFloat = 34
    private let startHeight: CGFloat = 44
    private let tickArea: CGFloat = 14
    private let zoneHeight: CGFloat = 6
    private let zoneGap: CGFloat = 5
    private let handleWidth: CGFloat = 14

    private enum Drag { case cover, start }
    @State private var dragging: Drag?
    /// Whether the drag started in the lock-screen view, and where the cover was then.
    @State private var fromLock = false
    @State private var coverAtBegin: Double?
    /// The stretch's length when the drag began: the cover drags the whole stretch (it shrinks only against 0:00).
    @State private var spanAtBegin: Double = 0
    /// Fine scrubbing (11-18, 「最好跟系统相册的编辑一样，能够在长按的时候精确控制」「应该同时放大时间轴」): holding the
    /// cover still for a moment zooms the cover row in on the seconds around it, `pointsPerFrame` per source frame, with
    /// the cover staying under the pointer; it zooms back out when the button goes up. The window shown while zoomed.
    @State private var fine: ClosedRange<Double>?
    /// Pictures for the zoomed window (the whole-video strip is far too coarse there).
    @State private var fineStrip: (window: ClosedRange<Double>, images: [CGImage])?
    @State private var holdTimer: Task<Void, Never>?
    /// Where the pointer was when the current wait for a hold began, and where it is now.
    @State private var holdX: CGFloat = 0
    @State private var lastX: CGFloat = 0
    @State private var coverRowWidth: CGFloat = 1
    private let pointsPerFrame: CGFloat = 8
    /// The start row's window while the start is dragged: held still (the scale must not change under the pointer),
    /// widened when the pointer pushes past its left end, zoomed in on a hold (`startZoomed`).
    @State private var frozenWindow: ClosedRange<Double>?
    /// Holding the start still zoomed the start row in on it, `pointsPerFrame` per source frame (like the cover row).
    @State private var startZoomed = false
    @State private var startRowWidth: CGFloat = 1
    /// The cover is dragged, or its plan has not answered yet (or failed): what the start row has of the last plan
    /// belongs to another cover. `Project.answeredCover` knows; no guessing here (11-18 review).
    private var coverIsMoving: Bool { dragging == .cover || project.answersAreStale }
    /// Finer pictures for the start row (the whole-video strip has too few to fill it), with the video they are of.
    @State private var zoomStrip: (video: URL?, window: ClosedRange<Double>, images: [CGImage])?
    /// The pictures, while they are of the video that is open (the same window of another video needs its own).
    private var startPictures: (window: ClosedRange<Double>, images: [CGImage])? {
        zoomStrip.flatMap { $0.video == project.sourceURL ? (window: $0.window, images: $0.images) : nil }
    }
    /// What the start row's pictures depend on: the same window of another video needs its own.
    private struct StripKey: Equatable {
        var video: URL?
        var window, filmed: ClosedRange<Double>
    }
    @State private var barHovered = false
    /// The planned frame the pointer is over (bubble with its picture). `LIVEWALL_STATE=tick` shows one, for screenshots.
    @State private var hoverTick: Int? = ProcessInfo.processInfo.environment["LIVEWALL_STATE"]?.contains("tick") == true ? 3 : nil
    /// Where the pointer is on the colour bar, as a fraction of its width. `LIVEWALL_STATE=skip` shows one.
    @State private var hoverZone: Double? = ProcessInfo.processInfo.environment["LIVEWALL_STATE"]?.contains("skip") == true ? 0.12 : nil

    /// The cover is the stretch's later end and the start lies before it; in reverse the other way round.
    private var forward: Bool { project.clip.direction == .forward }
    /// Room for the start handle on the side it sits on, and for the frame on the other.
    private var leadPad: CGFloat { forward ? handleWidth : 3 }
    private var trailPad: CGFloat { forward ? 3 : handleWidth }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            playButton
            VStack(alignment: .leading, spacing: 5) {
                title("选封面", note: keptNote) { coverLabel }
                // lined up with the start row's pictures (its handle sits beside them)
                coverRow.frame(height: coverHeight).padding(.leading, leadPad).padding(.trailing, trailPad)
                title("选起点") {
                    if project.searching != nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("正在找最顺的起点…")
                        }
                    } else {
                        Text(String(format: "%@ %.1f 秒 · %.1f× 快放", project.startSide, project.span, project.speedUp))
                            .monospacedDigit()
                            .help("锁屏只用约 0.75 秒播这一整段，所以是快放")
                    }
                }
                .padding(.top, 6)
                startRow.frame(height: tickArea + startHeight + zoneGap + zoneHeight)
            }
        }
        .onHover { barHovered = $0 && !SnapshotHook.scripted }
        // another video: a drag cut off without its end (gesture cancelled) must not carry over (11-18 re-review)
        .task(id: fine) {
            guard let window = fine, let asset = project.previewAsset else { return }
            if fineStrip != nil { try? await Task.sleep(for: .milliseconds(150)) }      // panning: once it settles
            if Task.isCancelled { return }
            let images = await PreviewImages.filmstrip(of: asset, from: window.lowerBound, to: window.upperBound, count: 12)
            if !Task.isCancelled, !images.isEmpty { withAnimation(.easeOut(duration: 0.2)) { fineStrip = (window, images) } }
        }
        .task(id: project.trim) {
            // pictures of the kept part for the cover row, once the trim has settled
            let kept = project.trim
            guard project.isTrimmed, project.keptStrip?.window != kept else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let asset = project.previewAsset else { return }
            let images = await PreviewImages.filmstrip(of: asset, from: kept.lowerBound, to: kept.upperBound)
            if !Task.isCancelled, !images.isEmpty, project.trim == kept {
                withAnimation(.easeOut(duration: 0.2)) { project.keptStrip = (kept, images) }
            }
        }
        .onChange(of: project.sourceURL) {
            holdTimer?.cancel(); holdTimer = nil
            fine = nil; fineStrip = nil; dragging = nil; frozenWindow = nil; startZoomed = false
        }
    }

    private func title(_ text: String, note: String? = nil, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(text).fontWeight(.semibold)
            if let note { Text(note).foregroundStyle(.secondary).monospacedDigit() }
            Spacer()
            trailing().foregroundStyle(.secondary)
        }
        .font(.caption)
        .opacity((dragging != nil && fine == nil) || project.isPlaying ? 0.5 : 1)
    }

    /// Where the kept part lies in the video, in its own times, once trimmed: the rows show only that part.
    private var keptNote: String? {
        guard project.isTrimmed else { return nil }
        return "裁剪后 \(clock(project.trim.lowerBound)) – \(clock(project.trim.upperBound))（共 \(clock(project.duration))）"
    }

    /// The cover is what the lock screen shows most of the time: its picture, not just its time.
    private var coverLabel: some View {
        HStack(spacing: 6) {
            if let cover = project.frames.last {
                Image(decorative: cover, scale: 1).resizable()
                    .aspectRatio(project.aspect, contentMode: .fill)
                    .frame(width: 16 * CGFloat(project.aspect), height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.yellow, lineWidth: 1.5))
            }
            if fine != nil {
                Text("逐帧").font(.caption2.weight(.semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.yellow, in: Capsule())
                    .transition(.opacity)
            }
            Text("封面 " + clock(project.clip.cover, precise: fine != nil)).monospacedDigit()
        }
        .help("动画停在这一帧，也是锁屏平时的画面。拖动时按住不动片刻可以逐帧微调")
    }

    /// Wakes the (simulated) phone.
    private var playButton: some View {
        Button {
            project.wake()
        } label: {
            // a plain circle: the bar itself is the glass, no glass on glass
            Image(systemName: "play.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.12), in: Circle())
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放锁屏动画")
        .help("播放锁屏动画（空格键）")
    }

    // MARK: row 1, the cover

    private var coverRow: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let kept = project.trim
            let shown = fine ?? kept
            let span = max(0.001, shown.upperBound - shown.lowerBound)
            let x = { (t: Double) -> CGFloat in CGFloat((t - shown.lowerBound) / span) * w }
            let time = { (px: CGFloat) -> Double in shown.lowerBound + Double(min(max(0, px / w), 1)) * span }
            let loX = x(project.clip.lo), hiX = x(project.clip.hi), coverX = x(project.clip.cover)

            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    // the whole-video strip, stretched with the zoom (that is the transition), finer pictures over it
                    if fine == nil {
                        if !project.isTrimmed {
                            filmstrip(project.filmstrip, width: w, height: coverHeight).transition(.opacity)
                        } else if let strip = project.keptStrip, strip.window == kept {
                            filmstrip(strip.images, width: w, height: coverHeight).transition(.opacity)
                        } else {
                            LoadingStrip(slots: 12).frame(width: w, height: coverHeight).transition(.opacity)
                        }
                    } else {
                        // zoomed: the loading strip under the window's own pictures, which lag a moment while it pans,
                        // never the coarse pictures stretched huge (11-18 review)
                        LoadingStrip(slots: 12).frame(width: w, height: coverHeight).transition(.opacity)
                        if let strip = fineStrip, strip.window.overlaps(shown) {
                            filmstrip(strip.images, width: x(strip.window.upperBound) - x(strip.window.lowerBound), height: coverHeight)
                                .offset(x: x(strip.window.lowerBound))
                                .transition(.opacity)
                        }
                    }
                    if fine != nil { frameTicks(shown: shown, width: w) }
                    Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, loX), height: coverHeight)
                    Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, w - hiX), height: coverHeight).offset(x: hiX)
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.yellow.opacity(0.9), lineWidth: 2)
                        .frame(width: max(4, hiX - loX + 2), height: coverHeight)
                        // a stretch too short to see keeps its 4 pt on the cover's side
                        .offset(x: forward ? min(loX - 1, hiX - 3) : loX - 1)
                }
                .frame(width: w, height: coverHeight, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .allowsHitTesting(false)

                // the cover: a tall yellow pin
                Capsule().fill(Color.yellow).frame(width: 4, height: coverHeight + 8)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .offset(x: coverX - 2, y: -4)
                    .allowsHitTesting(false)
                if let t = project.previewTime, shown.contains(t) { previewLine(at: x(t), height: coverHeight) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if dragging == nil { begin(.cover) }
                    let px = g.location.x
                    let previousX = lastX
                    lastX = px
                    // drift since the wait began, not per event: a slow steady drag is not a hold (11-18 review)
                    if fine == nil, holdTimer == nil || abs(px - holdX) > 3 { holdStill(at: px) }
                    if let window = fine {
                        // on the zoomed row, snapped to whole source frames; past either end the window pans along,
                        // so frame by frame goes on as far as the drag does (11-18 review)
                        let fps = max(1, project.source?.frameRate ?? 30)
                        // past an end, the window pans by how far the pointer moved this time (not by how far out it is,
                        // which ran away while held there), never past the video, and only while the cover follows
                        let span = window.upperBound - window.lowerBound
                        var pan = 0.0
                        if px > w, px > previousX { pan = Double((px - max(previousX, w)) / w) * span }
                        if px < 0, px < previousX { pan = Double((px - min(previousX, 0)) / w) * span }
                        pan = min(max(pan, kept.lowerBound - window.lowerBound), kept.upperBound - window.upperBound)
                        let moved = (window.lowerBound + pan)...(window.upperBound + pan)
                        let t = min(max(moved.lowerBound, moved.lowerBound + Double(px / w) * span), moved.upperBound)
                        project.moveCover(to: ((t * fps).rounded(.down) + 0.5) / fps, keeping: spanAtBegin)
                        if pan != 0, moved.contains(project.clip.cover) { fine = moved }
                    } else {
                        project.moveCover(to: time(px), keeping: spanAtBegin)
                    }
                    if fromLock {
                        project.scrub(at: project.clip.cover)               // stays on the lock screen
                    } else {
                        project.seek(to: project.clip.cover)
                    }
                }
                .onEnded { _ in end("调整封面") })
            .onAppear { coverRowWidth = w }
            .onChange(of: w) { coverRowWidth = w }
            .help("点按或拖动，动画停在哪一帧；拖动时按住不动片刻，时间轴放大，可以逐帧微调")
            .accessibilityElement()
            .accessibilityLabel("封面")
            .accessibilityValue(clock(project.clip.cover))
            .accessibilityAdjustableAction { nudge(start: false, $0) }
        }
    }

    /// A thin mark for every source frame on the zoomed cover row.
    private func frameTicks(shown: ClosedRange<Double>, width: CGFloat) -> some View {
        let fps = max(1, project.source?.frameRate ?? 30)
        return Canvas { gc, size in
            let span = shown.upperBound - shown.lowerBound
            var f = (shown.lowerBound * fps).rounded(.up)
            while f / fps <= shown.upperBound {
                let px = CGFloat((f / fps - shown.lowerBound) / span) * size.width
                gc.fill(Path(CGRect(x: px - 0.5, y: 0, width: 1, height: 5)), with: .color(.white.opacity(0.6)))
                f += 1
            }
        }
        .frame(width: width, height: coverHeight)
        .transition(.opacity)
    }

    // MARK: row 2, the start

    /// The seconds from the cover toward the start that the row shows. It changes only with what the person does (11-20,
    /// the user: 「范围在很多情况下会自己变，让人有不确定感，这块你参考下成熟做法吧」; 11-18 「底下不管怎么样都应该是固定的」):
    /// like the trim bar in Photos, one scale that slides with the cover, past the video's ends too (drawn empty: filling
    /// the row there made a stretch at the end look selected all over in reverse), zoomed in while the handle is held,
    /// widened when the start is pushed past the far edge.
    private var zoomWindow: ClosedRange<Double> {
        let cover = project.clip.cover, width = max(zoomWidth, 0.001)
        return forward ? (cover - width)...cover : cover...(cover + width)
    }

    /// How many seconds the row shows: `SegmentPlanner.startReach` (what the search covers; the kept part if shorter),
    /// or as far as the start if that is farther (pushed past the far edge, keys, undo). So it narrows again when the
    /// start comes back (11-20 「放大了之后没办法缩小了」).
    private var zoomWidth: Double {
        max(min(SegmentPlanner.startReach, project.trim.upperBound - project.trim.lowerBound), project.span * 1.05)
    }

    /// The part of a window the kept part of the video has pictures for.
    private func filmed(_ window: ClosedRange<Double>) -> ClosedRange<Double> {
        let kept = project.trim
        let lo = min(max(kept.lowerBound, window.lowerBound), kept.upperBound)
        return lo...max(lo + 0.001, min(kept.upperBound, window.upperBound))
    }

    private var startRow: some View {
        GeometryReader { geo in
            let shown = frozenWindow ?? zoomWindow
            let span = shown.upperBound - shown.lowerBound
            let inner = max(1, geo.size.width - handleWidth - 3)        // room for the handle one side, the frame the other
            let x = { (t: Double) -> CGFloat in leadPad + CGFloat((t - shown.lowerBound) / span) * inner }
            let startX = x(project.clip.start), coverX = x(project.clip.cover)
            let top = tickArea

            ZStack(alignment: .topLeading) {
                ticks(x: x)

                // pictures of this window once decoded; until then a placeholder that says so. (Stretching the
                // whole-video strip to the window made each of its pictures hundreds of points wide, 11-18:
                // 「在加载的时候会变得很大一张」)
                ZStack(alignment: .topLeading) {
                    let video = filmed(shown)
                    let videoX = x(video.lowerBound) - leadPad, videoWidth = max(0, x(video.upperBound) - x(video.lowerBound))
                    if let zoom = startPictures, zoom.window == video {
                        filmstrip(zoom.images, width: videoWidth, height: startHeight).offset(x: videoX).transition(.opacity)
                    } else {
                        LoadingStrip(slots: max(2, Int(16 * videoWidth / inner))).frame(width: videoWidth, height: startHeight)
                            .offset(x: videoX).transition(.opacity)
                        // the last window's pictures where they belong in this one, until its own come (11-20: the row
                        // widens as the start is pushed out, 「选起点又加载了一下」)
                        if let zoom = startPictures { placedStrip(zoom, x: { x($0) - leadPad }) }
                    }
                    let kept = project.trim
                    nothing(kept.lowerBound > 0 ? "已裁掉" : "视频开头之前没有画面", from: shown.lowerBound,
                            to: min(kept.lowerBound, shown.upperBound), x: { x($0) - leadPad })
                    nothing(kept.upperBound < project.duration ? "已裁掉" : "视频结尾之后没有画面",
                            from: max(kept.upperBound, shown.lowerBound), to: shown.upperBound, x: { x($0) - leadPad })
                    // beyond the start: not played
                    Rectangle().fill(.black.opacity(0.55))
                        .frame(width: max(0, forward ? startX - leadPad : inner - (startX - leadPad)), height: startHeight)
                        .offset(x: forward ? 0 : startX - leadPad)
                }
                .frame(width: inner, height: startHeight, alignment: .topLeading)
                .clipped()
                .background(Color.black.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .offset(x: leadPad, y: top)
                .contentShape(Rectangle())
                .gesture(previewDrag(shown: shown))
                .help("点按或拖动，在锁屏上预览这一帧；拖动黄色把手才改变起点")

                // the chosen stretch, and its handle
                UnevenRoundedRectangle(topLeadingRadius: forward ? 0 : 7, bottomLeadingRadius: forward ? 0 : 7,
                                       bottomTrailingRadius: forward ? 7 : 0, topTrailingRadius: forward ? 7 : 0)
                    .strokeBorder(Color.yellow, lineWidth: 3)
                    .frame(width: max(3, abs(coverX - startX) + 3), height: startHeight)
                    .offset(x: forward ? startX : coverX - 3, y: top)
                    .allowsHitTesting(false)
                handle.offset(x: forward ? startX - handleWidth : startX, y: top)
                    .gesture(startDrag(shown: shown))
                    .help("起点：从这里到封面整段都会播，离封面越近越平滑")
                    .accessibilityElement()
                    .accessibilityLabel("起点")
                    .accessibilityValue(clock(project.clip.start))
                    .accessibilityAdjustableAction { nudge(start: true, $0) }
                if let t = project.previewTime, shown.contains(t) { previewLine(at: x(t), height: startHeight).offset(y: top) }

                zoneBar(shown: shown, x: x)
                    .frame(width: inner, height: zoneHeight)
                    .offset(x: leadPad, y: top + startHeight + zoneGap)

                if let i = hoverTick, dragging == nil { tickBubble(i, x: x, width: geo.size.width) }
                if let f = hoverZone, dragging == nil, !shownBands().isEmpty {
                    zoneBubble(at: shown.lowerBound + f * span, x: leadPad + CGFloat(f) * inner, top: top)
                }
            }
            .coordinateSpace(name: "start")
            .onAppear { startRowWidth = inner }
            .onChange(of: inner) { startRowWidth = inner }
        }
        .task(id: startZoomed ? frozenWindow : nil) {
            // zoomed in on the start: pictures for that window, once it settles while panning
            guard startZoomed, let window = frozenWindow, let asset = project.previewAsset else { return }
            let opened = project.sourceURL
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
            let video = filmed(window)
            let images = await PreviewImages.filmstrip(of: asset, from: video.lowerBound, to: video.upperBound,
                                                       count: pictures(for: video, of: window))
            if !Task.isCancelled, !images.isEmpty { withAnimation(.easeOut(duration: 0.2)) { zoomStrip = (opened, video, images) } }
        }
        // the filmed part too: widening the kept part leaves the window where it is
        .task(id: StripKey(video: project.sourceURL, window: zoomWindow, filmed: filmed(zoomWindow))) {
            // pictures for the window, after the range has stopped moving
            guard project.previewAsset != nil else { return }
            let window = zoomWindow, target = filmed(window), opened = project.sourceURL
            if startPictures?.window == target { return }
            try? await Task.sleep(for: .milliseconds(250))
            // from the 4K original, after the cover's first picture (the decoder does one thing at a time at full speed);
            // from the editing copy, at once (11-20 「动完封面之后，选起点种的预览图不能马上出吗？」)
            while project.answersAreStale, project.source?.proxy == nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, let asset = project.previewAsset else { return }
            let images = await PreviewImages.filmstrip(of: asset, from: target.lowerBound, to: target.upperBound,
                                                       count: pictures(for: target, of: window))
            if !Task.isCancelled, !images.isEmpty { withAnimation(.easeOut(duration: 0.2)) { zoomStrip = (opened, target, images) } }
        }
    }

    /// As many pictures as fill the filmed part of a window the way 16 fill a whole one.
    private func pictures(for part: ClosedRange<Double>, of window: ClosedRange<Double>) -> Int {
        let share = (part.upperBound - part.lowerBound) / max(0.001, window.upperBound - window.lowerBound)
        return max(2, Int((16 * share).rounded(.up)))
    }

    /// A stretch of the row with no video under it.
    @ViewBuilder
    private func nothing(_ words: String, from: Double, to: Double, x: (Double) -> CGFloat) -> some View {
        if to - from > 1e-6 {
            let width = max(0, x(to) - x(from))
            ZStack {
                Rectangle().fill(.black.opacity(0.35))
                if width > 160 { Text(words).font(.caption2).foregroundStyle(.tertiary) }
            }
            .frame(width: width, height: startHeight)
            .offset(x: x(from))
            .allowsHitTesting(false)
        }
    }

    /// A click or a drag on the start row's pictures: the frame under the pointer on the lock screen, as a still; the
    /// start and the cover stay (`Project.preview(at:)`).
    private func previewDrag(shown: ClosedRange<Double>) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("start"))
            .onChanged { g in
                let px = g.location.x - leadPad, inner = max(1, startRowWidth)
                project.preview(at: shown.lowerBound + Double(min(max(0, px / inner), 1)) * (shown.upperBound - shown.lowerBound))
            }
    }

    /// The start handle dragged: the start follows the pointer on a scale that stays put. Past the
    /// far edge (away from the cover) the row widens (zoomed in, it pans), by how far the pointer moved each time; held
    /// still, it zooms in on the start for picking one source frame, and zooms back out on release (like the cover row,
    /// like Photos).
    private func startDrag(shown: ClosedRange<Double>) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("start"))
            .onChanged { g in
                if dragging == nil {
                    begin(.start)
                    frozenWindow = shown
                    lastX = g.location.x - leadPad
                }
                let inner = max(1, startRowWidth)
                let px = g.location.x - leadPad, previousX = lastX
                lastX = px
                if !startZoomed, holdTimer == nil || abs(px - holdX) > 3 { holdStartStill(at: px) }
                guard var window = frozenWindow else { return }
                let cover = project.clip.cover
                let span = window.upperBound - window.lowerBound
                // how far the pointer moved this time beyond the left and the right end of the row
                let beyondLeft = px < 0 && px < previousX ? Double((min(previousX, 0) - px) / inner) * span : 0
                let beyondRight = px > inner && px > previousX ? Double((px - max(previousX, inner)) / inner) * span : 0
                let outward = forward ? beyondLeft : beyondRight, inward = forward ? beyondRight : beyondLeft
                if outward > 0 {
                    // never past the video's end on that side, and never back from where the row already is
                    if forward {
                        let lo = min(window.lowerBound, max(project.trim.lowerBound, window.lowerBound - outward))
                        window = startZoomed ? lo...(lo + span) : lo...window.upperBound
                    } else {
                        let hi = max(window.upperBound, min(project.trim.upperBound, window.upperBound + outward))
                        window = startZoomed ? (hi - span)...hi : window.lowerBound...hi
                    }
                } else if startZoomed, inward > 0 {
                    // back toward the cover, no farther than it
                    if forward {
                        let hi = min(cover, window.upperBound + inward)
                        window = (hi - span)...hi
                    } else {
                        let lo = max(cover, window.lowerBound - inward)
                        window = lo...(lo + span)
                    }
                }
                frozenWindow = window
                var t = window.lowerBound + Double(min(max(0, px / inner), 1)) * (window.upperBound - window.lowerBound)
                if startZoomed {
                    let fps = max(1, project.source?.frameRate ?? 30)
                    t = ((t * fps).rounded(.down) + 0.5) / fps
                }
                project.moveStart(to: t)
                if fromLock {
                    project.scrub(at: project.clip.start)                   // the start's picture while it is dragged
                } else {
                    project.seek(to: project.clip.start)
                }
            }
            .onEnded { _ in end("调整起点") }
    }

    /// Restarts the wait for a hold on the start; once the pointer has rested, the start row zooms in on the start,
    /// `pointsPerFrame` per source frame, with the start staying under the pointer.
    private func holdStartStill(at px: CGFloat) {
        holdTimer?.cancel()
        holdX = px
        holdTimer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, dragging == .start, !startZoomed, let window = frozenWindow else { return }
            let inner = max(1, startRowWidth), fps = max(1, project.source?.frameRate ?? 30)
            let span = min(window.upperBound - window.lowerBound, Double(inner / pointsPerFrame) / fps)
            guard span < (window.upperBound - window.lowerBound) * 0.8 else { return }       // already that fine
            let cover = project.clip.cover
            var lo = project.clip.start - Double(min(max(0, lastX / inner), 1)) * span
            lo = forward ? min(max(project.trim.lowerBound, lo), cover - span) : max(min(lo, project.trim.upperBound - span), cover)
            withAnimation(.spring(duration: 0.35)) { frozenWindow = lo...(lo + span); startZoomed = true }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    /// Where the planned frames are: the plan's times, or while a moved start's plan is still coming, the same pattern
    /// stretched from the cover to the new start, so the marks follow the handle (11-20 「10帧在时间轴上的标记没有实时
    /// 跟随时间轴」). The plan's own times replace them when it is in.
    private var tickTimes: [Double] {
        let times = project.times
        guard !project.planIsCurrent, let first = times.first, let last = times.last, abs(last - first) > 1e-6 else { return times }
        // the shown plan's first frame onto the start, its last onto the cover (also right after switching direction)
        let cover = project.clip.cover, scale = (project.clip.start - cover) / (first - last)
        return times.map { cover + ($0 - last) * scale }
    }

    /// The 11 planned frames above the start row; the cover is the tall yellow one. Pointing at one shows its picture,
    /// clicking opens the details at that frame. Shown only while the pointer is on the bar.
    private func ticks(x: @escaping (Double) -> CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(tickTimes.enumerated()), id: \.offset) { i, t in
                let isCover = i == tickTimes.count - 1
                let lit = hoverTick == i
                Capsule().fill(isCover ? Color.yellow : Color.white.opacity(lit ? 1 : 0.8))
                    .frame(width: lit ? 3 : 2, height: isCover || lit ? 11 : 7)
                    .offset(x: x(t) - (lit ? 1.5 : 1), y: tickArea - 2 - (isCover || lit ? 11 : 7))
            }
            // the planned frames belong to the old cover while it is dragged: hidden until the new plan
            .opacity(coverIsMoving ? 0 : barHovered || hoverTick != nil || dragging != nil ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: barHovered)
            .allowsHitTesting(false)
            Color.clear
                .frame(maxWidth: .infinity).frame(height: tickArea)
                .allowsHitTesting(!coverIsMoving)              // the marks of another cover's plan: nothing to point at
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .named("start")) { phase in
                    guard !SnapshotHook.scripted else { return }
                    if case .active(let p) = phase { hoverTick = nearestTick(to: p.x, x: x) } else { hoverTick = nil }
                }
                .gesture(SpatialTapGesture(coordinateSpace: .named("start")).onEnded { tap in
                    if let i = nearestTick(to: tap.location.x, x: x) {
                        withAnimation(.easeOut(duration: 0.25)) { project.showFrameDetails(i) }
                    }
                })
                .accessibilityElement()
                .accessibilityLabel("动画的 \(project.times.count) 帧")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { project.showFrameDetails(project.times.count - 1) }
        }
    }

    // MARK: the colour bar

    private enum Zone { case smooth, jumpy, flashy, unknown }

    /// How the animation feels for a start at `t`: the same thresholds as the sidebar (SegmentPlanner.Feel).
    private func zone(at t: Double) -> Zone {
        guard let band = shownBands().first(where: { t >= $0.from - 0.005 && t <= $0.to + 0.005 }) else { return .unknown }
        return zone(band.feel)
    }

    /// The bands the bar shows: what 「找最顺的起点」 found for this cover, none while the cover moves.
    private func shownBands() -> [SegmentPlanner.FeelBand] {
        guard !coverIsMoving, let bands = project.feelBands else { return [] }
        return bands
    }

    private func zone(_ feel: SegmentPlanner.Feel) -> Zone {
        switch feel {
        case .smooth: .smooth
        case .jumpy: .jumpy
        case .flashy: .flashy
        }
    }

    private func color(_ zone: Zone) -> Color {
        switch zone {
        case .smooth: .green
        case .jumpy: .orange
        case .flashy: .red
        case .unknown: .white.opacity(0.2)
        }
    }

    private func words(_ zone: Zone) -> String {
        switch zone {
        case .smooth: "平滑"
        case .jumpy: "略有跳动"
        case .flashy: "跳动明显"
        case .unknown: "没有量过"
        }
    }

    /// The colour bar: empty until 「找最顺的起点」 has run for this cover, then one piece over what it measured (11-20,
    /// the user: 「橙色和绿色的颜色会从各自的起点出发而不是作为一个整体」「颜色条的出现时机也让人很奇怪」: it comes only when
    /// asked for, and whole); while it runs, a placeholder that says so.
    private func zoneBar(shown: ClosedRange<Double>, x: @escaping (Double) -> CGFloat) -> some View {
        let lo = shown.lowerBound, hi = shown.upperBound
        let origin = x(lo), width = x(hi) - x(lo)
        let bands: [(from: Double, to: Double, zone: Zone)] = shownBands().compactMap { b in
            let from = max(b.from, lo), to = min(b.to, hi)
            return to > from ? (from, to, zone(b.feel)) : nil
        }
        let searching = project.searching != nil
        let video = filmed(shown)
        return ZStack(alignment: .topLeading) {
            if !bands.isEmpty {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(bands.enumerated()), id: \.offset) { _, b in
                        Rectangle().fill(color(b.zone))
                            .frame(width: max(0, x(b.to) - x(b.from)), height: zoneHeight)
                            .offset(x: x(b.from) - origin)
                    }
                }
                .transition(.opacity)
            } else if searching {
                PendingBar().frame(width: max(0, x(video.upperBound) - x(video.lowerBound)), height: zoneHeight)
                    .offset(x: x(video.lowerBound) - origin).transition(.opacity)
            }
        }
        .frame(width: width, height: zoneHeight, alignment: .topLeading)
        .clipShape(Capsule())
        .animation(.easeOut(duration: 0.3), value: bands.isEmpty)
        // the bar itself, plus a few points above and below like a slider's track: 6 pt alone is hard to point at
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard !SnapshotHook.scripted else { return }
            if case .active(let p) = phase, width > 0 {
                hoverZone = min(max(0, Double(p.x / width)), 1)
            } else {
                hoverZone = nil
            }
        }
        .padding(.vertical, -5)
        .accessibilityHidden(true)
    }

    /// The words for the colour under the pointer, just above it.
    private func zoneBubble(at t: Double, x: CGFloat, top: CGFloat) -> some View {
        let z = zone(at: t)
        return HStack(spacing: 5) {
            Circle().fill(color(z)).frame(width: 7, height: 7)
            Text(words(z)).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .glassPanel(cornerRadius: 9)
        .fixedSize()
        // centred on the pointer; `position` keeps it from widening the row (an alignment guide pushed the row right)
        .position(x: x, y: top + startHeight + zoneGap - 13)          // just above the bar, at the pointer
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    // MARK: pieces

    /// `strip`'s pictures each at the stretch of time it stands for, `x` giving positions in the strip's frame.
    private func placedStrip(_ strip: (window: ClosedRange<Double>, images: [CGImage]), x: @escaping (Double) -> CGFloat) -> some View {
        let n = max(1, strip.images.count)
        let slot = (strip.window.upperBound - strip.window.lowerBound) / Double(n)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(strip.images.enumerated()), id: \.offset) { i, image in
                let from = strip.window.lowerBound + Double(i) * slot
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: max(1, x(from + slot) - x(from)), height: startHeight).clipped()
                    .offset(x: x(from))
            }
        }
        .allowsHitTesting(false)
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

    /// Where the frame previewed on the lock screen is.
    private func previewLine(at px: CGFloat, height: CGFloat) -> some View {
        Capsule().fill(.white).frame(width: 2, height: height + 6)
            .shadow(color: .black.opacity(0.45), radius: 2)
            .offset(x: px - 1, y: -3)
            .allowsHitTesting(false)
    }

    private var handle: some View {
        UnevenRoundedRectangle(topLeadingRadius: forward ? 7 : 0, bottomLeadingRadius: forward ? 7 : 0,
                               bottomTrailingRadius: forward ? 0 : 7, topTrailingRadius: forward ? 0 : 7)
            .fill(Color.yellow)
            .frame(width: handleWidth, height: startHeight)
            .overlay(Image(systemName: forward ? "chevron.compact.left" : "chevron.compact.right")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.7)))
            // 26 pt wide to point at, not just the 14 drawn
            .contentShape(Rectangle().inset(by: -6))
            .trimHandleCursor(leading: forward)
    }

    @ViewBuilder
    private func tickBubble(_ i: Int, x: (Double) -> CGFloat, width: CGFloat) -> some View {
        if i < project.times.count, i < project.frames.count {
            let isCover = i == project.times.count - 1
            let h: CGFloat = 96
            let w = h * CGFloat(project.aspect)
            VStack(spacing: 6) {
                Image(decorative: project.frames[i], scale: 1).resizable()
                    .frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isCover ? Color.yellow : .white.opacity(0.15), lineWidth: isCover ? 2 : 1))
                Text((isCover ? "封面" : "第 \(i + 1) 帧") + " · " + clock(project.times[i]))
                    .font(.caption.weight(.semibold)).monospacedDigit()
            }
            .padding(8)
            .glassPanel(cornerRadius: 12)
            .fixedSize()
            .modifier(Above(x: x(project.times[i]), boxWidth: w + 16, width: width))
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// The planned frame whose mark is nearest to `px`, if the pointer is near the marks at all.
    private func nearestTick(to px: CGFloat, x: (Double) -> CGFloat) -> Int? {
        guard let (i, d) = project.times.enumerated().map({ ($0.offset, abs(x($0.element) - px)) }).min(by: { $0.1 < $1.1 }),
              d < 24 else { return nil }
        return i
    }

    // MARK: dragging

    /// Neither drag switches views (11-12: dragging the cover in the lock-screen view jumped to the video and back):
    /// in the lock-screen view the picked cover shows on the lock screen, in the video view the video follows.
    private func begin(_ what: Drag) {
        project.endPreview()
        dragging = what
        coverAtBegin = project.clip.cover
        spanAtBegin = project.span
        fromLock = project.viewMode == .lockScreen
        project.pause()
        project.beginEdit()
    }

    /// Restarts the wait for a hold; once the pointer has rested long enough, fine scrubbing starts where it is.
    private func holdStill(at px: CGFloat) {
        holdTimer?.cancel()
        holdX = px
        holdTimer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, dragging == .cover, fine == nil else { return }
            // the seconds around the cover, `pointsPerFrame` per frame, placed so the cover stays under the pointer
            let kept = project.trim, w = max(1, coverRowWidth)
            let fps = max(1, project.source?.frameRate ?? 30)
            let span = min(kept.upperBound - kept.lowerBound, Double(w / pointsPerFrame) / fps)
            let lo = min(max(kept.lowerBound, project.clip.cover - Double(min(max(0, lastX / w), 1)) * span), kept.upperBound - span)
            let window = lo...(lo + span)
            withAnimation(.spring(duration: 0.35)) { fine = window }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func end(_ undoName: String) {
        holdTimer?.cancel()
        holdTimer = nil
        withAnimation(.spring(duration: 0.35)) { fine = nil }
        fineStrip = nil
        // the cover's picture stays until the new plan shows it; the start's goes, back to the cover
        if fromLock { project.endScrub(keepPicture: dragging == .cover && project.clip.cover != coverAtBegin) }
        project.endEdit(undoName)
        // planned while the start rested: play it now (otherwise it plays when its plan comes in)
        if fromLock, dragging == .start, project.planIsCurrent { project.wakeCount += 1 }
        dragging = nil
        withAnimation(.spring(duration: 0.35)) { frozenWindow = nil; startZoomed = false }
    }

    /// VoiceOver: one source frame per step.
    private func nudge(start: Bool, _ direction: AccessibilityAdjustmentDirection) {
        let d = (direction == .increment ? 1.0 : -1.0) / max(1, project.source?.frameRate ?? 30)
        project.beginEdit()
        if start {
            project.moveStart(to: project.clip.start + d)
        } else {
            project.moveCover(to: project.clip.cover + d)
        }
        project.endEdit(start ? "调整起点" : "调整封面")
    }

    private func clock(_ t: Double, precise: Bool = false) -> String {
        precise ? String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
                : String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60))
    }
}

/// Empty picture slots with a light sweeping across them, while a strip's pictures are decoded.
struct LoadingStrip: View {
    let slots: Int
    @State private var phase: CGFloat = -0.3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(0..<slots, id: \.self) { _ in Rectangle().fill(.white.opacity(0.07)) }
            }
            .overlay {
                LinearGradient(colors: [.clear, .white.opacity(0.14), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.3)
                    .offset(x: phase * g.size.width)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(reduceMotion ? 0 : 1)
            }
            .clipped()
            .overlay { ProgressView().controlSize(.small) }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1 }
        }
        .accessibilityLabel("正在载入画面")
    }
}

/// The colour bar while it is being worked out: grey, with a light passing along it.
private struct PendingBar: View {
    @State private var phase: CGFloat = -0.3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            Rectangle().fill(.white.opacity(0.14))
                .overlay {
                    LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: max(40, g.size.width * 0.25))
                        .offset(x: phase * g.size.width)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(reduceMotion ? 0 : 1)
                }
                .clipped()
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

/// Places a bubble above the start row, centred on `x` but kept inside the bar.
private struct Above: ViewModifier {
    let x: CGFloat
    let boxWidth: CGFloat
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .alignmentGuide(.bottom) { $0[.bottom] }
            .frame(width: width, alignment: .leading)
            .offset(x: min(max(0, x - boxWidth / 2), max(0, width - boxWidth)))
            .frame(height: 0, alignment: .bottom)
            .offset(y: -10)
    }
}
