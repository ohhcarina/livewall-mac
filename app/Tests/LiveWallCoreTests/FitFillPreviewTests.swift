import CoreGraphics
import XCTest
@testable import LiveWallCore

/// The App's fit-blur previews: the export's look on a smaller canvas of the same shape.
final class FitFillPreviewTests: XCTestCase {
    private func plain() -> FitFill { var f = FitFill(); f.dither = 0; return f }

    /// Low frequencies only, so blurring it commutes with scaling it.
    private func smooth(width: Int, height: Int) -> RGB16Image {
        var img = RGB16Image(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                let c = [0.5 + 0.4 * cos(3 * u + v), 0.5 + 0.4 * sin(2.5 * v - 1.5 * u), 0.5 + 0.4 * cos(2 * u * v + 1)]
                for k in 0..<3 { img.pixels[(y * width + x) * 4 + k] = UInt16(c[k] * 65535) }
            }
        }
        return img
    }

    private func noise(width: Int, height: Int, seed: UInt64 = 7) -> RGB16Image {
        var rng = seed
        var img = RGB16Image(width: width, height: height)
        for i in 0..<(width * height) {
            for c in 0..<3 {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                img.pixels[i * 4 + c] = UInt16(truncatingIfNeeded: rng >> 48)
            }
        }
        return img
    }

    // MARK: the canvas

    /// The export's canvas scaled down until the art is no wider than the planner's pictures: the same shape, and the
    /// art shown at about the resolution it was decoded at.
    func testPreviewCanvasIsTheExportsShapeWithTheArtAtMostTheGivenWidth() {
        let fill = FitFill()
        let cases: [(aspect: Double, picture: CGSize, export: FitFill.PixelSize)] = [
            (ScreenShape.duoInner, CGSize(width: 1080, height: 1080), .init(width: 3222, height: 2266)),
            (ScreenShape.faceIDiPhone, CGSize(width: 1920, height: 1080), .init(width: 1179, height: 2556)),
            (ScreenShape.homeButtoniPhone, CGSize(width: 1920, height: 1080), .init(width: 750, height: 1334)),
            (ScreenShape.duoInner, CGSize(width: 3840, height: 2160), .init(width: 3222, height: 2266)),
        ]
        for c in cases {
            XCTAssertEqual(fill.canvasSize(aspect: c.aspect, picture: c.picture), c.export)
            let canvas = fill.previewCanvas(aspect: c.aspect, picture: c.picture, artWidth: 544)
            let shape = Double(canvas.width) / Double(canvas.height), exportShape = Double(c.export.width) / Double(c.export.height)
            XCTAssertEqual(shape, exportShape, accuracy: 0.004, "\(c.aspect) \(c.picture)")
            let art = fill.artRect(canvas: canvas, pictureAspect: Double(c.picture.width / c.picture.height))
            XCTAssertLessThanOrEqual(art.width, 544)
            XCTAssertGreaterThanOrEqual(art.width, 542, "\(c.aspect) \(c.picture)")
        }
        // the straight iPhone: as wide as the art
        XCTAssertEqual(fill.previewCanvas(aspect: ScreenShape.faceIDiPhone, picture: CGSize(width: 1920, height: 1080), artWidth: 544),
                       .init(width: 544, height: 1179))
        // never larger than the export: a small picture on a canvas of its own size stays as it is
        XCTAssertEqual(fill.previewCanvas(aspect: 1, picture: CGSize(width: 300, height: 200), artWidth: 544), .init(width: 300, height: 300))
    }

    // MARK: rendering

    /// One renderer serves frames of any size: `crop` says where the art is in each.
    func testRenderingWithAnotherCropMatchesCuttingTheFrameFirst() throws {
        let big = noise(width: 200, height: 160, seed: 3)
        let r = try FitFillRenderer(fill: plain(), crop: CGRect(x: 0, y: 0, width: 100, height: 100), canvas: .init(width: 150, height: 100))
        // the same picture cut out first
        var cut = RGB16Image(width: 100, height: 100)
        for y in 0..<100 { for x in 0..<100 { for k in 0..<4 { cut.pixels[(y * 100 + x) * 4 + k] = big.pixels[((y + 30) * 200 + x + 60) * 4 + k] } } }
        XCTAssertEqual(try r.render(big, crop: CGRect(x: 60, y: 30, width: 100, height: 100)).pixels, try r.render(cut).pixels)
        // the renderer's own crop by default
        XCTAssertEqual(try r.render(cut, crop: CGRect(x: 0, y: 0, width: 100, height: 100)).pixels, try r.render(cut).pixels)
    }

    /// The preview is the export made small: on a smooth picture, the reduced canvas and the export's canvas scaled down
    /// to it differ by a fraction of a level (8 bits), on both orientations. (Sizes where the art lands on whole pixels
    /// on both canvases: otherwise the preview's art sits up to half a pixel off, which on this picture alone is a level.)
    func testPreviewLooksLikeTheExportScaledDown() throws {
        for (aspect, picture) in [(1.5, CGSize(width: 400, height: 400)), (0.5, CGSize(width: 400, height: 320))] {
            let src = smooth(width: Int(picture.width), height: Int(picture.height))
            let crop = CGRect(origin: .zero, size: picture)
            let export = try FitFillRenderer(fill: plain(), crop: crop, canvas: plain().canvasSize(aspect: aspect, picture: picture))
            let small = plain().previewCanvas(aspect: aspect, picture: picture, artWidth: 100)
            XCTAssertLessThan(small.width, export.canvas.width / 3)
            let preview = try FitFillPreview(fill: plain()).renderer(aspect: aspect, picture: picture, artWidth: 100)
            XCTAssertEqual(preview.canvas, small)
            let shown = try preview.render(src, crop: crop)
            let expected = try export.render(src).resized(width: small.width, height: small.height)
            XCTAssertLessThan(shown.meanAbsDiff(expected), 0.6, "aspect \(aspect)")             // 0...255 scale
            XCTAssertLessThan(shown.localMaxDiff(expected), 4, "aspect \(aspect)")
        }
    }

    /// The geometry is built once per canvas and picture shape, and the last few are kept (switching screens back).
    func testPreviewBuildsTheGeometryOncePerShape() throws {
        let preview = FitFillPreview()
        let square = CGSize(width: 1080, height: 1080)
        let a = try preview.renderer(aspect: ScreenShape.duoInner, picture: square, artWidth: 200)
        _ = try preview.renderer(aspect: ScreenShape.duoInner, picture: square, artWidth: 200)
        XCTAssertEqual(preview.builds, 1)
        _ = try preview.renderer(aspect: ScreenShape.faceIDiPhone, picture: square, artWidth: 200)
        XCTAssertEqual(preview.builds, 2)
        let again = try preview.renderer(aspect: ScreenShape.duoInner, picture: square, artWidth: 200)
        XCTAssertEqual(preview.builds, 2)
        XCTAssertEqual(again.canvas, a.canvas)
        XCTAssertEqual(again.art, a.art)
        // another kept area is another picture shape
        _ = try preview.renderer(aspect: ScreenShape.duoInner, picture: CGSize(width: 1080, height: 700), artWidth: 200)
        XCTAssertEqual(preview.builds, 3)
    }

    /// The planned pictures with the fill: the whole canvas, mixed toward the cover like the export (which mixes the
    /// canvas frames, fill included).
    func testWallpaperPicturesWithTheFillAreTheCanvasMixedTowardTheCover() throws {
        let frames = (0..<3).map { noise(width: 120, height: 90, seed: UInt64($0 + 1)) }
        let plan = Reframe.plan(sourceSize: CGSize(width: 120, height: 90), aspect: 1.5, mode: .squeeze,
                                area: CGRect(x: 0.25, y: 0, width: 0.75, height: 1))
        XCTAssertEqual(plan.cropRect, CGRect(x: 30, y: 0, width: 90, height: 90))
        let r = try FitFillPreview(fill: plain()).renderer(aspect: 1.5, picture: CGSize(width: 900, height: 900), artWidth: 60)
        let blend = [0, 0.5, 0.0]
        let images = try PreviewImages.wallpaper(frames, plan: plan, blend: blend, fill: r)
        XCTAssertEqual(images.count, 3)
        for image in images {
            XCTAssertEqual(image.width, r.canvas.width)
            XCTAssertEqual(image.height, r.canvas.height)
        }
        var canvases = try frames.map { try r.render($0, crop: plan.cropRect) }
        try TailBlend.apply(&canvases, alphas: blend)
        for (image, canvas) in zip(images, canvases) {
            XCTAssertEqual(try RGB16Image(cgImage: image).pixels, canvas.pixels)
        }
        // without the fill: as before
        XCTAssertEqual(try PreviewImages.wallpaper(frames, plan: plan, blend: blend, fill: nil).first?.width, plan.coverSize.width)
    }

    /// A picture the App already has (a filmstrip still, a scrubbed frame) read back without colour management.
    func testImageReadsBackTheSameNumbers() throws {
        let img = noise(width: 31, height: 17, seed: 9)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let back = try RGB16Image(cgImage: img.makeCGImage(colorSpace: space)!)
        XCTAssertEqual(back.width, 31)
        XCTAssertEqual(back.height, 17)
        for i in 0..<(31 * 17) { for k in 0..<3 { XCTAssertEqual(back.pixels[i * 4 + k], img.pixels[i * 4 + k]) } }
        // 8 bits: v -> v * 257, whatever space the picture is tagged with
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let ctx = CGContext(data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(colorSpace: p3, components: [200.0 / 255, 10.0 / 255, 99.0 / 255, 1])!)
        ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        let eight = try RGB16Image(cgImage: ctx.makeImage()!)
        XCTAssertEqual(Array(eight.pixels[0..<3]), [200 * 257, 10 * 257, 99 * 257])
    }
}
