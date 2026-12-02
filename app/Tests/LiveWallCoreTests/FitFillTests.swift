import CoreGraphics
import XCTest
@testable import LiveWallCore

final class FitFillTests: XCTestCase {
    /// The defaults without the dither: the tests that compare pixels with exact expectations look at the blur alone.
    private func plain() -> FitFill { var f = FitFill(); f.dither = 0; return f }

    private let duo = FitFill.PixelSize(width: 3222, height: 2266)
    private let tall = 2048.0 / 2732.0                       // a 3:4 picture as it comes

    // MARK: geometry

    /// The two settled layouts (11-23), at the rectangles a reference renderer printed for them.
    func testSettledLayoutsLandWhereTheReferencePutThem() {
        XCTAssertEqual(FitFill().artRect(canvas: duo, pictureAspect: 1), .init(x: 478, y: 0, width: 2266, height: 2266))
        var phone = FitFill()
        phone.vertical = 0.75
        XCTAssertEqual(phone.artRect(canvas: .init(width: 1180, height: 2558), pictureAspect: tall),
                       .init(x: 0, y: 738, width: 1180, height: 1574))
        // the default vertical is centred on both orientations (the straight iPhone's was 0.75 until 11-25)
        XCTAssertEqual(FitFill().artRect(canvas: .init(width: 1180, height: 2558), pictureAspect: tall).y, 492)
        XCTAssertEqual(FitFill.defaultVertical(aspect: 0.46), 0.5)
    }

    func testScaleVerticalAndTopCutOnTheDuo() {
        var f = FitFill()
        f.scale = 0.8
        f.vertical = 1                                       // flush bottom
        let a = f.artRect(canvas: duo, pictureAspect: 1)
        XCTAssertEqual(a.maxY, 2266)
        XCTAssertEqual(a.height, Int((2266 * 0.8).rounded()))
        XCTAssertEqual(Double(a.x + a.maxX) / 2, 1611, accuracy: 1)        // centred
        // the top cut moves the top edge down, the bottom edge stays, the width follows
        f.scale = 1
        f.vertical = 0.5
        f.topCut = 0.1
        let cut = f.artRect(canvas: duo, pictureAspect: 1)
        XCTAssertEqual(cut.y, 227)
        XCTAssertEqual(cut.maxY, 2266)
        XCTAssertEqual(cut.width, cut.height)
        // however far it cuts, the art keeps a fifth of the canvas height
        f.scale = 0.55
        f.topCut = 0.4
        XCTAssertEqual(Double(f.artRect(canvas: duo, pictureAspect: 1).height), 0.2 * 2266, accuracy: 1)
    }

    /// A picture wider than the canvas fills the width instead, with the gaps above and below.
    func testWidePictureFillsTheWidth() {
        let a = FitFill().artRect(canvas: duo, pictureAspect: 16.0 / 9)
        XCTAssertEqual(a.x, 0)
        XCTAssertEqual(a.width, 3222)
        XCTAssertEqual(a.height, Int((3222 * 9.0 / 16).rounded()))
        XCTAssertEqual(a.y, Int(((2266 - 3222 * 9.0 / 16) / 2).rounded()))
    }

    func testCanvasIsThePhonesOwnPixelsOrHoldsThePicture() {
        let pic = CGSize(width: 2160, height: 2160)
        XCTAssertEqual(FitFill.defaultCanvas(aspect: 1.42189, picture: pic), duo)
        XCTAssertEqual(FitFill.defaultCanvas(aspect: 0.461268, picture: pic), .init(width: 1179, height: 2556))
        XCTAssertEqual(FitFill.defaultCanvas(aspect: 1.5, picture: CGSize(width: 240, height: 240)), .init(width: 360, height: 240))
        XCTAssertEqual(FitFill.defaultCanvas(aspect: 0.5, picture: CGSize(width: 300, height: 200)), .init(width: 300, height: 600))
    }

    func testPlanUsesTheCanvasForTheCoverAndTheUsualVideoCaps() {
        var recipe = WallpaperRecipe(sourceTimes: [], aspect: ScreenShape.duoInner)
        let size = CGSize(width: 2160, height: 2160)
        XCTAssertEqual(recipe.reframePlan(sourceSize: size), Reframe.plan(sourceSize: size, aspect: ScreenShape.duoInner, mode: .squeeze))
        recipe.fitFill = FitFill()
        let duoPlan = recipe.reframePlan(sourceSize: size)
        XCTAssertEqual(duoPlan.cropRect, CGRect(origin: .zero, size: size))
        XCTAssertTrue(duoPlan.coverSize == (3222, 2266))
        XCTAssertTrue(duoPlan.videoSize == (2176, 1530))
        recipe.aspect = ScreenShape.faceIDiPhone
        let phonePlan = recipe.reframePlan(sourceSize: CGSize(width: 2048, height: 2732))
        XCTAssertTrue(phonePlan.coverSize == (1179, 2556))
        XCTAssertTrue(phonePlan.videoSize == (886, 1920))
    }

    // MARK: the parameter string

    func testParameterStringTakesOnlyTheLayoutAndA1Keys() throws {
        // the M1 keys (rg sg tn lv ms md), the system dimming (ad) and other keys are not for the engine
        let hash = "#v=4&a=X&dev=duo&sd=square&sp=tall&fill=blur&sch=A1&rg=30&sg=5&tn=20&lv=1&ms=7&md=100&ad=1&sc=90&vd=40&td=5&vp=67"
            + "&ak=70&an=2&af=1.2&ac=0.5&ap=1.1&am=0.2&ae=c&av=1&clock=0"
        var duoFill = FitFill()
        let used = try duoFill.apply(parameters: hash, portrait: false)
        XCTAssertEqual(Set(used), ["sc", "vd", "td", "ak", "an", "af", "ac", "ap", "am", "ae", "av"])
        XCTAssertEqual(duoFill.scale, 0.9, accuracy: 1e-9)
        XCTAssertEqual(duoFill.vertical ?? -1, 0.4, accuracy: 1e-9)
        XCTAssertEqual(duoFill.topCut, 0.05, accuracy: 1e-9)
        XCTAssertEqual(duoFill.clearShare, 0.70, accuracy: 1e-9)
        XCTAssertEqual(duoFill.clearExponent, 2, accuracy: 1e-9)
        XCTAssertEqual(duoFill.openFactor, 1.2, accuracy: 1e-9)
        XCTAssertEqual(duoFill.sigmaGain, 0.5, accuracy: 1e-9)
        XCTAssertEqual(duoFill.sigmaPower, 1.1, accuracy: 1e-9)
        XCTAssertEqual(duoFill.sigmaCap, 0.2, accuracy: 1e-9)
        XCTAssertEqual(duoFill.extend, .clamp)
        XCTAssertTrue(duoFill.keepInner)
        // nothing but those keys changed: the same string without them leaves the defaults
        var plain = FitFill()
        XCTAssertEqual(try plain.apply(parameters: "#rg=30&sg=5&tn=20&ms=7&md=100&lv=1&ad=1", portrait: false), [])
        XCTAssertEqual(plain, FitFill())

        // a portrait canvas follows the page's straight-iPhone rule: vp only (and the extension); no A1 keys
        var phoneFill = FitFill()
        XCTAssertEqual(Set(try phoneFill.apply(parameters: hash, portrait: true)), ["vp", "ae"])
        XCTAssertEqual(phoneFill.vertical ?? -1, 0.67, accuracy: 1e-9)
        XCTAssertEqual(phoneFill.scale, 1)
        XCTAssertEqual(phoneFill.topCut, 0)
        XCTAssertEqual(phoneFill.clearShare, FitFill().clearShare)
        XCTAssertEqual(phoneFill.extend, .clamp)
    }

    func testParametersAreClampedToTheSlidersAndTheDefaultsAreTheStudys() throws {
        let d = FitFill()
        XCTAssertEqual([d.clearShare, d.clearExponent, d.openFactor, d.sigmaGain, d.sigmaPower, d.sigmaCap], [0.8, 1.7, 1.42, 0.58, 1.31, 0.14])
        XCTAssertEqual(d.extend, .mirror)
        XCTAssertFalse(d.keepInner)
        var f = FitFill()
        _ = try f.apply(parameters: "sc=10&ak=10&an=9&ac=5&ap=0.1&am=0.9&af=3", portrait: false)
        XCTAssertEqual(f.scale, 0.55, accuracy: 1e-9)
        XCTAssertEqual(f.clearShare, 0.40, accuracy: 1e-9)
        XCTAssertEqual(f.clearExponent, 6, accuracy: 1e-9)
        XCTAssertEqual(f.sigmaGain, 2, accuracy: 1e-9)
        XCTAssertEqual(f.sigmaPower, 0.8, accuracy: 1e-9)
        XCTAssertEqual(f.sigmaCap, 0.4, accuracy: 1e-9)
        XCTAssertEqual(f.openFactor, 2.5, accuracy: 1e-9)
        _ = try f.apply(parameters: "af=0.5", portrait: false)
        XCTAssertEqual(f.openFactor, 1, accuracy: 1e-9)                  // a factor under 1 would cut the zone inside the art
        _ = try f.apply(parameters: "af=0", portrait: false)
        XCTAssertEqual(f.openFactor, 0)                                  // 0 = no limit
        f.extend = .clamp
        f.keepInner = true
        _ = try f.apply(parameters: "ae=x", portrait: false)
        XCTAssertEqual(f.extend, .clamp)                                 // anything but m / c leaves the value as it is
        XCTAssertTrue(f.keepInner)
        _ = try f.apply(parameters: "ae=m&av=0", portrait: false)
        XCTAssertEqual(f.extend, .mirror)
        XCTAssertFalse(f.keepInner)
        XCTAssertThrowsError(try f.apply(parameters: "ak=abc", portrait: false))
    }

    // MARK: the extension

    func testFoldIndexMirrorsAndClamps() {
        // art spans canvas pixels 10..<20
        XCTAssertEqual((0..<12).map { FitFillRenderer.foldIndex(6 + 3 * $0, lo: 10, length: 10, clamp: false) },
                       [3, 0, 2, 5, 8, 8, 5, 2, 0, 3, 6, 9])
        XCTAssertEqual(FitFillRenderer.foldIndex(9, lo: 10, length: 10, clamp: false), 0)     // just before: the first pixel again
        XCTAssertEqual(FitFillRenderer.foldIndex(8, lo: 10, length: 10, clamp: false), 1)
        XCTAssertEqual(FitFillRenderer.foldIndex(20, lo: 10, length: 10, clamp: false), 9)
        XCTAssertEqual(FitFillRenderer.foldIndex(21, lo: 10, length: 10, clamp: false), 8)
        XCTAssertEqual(FitFillRenderer.foldIndex(30, lo: 10, length: 10, clamp: false), 0)    // and back again, periodically
        XCTAssertEqual(FitFillRenderer.foldIndex(-25, lo: 10, length: 10, clamp: false), 5)
        XCTAssertEqual(FitFillRenderer.foldIndex(3, lo: 10, length: 10, clamp: true), 0)
        XCTAssertEqual(FitFillRenderer.foldIndex(99, lo: 10, length: 10, clamp: true), 9)
        // the real-coordinate version used at 1/4 size agrees at full size
        for c in -30..<60 {
            XCTAssertEqual(FitFillRenderer.foldIndex(Double(c) + 0.5, lo: 10, length: 10, samples: 10, clamp: false),
                           FitFillRenderer.foldIndex(c, lo: 10, length: 10, clamp: false), "\(c)")
            XCTAssertEqual(FitFillRenderer.foldIndex(Double(c) + 0.5, lo: 10, length: 10, samples: 10, clamp: true),
                           FitFillRenderer.foldIndex(c, lo: 10, length: 10, clamp: true), "\(c)")
        }
        // 5 samples for 10 canvas pixels: two pixels per sample
        XCTAssertEqual((10..<20).map { FitFillRenderer.foldIndex(Double($0) + 0.5, lo: 10, length: 10, samples: 5, clamp: false) },
                       [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
    }

    // MARK: blur helpers

    func testMirrorGaussianMatchesAStraightConvolution() {
        let w = 37, h = 29
        var rng: UInt64 = 5
        var plane = (0..<(w * h)).map { _ -> Float in rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Float(rng >> 48) }
        for sigma in [0.5, 0.707, 2.83, 5.66] {
            let r = Int(4 * sigma + 0.5)
            var k = (-r...r).map { exp(-0.5 * Double($0 * $0) / (sigma * sigma)) }
            let total = k.reduce(0, +)
            k = k.map { $0 / total }
            var rows = plane
            for y in 0..<h { for x in 0..<w { rows[y * w + x] = Float((-r...r).reduce(0.0) { $0 + k[$1 + r] * Double(plane[y * w + Blur.reflect(x + $1, w)]) }) } }
            var want = rows
            for y in 0..<h { for x in 0..<w { want[y * w + x] = Float((-r...r).reduce(0.0) { $0 + k[$1 + r] * Double(rows[Blur.reflect(y + $1, h) * w + x]) }) } }
            var got = plane
            var scratch = [Float](repeating: 0, count: w * h)
            got.withUnsafeMutableBufferPointer { g in scratch.withUnsafeMutableBufferPointer { s in
                Blur.mirrorGaussian(g.baseAddress!, width: w, height: h, sigma: sigma, scratch: s.baseAddress!)
            } }
            for i in 0..<(w * h) { XCTAssertEqual(got[i], want[i], accuracy: 0.05, "sigma \(sigma) at \(i % w),\(i / w)") }
            plane = got.map { $0 }                                         // chain: the next sigma blurs the result
        }
        XCTAssertEqual(Blur.reflect(-1, 5), 1)
        XCTAssertEqual(Blur.reflect(5, 5), 3)
        XCTAssertEqual(Blur.reflect(9, 5), 1)
        XCTAssertEqual(Blur.reflect(3, 1), 0)
    }

    func testCubicAxisKeepsConstantsAndHitsTheSamplesWhenTheSizesMatch() {
        for (ns, nd) in [(10, 40), (7, 7), (13, 50)] {
            let axis = CubicAxis(source: ns, destination: nd)
            for i in 0..<nd {
                XCTAssertEqual((0..<4).reduce(Float(0)) { $0 + axis.weight[4 * i + $1] }, 1, accuracy: 1e-5)
                XCTAssertTrue((0..<4).allSatisfy { (0..<ns).contains(axis.index[4 * i + $0]) })
            }
        }
        let same = CubicAxis(source: 7, destination: 7)
        for i in 0..<7 {
            let at = (0..<4).first { same.index[4 * i + $0] == i && same.weight[4 * i + $0] > 0.99 }
            XCTAssertNotNil(at, "pixel \(i)")
        }
    }

    func testGaussianKeepsAConstantAndTheMean() {
        let w = 60, h = 40
        let flat = [Float](repeating: 1234, count: 3 * w * h)
        for sigma in [0.2, 1.5, 3.5, 12] {
            let out = Blur.gaussian(flat, width: w, height: h, sigma: sigma)
            XCTAssertEqual(out.min()!, 1234, accuracy: 0.05)
            XCTAssertEqual(out.max()!, 1234, accuracy: 0.05)
        }
        var spot = [Float](repeating: 0, count: 3 * w * h)
        spot[20 * w + 30] = 1000
        let out = Blur.gaussian(spot, width: w, height: h, sigma: 2)
        XCTAssertEqual(out[0..<(w * h)].reduce(0, +), 1000, accuracy: 0.5)
        XCTAssertLessThan(out[20 * w + 30], 100)
    }

    // MARK: rendering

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

    /// A smooth picture (low frequencies only), so that blurring it is nearly the same at any scale.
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

    /// Not one pixel of the clear zone is touched: it is the scaled source, exactly.
    func testClearZoneIsTheScaledSourceExactly() throws {
        let src = noise(width: 120, height: 120)
        var f = FitFill()
        f.scale = 0.8
        let r = try FitFillRenderer(fill: f, crop: CGRect(x: 0, y: 0, width: 120, height: 120), canvas: .init(width: 300, height: 200))
        let out = try r.render(src)
        XCTAssertEqual(out.width, 300)
        XCTAssertEqual(out.height, 200)
        let a = r.art
        let scaled = try src.resized(width: a.width, height: a.height)
        var clear = 0, blurred = 0
        for y in 0..<out.height {
            for x in 0..<out.width {
                let o = (y * out.width + x) * 4
                if r.level[y * out.width + x] == BlurLevels.clear {
                    clear += 1
                    XCTAssertTrue(x >= a.x && x < a.maxX && y >= a.y && y < a.maxY, "(\(x), \(y)) is clear but outside the art")
                    let s = ((y - a.y) * a.width + x - a.x) * 4
                    XCTAssertEqual(Array(out.pixels[o..<o + 4]), Array(scaled.pixels[s..<s + 4]), "(\(x), \(y))")
                } else {
                    blurred += 1
                }
            }
        }
        XCTAssertGreaterThan(clear, 5000)
        XCTAssertGreaterThan(blurred, 5000)
    }

    /// The dither touches only the blurred pixels, by at most one level of 8 bits, and is the same in every frame.
    func testDitherLeavesTheClearZoneAloneAndStaysWithinOneLevel() throws {
        let canvas = FitFill.PixelSize(width: 256, height: 180), crop = CGRect(x: 0, y: 0, width: 90, height: 90)
        let src = noise(width: 90, height: 90, seed: 5)
        let off = try FitFillRenderer(fill: plain(), crop: crop, canvas: canvas)
        var on = plain(); on.dither = 1
        let dithered = try FitFillRenderer(fill: on, crop: crop, canvas: canvas)
        let a = try off.render(src), b = try dithered.render(src), c = try dithered.render(src)
        XCTAssertEqual(b.pixels, c.pixels)                                       // static: the same every time
        var changed = 0
        for p in 0..<(canvas.width * canvas.height) {
            for k in 0..<3 {
                let d = abs(Int(a.pixels[p * 4 + k]) - Int(b.pixels[p * 4 + k]))
                if dithered.level[p] == BlurLevels.clear { XCTAssertEqual(d, 0) } else {
                    XCTAssertLessThanOrEqual(d, 258)
                    if d > 0 { changed += 1 }
                }
            }
        }
        XCTAssertGreaterThan(changed, 1000)
    }

    /// A flat picture gives a flat canvas whatever the blur: the weights of the layers and of the full-resolution and
    /// quarter-size parts add up to 1 at every pixel.
    func testFlatPictureGivesAFlatCanvasOnBothOrientations() throws {
        var src = RGB16Image(width: 90, height: 120)
        for i in 0..<(90 * 120) { src.pixels[i * 4] = 40000; src.pixels[i * 4 + 1] = 20000; src.pixels[i * 4 + 2] = 10000 }
        for (canvas, crop) in [(FitFill.PixelSize(width: 256, height: 180), CGRect(x: 0, y: 0, width: 90, height: 90)),     // landscape
                               (FitFill.PixelSize(width: 120, height: 260), CGRect(x: 0, y: 0, width: 90, height: 120))]  { // portrait
            let r = try FitFillRenderer(fill: plain(), crop: crop, canvas: canvas)
            let out = try r.render(src)
            var worst = 0
            for i in 0..<(canvas.width * canvas.height) {
                worst = max(worst, abs(Int(out.pixels[i * 4]) - 40000), abs(Int(out.pixels[i * 4 + 1]) - 20000),
                            abs(Int(out.pixels[i * 4 + 2]) - 10000))
            }
            XCTAssertLessThanOrEqual(worst, 2, "\(canvas.width)x\(canvas.height)")
        }
    }

    func testRenderingTwiceGivesTheSameBytes() throws {
        let src = noise(width: 100, height: 100, seed: 3)
        let r = try FitFillRenderer(fill: FitFill(), crop: CGRect(x: 0, y: 0, width: 100, height: 100), canvas: .init(width: 256, height: 180))
        let a = try r.render(src), b = try r.render(src)
        XCTAssertEqual(a.pixels, b.pixels)
        // a fresh renderer for the same canvas gives the same too
        let c = try FitFillRenderer(fill: FitFill(), crop: CGRect(x: 0, y: 0, width: 100, height: 100), canvas: .init(width: 256, height: 180))
        XCTAssertEqual(try c.render(src).pixels, a.pixels)
    }

    /// Against a straightforward variable-radius Gaussian blur of the mirrored picture at sampled pixels: the layer
    /// stack (mixing two layers, the big ones at 1/4 size) stays close to it on a smooth picture.
    func testBlurIsCloseToAPixelByPixelGaussianOnASmoothPicture() throws {
        let canvas = FitFill.PixelSize(width: 160, height: 100)
        let src = smooth(width: 100, height: 100)
        let fill = plain()
        let r = try FitFillRenderer(fill: fill, crop: CGRect(x: 0, y: 0, width: 100, height: 100), canvas: canvas)
        let out = try r.render(src)
        let a = r.art
        let sigma = try fill.landscapeSigma(canvas: canvas, art: a)
        XCTAssertEqual(sigma.max()!, 14)
        // E around the canvas, once with the canvas reflected at its edges (what the full-resolution layers see) and once
        // with its edge pixels repeated (what the quarter-size ones see)
        let pad = 60, tw = canvas.width + 2 * pad
        func table(_ edge: (Int, Int) -> Int) -> [Double] {
            var t = [Double](repeating: 0, count: 3 * tw * (canvas.height + 2 * pad))
            for y in -pad..<(canvas.height + pad) {
                for x in -pad..<(canvas.width + pad) {
                    let ax = FitFillRenderer.foldIndex(edge(x, canvas.width), lo: a.x, length: a.width, clamp: false)
                    let ay = FitFillRenderer.foldIndex(edge(y, canvas.height), lo: a.y, length: a.height, clamp: false)
                    for c in 0..<3 { t[((y + pad) * tw + x + pad) * 3 + c] = Double(src.pixels[(ay * a.width + ax) * 4 + c]) }
                }
            }
            return t
        }
        let reflected = table { Blur.reflect($0, $1) }, repeated = table { min($1 - 1, max(0, $0)) }
        var total = 0.0, worst = 0.0, count = 0.0
        for y in stride(from: 3, to: canvas.height, by: 7) {
            for x in stride(from: 2, to: canvas.width, by: 5) {
                let s = Double(sigma[y * canvas.width + x])
                guard s >= 0.5 else { continue }
                let table = s <= 9.5 ? reflected : repeated
                let rad = Int(4 * s + 0.5)
                var sum = [0.0, 0.0, 0.0], weight = 0.0
                for dy in -rad...rad {
                    for dx in -rad...rad {
                        let w = exp(-0.5 * Double(dx * dx + dy * dy) / (s * s)), o = ((y + dy + pad) * tw + x + dx + pad) * 3
                        for c in 0..<3 { sum[c] += w * table[o + c] }
                        weight += w
                    }
                }
                for c in 0..<3 {
                    let d = abs(Double(out.pixels[(y * canvas.width + x) * 4 + c]) - sum[c] / weight)
                    total += d; worst = max(worst, d); count += 1
                }
            }
        }
        XCTAssertGreaterThan(count, 600)
        // mixing two layers linearly in sigma gives a blur a few percent off a true Gaussian of the pixel's own sigma
        // (the study's rule, kept); a wrong weight or layer would be off by far more than this
        XCTAssertLessThan(total / count, 0.004 * 65535, "mean difference")                   // 0.4 % of full scale
        XCTAssertLessThan(worst, 0.04 * 65535, "largest difference")
    }

    /// The straight iPhone's canvas: the art's sharp rows are untouched, the left and right edges are not blurred,
    /// and the mist above and below changes only slowly.
    func testPortraitKeepsTheArtSharpAndTheMistSmooth() throws {
        let canvas = FitFill.PixelSize(width: 240, height: 520)
        let src = noise(width: 240, height: 320, seed: 11)
        var fill = plain()
        fill.portraitCap = 0.6                                                            // above the recipe's own ceilings
        let r = try FitFillRenderer(fill: fill, crop: CGRect(x: 0, y: 0, width: 240, height: 320), canvas: canvas)
        XCTAssertEqual(r.art, .init(x: 0, y: 100, width: 240, height: 320))              // half of the 200 rows left above
        XCTAssertEqual(r.maxSigma, 0.4296 * 240, accuracy: 0.01)
        XCTAssertEqual(r.layerCount, 17)                                                  // 0.5 * sqrt(2)^16 = 128 is the first >= 103
        // the default ceiling is the Duo's 0.14 of the width
        let capped = try FitFillRenderer(fill: plain(), crop: CGRect(x: 0, y: 0, width: 240, height: 320), canvas: canvas)
        XCTAssertEqual(capped.maxSigma, 0.14 * 240, accuracy: 0.01)
        let out = try r.render(src)
        let scaled = try src.resized(width: r.art.width, height: r.art.height)
        // the middle of the art (sigma under 0.5 there) is the scaled source
        var sharp = 0
        for y in r.art.y..<r.art.maxY where r.level[y * canvas.width] == BlurLevels.clear {
            sharp += 1
            for x in 0..<canvas.width {
                let o = (y * canvas.width + x) * 4, s = ((y - r.art.y) * 240 + x) * 4
                XCTAssertEqual(Array(out.pixels[o..<o + 3]), Array(scaled.pixels[s..<s + 3]))
            }
        }
        XCTAssertGreaterThan(sharp, 100)
        // far above the art (sigma at its cap) neighbouring pixels differ little although the picture is noise
        var step = 0.0, n = 0.0
        for y in 0..<20 { for x in 1..<canvas.width { step += abs(Double(out.pixels[(y * canvas.width + x) * 4]) - Double(out.pixels[(y * canvas.width + x - 1) * 4])); n += 1 } }
        XCTAssertLessThan(step / n, 30)                                                   // noise itself is ~22000 per step
    }

    /// The whole export with the fill: cover = canvas, video = canvas under the caps, measured on the files.
    func testBuilderWritesTheCanvas() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lw-fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let frames = (0..<24).map { noise(width: 120, height: 120, seed: UInt64($0 + 1)) }
        let clip = dir.appendingPathComponent("clip.mov")
        try await HEVCWriter.write(frames: frames, settings: .init(width: 120, height: 120), to: clip)
        let source = try await FrameSource(url: clip)
        var recipe = WallpaperRecipe(sourceTimes: (0..<11).map { (Double($0) + 0.5) / 30 }, aspect: 1.5)
        recipe.fitFill = FitFill()
        let result = try await WallpaperBuilder.build(source: source, recipe: recipe, name: "fit", outputDirectory: dir)
        XCTAssertTrue(result.coverSize == (180, 120))
        XCTAssertTrue(result.videoSize == (180, 120))
        let exported = try await FrameSource(url: result.packageURL.appendingPathComponent("fit.mov"))
        XCTAssertEqual(exported.size, CGSize(width: 180, height: 120))
        let cover = try RGB16Image(contentsOf: result.packageURL.appendingPathComponent("fit.heic"),
                                   assumedColorSpace: CGColorSpace(name: CGColorSpace.displayP3)!)
        XCTAssertEqual(cover.width, 180)
        XCTAssertEqual(cover.height, 120)
    }
}
