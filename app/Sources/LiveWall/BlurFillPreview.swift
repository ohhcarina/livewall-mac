import CoreImage
import LiveWallCore
import SharedUI
import SwiftUI

/// 模糊补边's pictures outside the plan: the picture under a drag, and the picker's tile.
enum FillScrub {
    /// `image` (upright, origin at 0) as the plan's 模糊补边 canvas: the kept part scaled to the renderer's art by Core
    /// Image (no colour management, like the other scrubbed pictures), the fill added by the same renderer the plan's
    /// pictures use. Off the main thread.
    nonisolated static func picture(_ image: CIImage, area: CGRect, aspect: Double, preview: FitFillPreview, picture: CGSize,
                                    context: CIContext) -> CGImage? {
        guard let renderer = try? preview.renderer(aspect: aspect, picture: picture) else { return nil }
        let h = image.extent.height
        let kept = Reframe.areaRect(area, in: image.extent.size)          // top-left origin; Core Image counts from the bottom
        let aw = renderer.art.width, ah = renderer.art.height
        let art = image
            .cropped(to: CGRect(x: kept.minX, y: h - kept.maxY, width: kept.width, height: kept.height))
            .transformed(by: CGAffineTransform(translationX: -kept.minX, y: -(h - kept.maxY)))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(aw) / kept.width, y: CGFloat(ah) / kept.height))
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let small = context.createCGImage(art, from: CGRect(x: 0, y: 0, width: aw, height: ah), format: .RGBA16, colorSpace: sRGB),
              let frame = try? RGB16Image(cgImage: small),
              let canvas = try? renderer.render(frame, crop: CGRect(x: 0, y: 0, width: aw, height: ah)) else { return nil }
        return canvas.makeCGImage(colorSpace: sRGB)
    }
}

/// The 模糊补边 tile's picture, drawn like `FitDemo`'s (a screen outline, the result in it, a ring when chosen): the
/// cover with the real fill for this screen. Pointing at it (or choosing it) plays once how it gets there: the whole
/// picture on black, then the fill spreading out from the middle to the edges of the screen (user 12-02: 「不要整块淡入，改成
/// 从中间向外扩散」), its front edge soft.
struct BlurFillDemo: View {
    let image: CGImage?
    /// The kept part in source pixels: sets the canvas, as for the export.
    let picture: CGSize
    let screenAspect: Double
    let preview: FitFillPreview
    let selected: Bool
    let accent: Color
    let playsOnHover: Bool

    /// The tile is about 70 points high: this is enough for a sharp picture at 2x.
    private nonisolated static let artWidth = 160

    @State private var rendered: Rendered?
    /// How far the fill has spread: 0 the picture on black, 1 the whole screen filled.
    @State private var spread: CGFloat = 1
    @State private var run: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Rendered {
        var canvas: CGImage
        /// Where the art is on the canvas, as fractions of it.
        var art: CGRect
    }

    private struct Key: Equatable {
        var image: ObjectIdentifier?
        var picture: CGSize
        var aspect: Double
    }

    var body: some View {
        GeometryReader { geo in
            let box = geo.size
            let screen = fit(aspect: screenAspect, in: CGSize(width: box.width * 0.74, height: box.height * 0.8))
            let corner = min(screen.width, screen.height) * 0.12
            ZStack {
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let rendered, let image {
                        Image(decorative: image, scale: 1).resizable()
                            .frame(width: rendered.art.width * screen.width, height: rendered.art.height * screen.height)
                            .offset(x: rendered.art.minX * screen.width, y: rendered.art.minY * screen.height)
                        Image(decorative: rendered.canvas, scale: 1).resizable()
                            .frame(width: screen.width, height: screen.height)
                            .mask { Self.front(spread, art: rendered.art, screen: screen) }
                    }
                }
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(.white.opacity(selected ? 0 : 0.5), lineWidth: 1)
                    .frame(width: screen.width, height: screen.height)
                RoundedRectangle(cornerRadius: corner + 4, style: .continuous)
                    .strokeBorder(accent, lineWidth: 2.5)
                    .frame(width: screen.width + 8, height: screen.height + 8)
                    .opacity(selected ? 1 : 0)
            }
            .frame(width: box.width, height: box.height)
            .clipped()
        }
        .task(id: Key(image: image.map(ObjectIdentifier.init), picture: picture, aspect: screenAspect)) {
            guard let image else { rendered = nil; return }
            let (preview, picture, aspect) = (preview, picture, screenAspect)
            rendered = await Task.detached(priority: .userInitiated) {
                Self.render(image, preview: preview, picture: picture, aspect: aspect)
            }.value
        }
        .onHover { inside in
            guard playsOnHover else { return }
            if inside { play() }
        }
        .onChange(of: selected) { _, now in if now { play() } }
        .onDisappear { run?.cancel() }
        .accessibilityHidden(true)
    }

    private nonisolated static func render(_ image: CGImage, preview: FitFillPreview, picture: CGSize, aspect: Double) -> Rendered? {
        guard picture.width > 0, picture.height > 0,
              let renderer = try? preview.renderer(aspect: aspect, picture: picture, artWidth: artWidth),
              let frame = try? RGB16Image(cgImage: image),
              let canvas = try? renderer.render(frame, crop: CGRect(x: 0, y: 0, width: frame.width, height: frame.height)),
              let cg = canvas.makeCGImage(colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!) else { return nil }
        let a = renderer.art, w = Double(renderer.canvas.width), h = Double(renderer.canvas.height)
        return Rendered(canvas: cg, art: CGRect(x: Double(a.x) / w, y: Double(a.y) / h, width: Double(a.width) / w, height: Double(a.height) / h))
    }

    /// Where the fill has reached at `spread`: a soft-edged shape that starts just inside the picture and grows to more
    /// than the screen, its corners rounding off as it goes so that at the end nothing of the fill is cut. Each edge
    /// travels from the picture's to the screen's, so a fill that lies above and below grows up and down, one at the
    /// sides left and right.
    private static func front(_ spread: CGFloat, art: CGRect, screen: CGSize) -> some View {
        let feather = max(2, min(screen.width, screen.height) * 0.06)
        let from = CGRect(x: art.minX * screen.width, y: art.minY * screen.height,
                          width: art.width * screen.width, height: art.height * screen.height).insetBy(dx: feather, dy: feather)
        let to = CGRect(origin: .zero, size: screen).insetBy(dx: -2 * feather, dy: -2 * feather)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * spread }
        let rect = CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                          width: mix(from.width, to.width), height: mix(from.height, to.height))
        return RoundedRectangle(cornerRadius: (1 - spread) * min(rect.width, rect.height) / 2, style: .continuous)
            .frame(width: rect.width, height: rect.height)
            .blur(radius: feather)
            .position(x: rect.midX, y: rect.midY)
            .frame(width: screen.width, height: screen.height)
    }

    /// Hold the picture on black for a moment, then let the fill spread out once.
    private func play() {
        guard !reduceMotion else { return }
        run?.cancel()
        spread = 0
        run = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.7)) { spread = 1 }
        }
    }

    private func fit(aspect: Double, in box: CGSize) -> CGSize {
        let a = CGFloat(aspect)
        return box.width / box.height > a ? CGSize(width: box.height * a, height: box.height)
                                          : CGSize(width: box.width, height: box.width / a)
    }
}
