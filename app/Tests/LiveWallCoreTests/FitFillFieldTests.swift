import XCTest
@testable import LiveWallCore

final class FitFillFieldTests: XCTestCase {
    // MARK: distance transform

    private func bruteForce(_ inside: [Bool], width w: Int, height h: Int) -> [Float] {
        let pts = (0..<(w * h)).filter { inside[$0] }.map { ($0 % w, $0 / w) }
        return (0..<(w * h)).map { i in
            let (x, y) = (i % w, i / w)
            guard !pts.isEmpty else { return Float.infinity }
            return Float(pts.map { Double(($0.0 - x) * ($0.0 - x) + ($0.1 - y) * ($0.1 - y)) }.min()!.squareRoot())
        }
    }

    func testDistanceMatchesBruteForceOnRandomMasks() {
        var rng: UInt64 = 99
        func next() -> UInt64 { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return rng >> 33 }
        for (w, h, density) in [(23, 17, 0.05), (40, 31, 0.5), (9, 64, 0.01), (1, 12, 0.3), (30, 1, 0.3), (57, 43, 0.002)] {
            let inside = (0..<(w * h)).map { _ in Double(next() % 10_000) / 10_000 < density }
            let expected = bruteForce(inside, width: w, height: h)
            let got = Distance.toInside(inside, width: w, height: h)
            for i in 0..<(w * h) {
                XCTAssertEqual(got[i], expected[i], accuracy: 1e-4, "\(w)x\(h) at \(i % w),\(i / w)")
            }
        }
    }

    func testDistanceWithNothingInsideIsInfiniteAndWithOnePixelIsEuclidean() {
        XCTAssertTrue(Distance.toInside([Bool](repeating: false, count: 12), width: 4, height: 3).allSatisfy { $0 == .infinity })
        var one = [Bool](repeating: false, count: 100 * 80)
        one[30 * 100 + 70] = true
        let d = Distance.toInside(one, width: 100, height: 80)
        XCTAssertEqual(d[30 * 100 + 70], 0)
        XCTAssertEqual(d[0], Float((70.0 * 70 + 30 * 30).squareRoot()), accuracy: 1e-3)      // 76.2: a round distance, not a box one
        XCTAssertEqual(d[79 * 100 + 99], Float((29.0 * 29 + 49 * 49).squareRoot()), accuracy: 1e-3)
    }

    // MARK: levels

    func testLevelsAreAGeometricStackWithTheSplitAtEight() {
        let l = BlurLevels(maxSigma: 317)
        XCTAssertEqual(l.sigmas.first!, 0.5)
        XCTAssertEqual(l.sigmas.count, 20)                           // 0.5 * sqrt(2)^19 = 362 is the first one >= 317
        XCTAssertGreaterThanOrEqual(l.sigmas.last!, 317)
        XCTAssertLessThan(l.sigmas[l.sigmas.count - 2], 317)
        XCTAssertEqual(l.sigmas[l.lastFull], 8, accuracy: 1e-9)
        XCTAssertEqual(l.lastFull, 8)
        XCTAssertEqual(BlurLevels(maxSigma: 0.2).sigmas, [0.5])
        XCTAssertEqual(BlurLevels(maxSigma: 3).lastFull, BlurLevels(maxSigma: 3).sigmas.count - 1)    // all of them at full size
    }

    func testLocateInterpolatesLinearlyBetweenTheTwoLayersAroundASigma() {
        let l = BlurLevels(maxSigma: 317)
        XCTAssertNil(l.locate(0))
        XCTAssertNil(l.locate(0.4999))
        var a = l.locate(0.5)!
        XCTAssertEqual(a.below, 0); XCTAssertEqual(a.toward, 0, accuracy: 1e-6)
        let mid = Float((l.sigmas[5] + l.sigmas[6]) / 2)
        a = l.locate(mid)!
        XCTAssertEqual(a.below, 5); XCTAssertEqual(a.toward, 0.5, accuracy: 1e-5)
        a = l.locate(Float(l.sigmas[7]))!                            // on a layer: all of it
        XCTAssertEqual(Double(a.below) + Double(a.toward), 7, accuracy: 1e-5)
        a = l.locate(317)!
        XCTAssertEqual(a.below, l.sigmas.count - 2)
        a = l.locate(1000)!                                           // beyond the top layer: all of it
        XCTAssertEqual(a.below, l.sigmas.count - 2); XCTAssertEqual(a.toward, 1)
        // never goes backwards as sigma grows
        var previous = 0.0
        for s in stride(from: 0.5, through: 400, by: 0.37) {
            let (b, t) = l.locate(Float(s))!
            let position = Double(b) + Double(t)
            XCTAssertGreaterThanOrEqual(position, previous - 1e-5)
            previous = position
        }
    }

    // MARK: the Duo's clear zone and sigma field

    private let canvas = FitFill.PixelSize(width: 640, height: 450)

    func testClearZoneIsASuperEllipseThatReachesTheCanvasEdgeWhereThereIsNoRoom() {
        let f = FitFill()
        let a = f.artRect(canvas: canvas, pictureAspect: 1)            // 450 x 450 at x = 95: room left and right only
        XCTAssertEqual(a, .init(x: 95, y: 0, width: 450, height: 450))
        let zone = f.clearZone(canvas: canvas, art: a)
        let row = 225                                                   // the middle: half width ak * 225 = 180 around x = 320
        XCTAssertTrue(zone[row * 640 + 320 + 178])
        XCTAssertFalse(zone[row * 640 + 320 + 182])
        XCTAssertTrue(zone[row * 640 + 320 - 179])
        XCTAssertFalse(zone[row * 640 + 320 - 183])
        // vertically 1.42 x the half height (319 px) is more than the canvas has: the top row is inside at the middle...
        XCTAssertTrue(zone[0 * 640 + 320])
        // ...but the corners of the art are not (that is the rounded zone, the screen corners blur a little)
        XCTAssertFalse(zone[0 * 640 + 95 + 3])
        XCTAssertFalse(zone[449 * 640 + 545 - 3])
        // the zone is symmetric about the art's centre
        for (x, y) in [(10, 3), (250, 100), (400, 400), (300, 7)] {
            XCTAssertEqual(zone[y * 640 + x], zone[(449 - y) * 640 + (639 - x)], "(\(x), \(y))")
        }
    }

    func testKeepInnerCutsTheZoneToTheArtsOwnHeight() {
        var f = FitFill()
        f.scale = 0.7
        let a = f.artRect(canvas: canvas, pictureAspect: 1)            // 315 x 315, room on all sides
        XCTAssertGreaterThan(a.y, 0)
        let plain = f.clearZone(canvas: canvas, art: a)
        f.keepInner = true
        let kept = f.clearZone(canvas: canvas, art: a)
        func rows(_ z: [Bool]) -> ClosedRange<Int> {
            let r = (0..<canvas.height).filter { y in (0..<canvas.width).contains { z[y * canvas.width + $0] } }
            return r.first!...r.last!
        }
        // ak = 80 %: the zone ends 10 % of the art's height inside its top and bottom edge
        XCTAssertEqual(Double(rows(plain).lowerBound), Double(a.y) + 0.1 * Double(a.height), accuracy: 2)
        XCTAssertEqual(Double(rows(plain).upperBound), Double(a.maxY - 1) - 0.1 * Double(a.height), accuracy: 2)
        // keepInner: 1.42 x the half height reaches past the art, so the art's own rows are the limit
        XCTAssertEqual(rows(kept), a.y...(a.maxY - 1))
    }

    func testSigmaFieldIsZeroInTheZoneGrowsWithDistanceAndStopsAtTheCap() throws {
        let f = FitFill()
        let a = f.artRect(canvas: canvas, pictureAspect: 1)
        let zone = f.clearZone(canvas: canvas, art: a)
        let sigma = try f.landscapeSigma(canvas: canvas, art: a)
        let L = 450.0, cap = Float(0.14 * L)
        for i in 0..<sigma.count where zone[i] { XCTAssertEqual(sigma[i], 0) }
        XCTAssertEqual(sigma.max()!, cap)                               // the far corners are at the cap
        // along the middle row outward from the zone: never decreasing, then flat at the cap
        let row = 225
        var previous: Float = 0
        for x in stride(from: 320 + 180, to: 640, by: 1) {
            let s = sigma[row * 640 + x]
            XCTAssertGreaterThanOrEqual(s, previous)
            XCTAssertLessThanOrEqual(s, cap)
            previous = s
        }
        // the formula at a pixel whose distance to the zone is known: on the middle row it is the horizontal gap
        let x = 320 + 180 + 30
        let d = Double(x) + 0.5 - 320 - 180 + 0.5                        // to the centre of the last inside pixel (x = 499)
        XCTAssertEqual(Double(sigma[row * 640 + x]), min(0.58 * pow(d / L, 1.31), 0.14) * L, accuracy: 0.05)
    }

    /// The sigma field against a plain O(n^2) distance on a small canvas.
    func testSigmaFieldMatchesAPlainDistance() throws {
        let small = FitFill.PixelSize(width: 96, height: 68)
        var f = FitFill()
        f.scale = 0.8
        let a = f.artRect(canvas: small, pictureAspect: 1)
        let zone = f.clearZone(canvas: small, art: a)
        let sigma = try f.landscapeSigma(canvas: small, art: a)
        let brute = bruteForce(zone, width: 96, height: 68)
        let L = Double(min(a.width, a.height))
        for i in 0..<(96 * 68) {
            let want = Float(min(0.58 * pow(Double(brute[i]) / L, 1.31), 0.14) * L)
            XCTAssertEqual(sigma[i], want, accuracy: 0.002, "\(i % 96), \(i / 96)")
        }
        XCTAssertGreaterThan(sigma.max()!, 0.5)
    }

    func testEmptyZoneIsAnError() {
        var f = FitFill()
        f.clearShare = 0
        f.scale = 0.7
        let a = f.artRect(canvas: canvas, pictureAspect: 1)
        XCTAssertThrowsError(try f.landscapeSigma(canvas: canvas, art: a))
    }

    /// The Duo's canvas with the art centred: what is blurred, and by how much, is the same above and below the middle
    /// and left and right of it.
    func testSigmaFieldIsTheSameTopAndBottomAndLeftAndRight() throws {
        let c = FitFill.PixelSize(width: 644, height: 452)             // the Duo's 3222 x 2266 at a fifth, even sides
        let f = FitFill()
        let a = f.artRect(canvas: c, pictureAspect: 1)
        XCTAssertEqual(a, .init(x: 96, y: 0, width: 452, height: 452))
        let sigma = try f.landscapeSigma(canvas: c, art: a)
        for y in 0..<c.height {
            for x in 0..<c.width {
                let s = sigma[y * c.width + x]
                XCTAssertEqual(s, sigma[(c.height - 1 - y) * c.width + x], accuracy: 1e-3, "top/bottom at \(x), \(y)")
                XCTAssertEqual(s, sigma[y * c.width + (c.width - 1 - x)], accuracy: 1e-3, "left/right at \(x), \(y)")
            }
        }
        XCTAssertGreaterThan(sigma.max()!, 1)
    }

    // MARK: the straight iPhone's profile

    /// The art's bottom edge blurs exactly as its top edge does (user, 11-30: both alike, once the art sits centred).
    func testPortraitProfileIsTheSameFromTheTopEdgeAndFromTheBottomEdge() {
        let W = 1179.0, top = 492.0, bottom = 2064.0                    // the iPhone packs: 3:4 art centred on 1179 x 2556
        func s(_ y: Double) -> Double { FitFill.portraitProfile(y: y, canvasWidth: W, artTop: top, artBottom: bottom, cap: 0.14) }
        for d in stride(from: -492.0, through: 786, by: 3) {             // d: into the art from the edge (negative: outside)
            XCTAssertEqual(s(top + d), s(bottom - d), accuracy: 1e-9, "\(d) px from the edges")
        }
    }

    func testPortraitProfileIsOneFadePerEdgeFromTheRecipesTopTerm() {
        let W = 1180.0, top = 739.0, bottom = 2312.0
        let start = top - 0.1223 * W, Hv = bottom - start
        func s(_ y: Double) -> Double { FitFill.portraitProfile(y: y, canvasWidth: W, artTop: top, artBottom: bottom) }
        // where the fade starts: 0.4296 W (the other edge's term is e^-24 of that there), and no more further out
        XCTAssertEqual(s(start), 0.4296 * W, accuracy: 1e-6)
        XCTAssertEqual(s(0), 0.4296 * W, accuracy: 1e-6)
        XCTAssertEqual(s(3051), 0.4296 * W, accuracy: 1e-6)
        // it falls by e once its decay length has passed
        XCTAssertEqual(s(start + 0.04209 * Hv), 0.4296 * W * exp(-1), accuracy: 1e-3)
        // sigma falls from the top down to the art's middle and rises again from there, under half a pixel in between
        let middle = (top + bottom) / 2
        for y in stride(from: start + 1, through: middle, by: 1) { XCTAssertLessThanOrEqual(s(y), s(y - 1) + 1e-12) }
        for y in stride(from: middle + 1, through: bottom, by: 1) { XCTAssertGreaterThanOrEqual(s(y), s(y - 1) - 1e-12) }
        XCTAssertLessThan(s(middle), 0.01)
        XCTAssertGreaterThan((Int(top)..<Int(bottom)).filter { s(Double($0) + 0.5) < 0.5 }.count, 300)
    }

    func testPortraitSigmaIsOneValuePerRow() {
        var f = FitFill()
        f.portraitCap = 0.6                                      // above the recipe's own ceilings: the recipe as it is
        let c = FitFill.PixelSize(width: 118, height: 256)
        let a = f.artRect(canvas: c, pictureAspect: 0.75)
        let sigma = f.portraitSigma(canvas: c, art: a)
        XCTAssertEqual(sigma.count, 118 * 256)
        for y in [0, 40, 130, 255] {
            XCTAssertEqual(Set(sigma[(y * 118)..<((y + 1) * 118)]).count, 1)
        }
        XCTAssertEqual(sigma[0], Float(0.4296 * 118), accuracy: 1e-3)
    }

    func testPortraitCapLimitsSigmaAndNilKeepsTheRecipe() throws {
        let W = 1180.0, top = 739.0, bottom = 2312.0
        func s(_ y: Double, _ cap: Double?) -> Double { FitFill.portraitProfile(y: y, canvasWidth: W, artTop: top, artBottom: bottom, cap: cap) }
        XCTAssertEqual(s(0, 0.14), 0.14 * W, accuracy: 1e-9)
        XCTAssertEqual(s(2557, 0.14), 0.14 * W, accuracy: 1e-9)
        // where the recipe is already under the cap nothing changes
        XCTAssertEqual(s(top, 0.14), s(top, nil), accuracy: 1e-9)
        for y in stride(from: 0.5, to: 2556, by: 7) { XCTAssertLessThanOrEqual(s(y, 0.14), 0.14 * W + 1e-9) }
        var phone = FitFill()
        XCTAssertEqual(phone.portraitCap, 0.14)                  // the default: the Duo's sigmaCap
        XCTAssertEqual(try phone.apply(parameters: "#vp=75&pc=22", portrait: true).sorted(), ["pc", "vp"])
        XCTAssertEqual(phone.portraitCap, 0.22)
        _ = try phone.apply(parameters: "pc=99", portrait: true)
        XCTAssertEqual(phone.portraitCap, 0.60)                  // clamped to the slider's 5...60
        var duo = FitFill()
        XCTAssertEqual(try duo.apply(parameters: "pc=22", portrait: false), [])
        XCTAssertEqual(duo.portraitCap, 0.14)                    // the landscape canvas has no such key
    }

    func testDitherNoiseIsStaticBoundedAndCentred() throws {
        var sum: Double = 0, peak: Float = 0
        for y in 0..<64 { for x in 0..<64 {
            let n = FitFillRenderer.noise(x, y)
            XCTAssertEqual(n, FitFillRenderer.noise(x, y))                       // static: no frame number in it
            sum += Double(n); peak = max(peak, abs(n))
        } }
        XCTAssertLessThan(abs(sum / 4096), 12)                                    // mean near 0 (a level is 257)
        // no pattern between neighbours: the two uniform numbers behind it do not share a pixel's neighbour row
        func correlation(_ dx: Int, _ dy: Int) -> Double {
            var a = 0.0, b = 0.0, ab = 0.0, aa = 0.0, bb = 0.0, n = 0.0
            for y in 0..<(64 - dy) { for x in 0..<(64 - dx) {
                let p = Double(FitFillRenderer.noise(x, y)), q = Double(FitFillRenderer.noise(x + dx, y + dy))
                a += p; b += q; ab += p * q; aa += p * p; bb += q * q; n += 1
            } }
            return (ab / n - a / n * b / n) / ((aa / n - (a / n) * (a / n)).squareRoot() * (bb / n - (b / n) * (b / n)).squareRoot())
        }
        for (dx, dy) in [(1, 0), (0, 1), (1, 1), (0, 2)] { XCTAssertLessThan(abs(correlation(dx, dy)), 0.1, "lag \(dx),\(dy)") }
        XCTAssertLessThanOrEqual(peak, 257)
        XCTAssertGreaterThan(peak, 200)
        var f = FitFill()
        XCTAssertEqual(f.dither, 1)                                               // on by default
        XCTAssertEqual(try f.apply(parameters: "dt=0&vp=70", portrait: true).sorted(), ["dt", "vp"])
        XCTAssertEqual(f.dither, 0)
        _ = try f.apply(parameters: "dt=9", portrait: false)
        XCTAssertEqual(f.dither, 3)                                               // clamped to the slider's 0...3
    }
}
