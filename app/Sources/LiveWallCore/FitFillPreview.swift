// The App's fit-blur pictures (the lock-screen preview, the picture under a drag, the picker's tile): the export's look
// (FitFill.swift) on a smaller canvas of the same shape. The fill's sizes are shares of the canvas and the art, so the
// small canvas is the export scaled down, up to the 0.5 px below which nothing blurs (a test holds it to a fraction of
// an 8-bit level on smooth pictures).
import CoreGraphics
import Foundation

public extension FitFill {
    /// The export's canvas (`canvasSize`) scaled down until the art is at most `artWidth` wide; never larger than the
    /// export's. `picture` is the kept part of the source in source pixels, as for `canvasSize`.
    func previewCanvas(aspect: Double, picture: CGSize, artWidth: Int) -> PixelSize {
        let full = canvasSize(aspect: aspect, picture: picture)
        let art = artRect(canvas: full, pictureAspect: Double(picture.width / picture.height))
        let s = min(1, Double(artWidth) / Double(art.width))
        return .init(width: max(16, Int((Double(full.width) * s).rounded())), height: max(16, Int((Double(full.height) * s).rounded())))
    }
}

/// Renderers for previews, kept per canvas and picture shape: building one (the clear zone's distance field, the layer
/// weights) is the costly part, so a drag or a new plan only blurs and composes. Safe to use from any thread.
public final class FitFillPreview: @unchecked Sendable {
    /// The planner's pictures are this wide (the width its checks measure at): previews show the art at that size.
    public static let artWidth = WindowAnalysis.reversalWidth
    /// Renderers kept: the lock screen's and the picker tile's for a few screens and crops.
    static let kept = 6

    public let fill: FitFill
    private let lock = NSLock()
    private var renderers: [(key: Key, renderer: FitFillRenderer)] = []
    private var built = 0

    private struct Key: Equatable {
        var canvas: FitFill.PixelSize
        var picture: CGSize
    }

    public init(fill: FitFill = FitFill()) { self.fill = fill }

    /// How many renderers have been built so far.
    public var builds: Int { lock.withLock { built } }

    /// The renderer for a picture of `picture` (the kept part, source pixels) on a screen of `aspect`, its art at most
    /// `artWidth` wide. Render frames of any size with `render(_:crop:)`, `crop` being the kept part in that frame.
    public func renderer(aspect: Double, picture: CGSize, artWidth: Int = FitFillPreview.artWidth) throws -> FitFillRenderer {
        let key = Key(canvas: fill.previewCanvas(aspect: aspect, picture: picture, artWidth: artWidth), picture: picture)
        if let hit = lock.withLock({ renderers.last { $0.key == key }?.renderer }) { return hit }
        let made = try FitFillRenderer(fill: fill, crop: CGRect(origin: .zero, size: picture), canvas: key.canvas)
        lock.withLock {
            built += 1
            renderers.removeAll { $0.key == key }
            renderers.append((key, made))
            if renderers.count > FitFillPreview.kept { renderers.removeFirst() }
        }
        return made
    }
}
