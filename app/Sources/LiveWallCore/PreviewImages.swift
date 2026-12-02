// Pictures the apps show before anything is exported: the wallpaper's frames as they will play, and a filmstrip.
import AVFoundation
import CoreGraphics
import Foundation

public enum PreviewImages {
    /// The pictures as they will play: cropped like the wallpaper and mixed toward the cover like the export.
    /// With `fill` (fit with a blurred fill, `FitFillPreview`) each is that renderer's canvas around `plan.cropRect`.
    /// Pixel loops: call it off the main thread.
    public static func wallpaper(_ decoded: [RGB16Image], plan: ReframePlan, blend: [Double],
                                 fill: FitFillRenderer? = nil) throws -> [CGImage] {
        var previews = try decoded.map {
            try fill?.render($0, crop: plan.cropRect)
                ?? $0.resized(width: plan.coverSize.width, height: plan.coverSize.height, crop: plan.cropRect)
        }
        try TailBlend.apply(&previews, alphas: blend)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        return previews.compactMap { $0.makeCGImage(colorSpace: space) }
    }

    /// `count` small frames spread evenly over `start ... end` (each from the middle of its slot), turned `turns`
    /// quarter turns clockwise beyond the track's own rotation (`FrameSource.turns`).
    public static func filmstrip(of asset: AVAsset, from start: Double = 0, to end: Double, count: Int = 24,
                                 turns: Int = 0) async -> [CGImage] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        let slack = CMTime(seconds: min(0.5, (end - start) / Double(count) / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = slack
        generator.requestedTimeToleranceAfter = slack
        var images: [CGImage] = []
        for i in 0..<count {
            if Task.isCancelled { return [] }
            let t = start + (end - start) * (Double(i) + 0.5) / Double(count)
            if let image = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                images.append(turned(image, quarterTurns: turns) ?? image)
            }
        }
        return images
    }

    /// `image` turned `quarterTurns` clockwise (nil: drawing failed).
    public static func turned(_ image: CGImage, quarterTurns: Int) -> CGImage? {
        let q = ((quarterTurns % 4) + 4) % 4
        guard q != 0 else { return image }
        let w = image.width, h = image.height
        let (ow, oh) = q % 2 == 1 ? (h, w) : (w, h)
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // CoreGraphics' y points up: a clockwise turn on screen is a negative angle here
        ctx.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
        ctx.rotate(by: -CGFloat(q) * .pi / 2)
        ctx.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
    }
}
