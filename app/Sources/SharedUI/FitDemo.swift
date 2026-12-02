import CoreGraphics
import LiveWallCore
import SwiftUI

/// One tile's picture: a screen outline and the result in it. Pointing at it (or choosing it) plays once how it gets
/// there, from the other choice's picture: 完整 starts from the filled picture spilling past the screen and squeezes
/// it in; 铺满 starts from the whole picture inside the screen (bars around it) and enlarges it until it fills.
/// Shared by the Mac app's picker and the iOS app's (on the Duo's inner screen held sideways).
public struct FitDemo: View {
    let mode: ReframeMode
    let image: CGImage?
    let sourceAspect: Double
    let screenAspect: Double
    /// Where the crop sits (0...1 each way), as in the real crop.
    let focus: CGPoint
    let selected: Bool
    /// The selection ring.
    let accent: Color
    /// Off while a window is being recorded (the pointer's position must not show).
    let playsOnHover: Bool
    /// Plays once when it appears (a phone has no hover to start it).
    let playsOnAppear: Bool

    public init(mode: ReframeMode, image: CGImage?, sourceAspect: Double, screenAspect: Double,
                focus: CGPoint = CGPoint(x: 0.5, y: 0.5), selected: Bool, accent: Color, playsOnHover: Bool = true,
                playsOnAppear: Bool = false) {
        self.mode = mode
        self.image = image
        self.sourceAspect = sourceAspect
        self.screenAspect = screenAspect
        self.focus = focus
        self.selected = selected
        self.accent = accent
        self.playsOnHover = playsOnHover
        self.playsOnAppear = playsOnAppear
    }

    /// false: the starting picture; true: the result.
    @State private var applied = true
    @State private var run: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public var body: some View {
        GeometryReader { geo in
            let box = geo.size
            // the screen smaller than the tile, so what a crop cuts off shows around it
            let screen = fit(aspect: screenAspect, in: CGSize(width: box.width * 0.74, height: box.height * 0.8))
            let filled = fill(aspect: sourceAspect, around: screen)
            let filledShift = CGSize(width: (0.5 - focus.x) * (filled.width - screen.width),
                                     height: (0.5 - focus.y) * (filled.height - screen.height))
            let start: (size: CGSize, shift: CGSize) = mode == .squeeze ? (filled, filledShift) : (fit(aspect: sourceAspect, in: screen), .zero)
            let end: (size: CGSize, shift: CGSize) = mode == .squeeze ? (screen, .zero) : (filled, filledShift)
            let now = applied ? end : start
            let corner = min(screen.width, screen.height) * 0.12
            let picture = { (opacity: Double) in
                Group {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: now.size.width, height: now.size.height)
                            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                            // a thin edge on the part outside the screen, so its extent reads
                            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .strokeBorder(.white.opacity(opacity < 1 ? 0.35 : 0), lineWidth: 0.5))
                            .opacity(opacity)
                            .offset(now.shift)
                    }
                }
            }
            ZStack {
                // whatever spills past the screen, faint
                picture(0.45)
                ZStack {
                    Color.black
                    picture(1)
                }
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                // the screen's edge; when chosen, the ring outside it takes over
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(selected ? 0 : 0.5), lineWidth: 1)
                    .frame(width: screen.width, height: screen.height)
                // the selection ring, a little outside the screen
                RoundedRectangle(cornerRadius: corner + 4, style: .continuous)
                    .strokeBorder(accent, lineWidth: 2.5)
                    .frame(width: screen.width + 8, height: screen.height + 8)
                    .opacity(selected ? 1 : 0)
            }
            .frame(width: box.width, height: box.height)
            .clipped()
        }
        .onHover { inside in
            guard playsOnHover else { return }
            if inside { play() }
        }
        .onChange(of: selected) { _, now in if now { play() } }
        .onAppear { if playsOnAppear { play() } }
        .onDisappear { run?.cancel() }
        .accessibilityHidden(true)
    }

    /// Hold the starting picture for a moment, then move to the result once.
    private func play() {
        guard !reduceMotion else { return }
        run?.cancel()
        applied = false
        run = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.6)) { applied = true }
        }
    }

    private func fit(aspect: Double, in box: CGSize) -> CGSize {
        let a = CGFloat(aspect)
        return box.width / box.height > a ? CGSize(width: box.height * a, height: box.height)
                                          : CGSize(width: box.width, height: box.width / a)
    }

    private func fill(aspect: Double, around box: CGSize) -> CGSize {
        let a = CGFloat(aspect)
        return box.width / box.height > a ? CGSize(width: box.width, height: box.width / a)
                                          : CGSize(width: box.height * a, height: box.height)
    }
}
