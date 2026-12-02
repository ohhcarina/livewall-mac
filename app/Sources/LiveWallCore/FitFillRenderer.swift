// Renders `FitFill` frames (FitFill.swift says what the picture looks like and why).
import CoreGraphics
import Foundation

/// Renders `FitFill` frames for one source and canvas: the geometry (clear zone, sigma field, layer weights, mirror
/// maps) is worked out once, `render` blurs and composes each frame.
public struct FitFillRenderer: Sendable {
    public let fill: FitFill
    public let canvas: FitFill.PixelSize
    public let art: FitFill.ArtRect
    /// The largest sigma of the canvas, in canvas pixels.
    public let maxSigma: Double
    /// How many blur layers there are (sigma 0.5 ... >= maxSigma, a factor sqrt(2) apart).
    public var layerCount: Int { levels.sigmas.count }

    let crop: CGRect                                           // part of the source frame that is the art
    let levels: BlurLevels
    let level: [UInt8]                                         // per canvas pixel: layer below its sigma, or `clear`
    let toward: [Float]                                        // per canvas pixel: share of the layer above it
    // the big layers, at 1/lowDivisor of the canvas size
    static let lowDivisor = 4
    let lowWidth: Int, lowHeight: Int                          // the canvas at that size
    let smallArtWidth: Int, smallArtHeight: Int                // the art at that size
    let lowColumn: [Int], lowRow: [Int]                        // low canvas pixel -> pixel of the small art (the extension)
    let farLayers: [FarLayer]
    let upX: CubicAxis, upY: CubicAxis

    struct FarLayer {
        let sigma: Double                                      // in low-resolution pixels
        let weight: [Float]                                    // low canvas: this layer's share of the mix of big layers
    }

    static let tile = 128
    /// Full-resolution layers run on a tile plus this many pixels around it (4 x the split sigma, and a little more).
    static let pad = 36

    /// - Parameters:
    ///   - crop: the part of each source frame used as the art (`ReframePlan.cropRect`).
    public init(fill: FitFill, crop: CGRect, canvas: FitFill.PixelSize) throws {
        self.fill = fill
        self.crop = crop
        self.canvas = canvas
        let W = canvas.width, H = canvas.height
        let portrait = W < H
        let a = fill.artRect(canvas: canvas, pictureAspect: Double(crop.width / crop.height))
        art = a

        let sigma = portrait ? fill.portraitSigma(canvas: canvas, art: a) : try fill.landscapeSigma(canvas: canvas, art: a)
        let top = portrait ? Double(sigma.max() ?? 0) : fill.sigmaCap * Double(min(a.width, a.height))
        let stack = BlurLevels(maxSigma: top)
        let (below, share) = stack.classify(sigma)
        (maxSigma, levels, level, toward) = (top, stack, below, share)

        // the picture at 1/lowDivisor: the big layers are smooth, so they are computed (and the extension is looked up)
        // on a small copy of the art
        let m = Double(FitFillRenderer.lowDivisor)
        let lw = max(2, Int(Double(W) / m + 0.5)), lh = max(2, Int(Double(H) / m + 0.5))
        (lowWidth, lowHeight) = (lw, lh)
        let wam = max(2, Int((Double(a.width) / m).rounded(.toNearestOrEven)))
        let ham = max(2, Int((Double(a.height) / m).rounded(.toNearestOrEven)))
        (smallArtWidth, smallArtHeight) = (wam, ham)
        let clamp = fill.extend == .clamp
        let cx = (0..<lw).map { (Double($0) + 0.5) * Double(W) / Double(lw) }       // canvas coordinates of the low pixels
        let cy = (0..<lh).map { (Double($0) + 0.5) * Double(H) / Double(lh) }
        lowColumn = cx.map { FitFillRenderer.foldIndex($0, lo: Double(a.x), length: Double(a.width), samples: wam, clamp: clamp) }
        lowRow = cy.map { FitFillRenderer.foldIndex($0, lo: Double(a.y), length: Double(a.height), samples: ham, clamp: clamp) }
        upX = CubicAxis(source: lw, destination: W)
        upY = CubicAxis(source: lh, destination: H)

        // each big layer's share at every low pixel, normalised over the big layers (so the mix stays smooth); a low
        // pixel that uses none of them (a clear one, or small sigma) takes the first one: whatever it gets is
        // multiplied by that pixel's own share at full resolution later
        let last = stack.lastFull
        let n = lw * lh
        var lowLevel = [UInt8](repeating: 0, count: n), lowToward = [Float](repeating: 0, count: n)
        for y in 0..<lh {
            for x in 0..<lw {
                let i = Int(cy[y]) * W + Int(cx[x])
                lowLevel[y * lw + x] = below[i]
                lowToward[y * lw + x] = share[i]
            }
        }
        var raw: [(layer: Int, weight: [Float])] = []
        if last + 1 < stack.sigmas.count {
            for j in (last + 1)..<stack.sigmas.count {
                var w = [Float](repeating: 0, count: n)
                for o in 0..<n where lowLevel[o] != BlurLevels.clear {
                    let below = Int(lowLevel[o]), t = lowToward[o]
                    w[o] = (below == j ? 1 - t : 0) + (below + 1 == j ? t : 0)
                }
                raw.append((j, w))
            }
        }
        var sum = [Float](repeating: 0, count: n)
        for (_, w) in raw { for o in 0..<n { sum[o] += w[o] } }
        var far: [FarLayer] = []
        for (j, w) in raw {
            let normal = (0..<n).map { sum[$0] > 1e-3 ? w[$0] / sum[$0] : (j == last + 1 ? Float(1) : 0) }
            if normal.contains(where: { $0 != 0 }) {
                far.append(FarLayer(sigma: stack.sigmas[j] * Double(lw) / Double(W), weight: normal))
            }
        }
        farLayers = far
    }

    // MARK: the extension

    /// Index of the art pixel that canvas pixel `c` shows: the art itself inside it, mirrored (reflected, repeated) or
    /// edge-clamped outside. `lo` is the art's first canvas pixel.
    @inline(__always)
    static func foldIndex(_ c: Int, lo: Int, length: Int, clamp: Bool) -> Int {
        let u = c - lo
        if clamp { return min(length - 1, max(0, u)) }
        let period = 2 * length
        let m = ((u % period) + period) % period
        return m < length ? m : period - 1 - m
    }

    /// The same for a real coordinate `c` of the canvas, onto an art of `samples` pixels that spans `length` canvas pixels.
    static func foldIndex(_ c: Double, lo: Double, length: Double, samples n: Int, clamp: Bool) -> Int {
        var u = c - lo
        if clamp {
            u = min(max(u, 0), length - 1e-6)
        } else {
            u = u - (u / (2 * length)).rounded(.down) * 2 * length
            if u > length { u = 2 * length - u }
        }
        return min(n - 1, max(0, Int(u / length * Double(n))))
    }

    // MARK: one frame

    /// One source frame (source encoding) -> the whole canvas (source encoding).
    public func render(_ frame: RGB16Image) throws -> RGB16Image { try render(frame, crop: crop) }

    /// The same for a frame of another size (a preview's smaller decode, a scrubbed picture): `crop` is where the art is
    /// in this frame, of about the shape of the renderer's own (only that shape sets the layout).
    public func render(_ frame: RGB16Image, crop: CGRect) throws -> RGB16Image {
        let picture = try frame.resized(width: art.width, height: art.height, crop: crop)
        let far = try farMix(frame, crop: crop)
        var result = RGB16Image(width: canvas.width, height: canvas.height)
        let T = FitFillRenderer.tile
        let tilesX = (canvas.width + T - 1) / T, tilesY = (canvas.height + T - 1) / T
        picture.pixels.withUnsafeBufferPointer { src in
            far.withUnsafeBufferPointer { f in
                result.pixels.withUnsafeMutableBufferPointer { dst in
                    parallelFor(tilesX * tilesY) { i in
                        renderTile(x0: (i % tilesX) * T, y0: (i / tilesX) * T, picture: src.baseAddress!, far: f, out: dst.baseAddress!)
                    }
                }
            }
        }
        return result
    }

    /// The mix of the big layers at 1/lowDivisor of the canvas, planar RGB (empty when there are none).
    func farMix(_ frame: RGB16Image, crop: CGRect) throws -> [Float] {
        guard !farLayers.isEmpty else { return [] }
        let small = try frame.resized(width: smallArtWidth, height: smallArtHeight, crop: crop)
        let n = lowWidth * lowHeight
        var e = [Float](repeating: 0, count: 3 * n)
        small.pixels.withUnsafeBufferPointer { s in
            for y in 0..<lowHeight {
                for x in 0..<lowWidth {
                    let i = (lowRow[y] * smallArtWidth + lowColumn[x]) * 4
                    for c in 0..<3 { e[c * n + y * lowWidth + x] = Float(s[i + c]) }
                }
            }
        }
        var blurred = [[Float]](repeating: [], count: farLayers.count)
        blurred.withUnsafeMutableBufferPointer { b in
            parallelFor(farLayers.count) { j in b[j] = Blur.gaussian(e, width: lowWidth, height: lowHeight, sigma: farLayers[j].sigma) }
        }
        var mix = [Float](repeating: 0, count: 3 * n)
        for (j, layer) in farLayers.enumerated() {
            for c in 0..<3 { for o in 0..<n { mix[c * n + o] += layer.weight[o] * blurred[j][c * n + o] } }
        }
        return mix
    }

    private func renderTile(x0: Int, y0: Int, picture: UnsafePointer<UInt16>, far: UnsafeBufferPointer<Float>,
                            out: UnsafeMutablePointer<UInt16>) {
        let W = canvas.width
        let x1 = min(W, x0 + FitFillRenderer.tile), y1 = min(canvas.height, y0 + FitFillRenderer.tile)
        let tw = x1 - x0, th = y1 - y0
        let clamp = fill.extend == .clamp
        let last = levels.lastFull
        let dither = Float(fill.dither)

        // what this tile needs: the full-resolution layers up to the highest one a pixel of it mixes in
        var top = -1
        for y in y0..<y1 {
            for x in x0..<x1 {
                let l = Int(level[y * W + x])
                if l != Int(BlurLevels.clear) && l <= last { top = max(top, l + 1) }
            }
        }
        top = min(top, last)
        let ring = top >= 0 ? ringLayers(x0: x0, y0: y0, width: tw, height: th, top: top, picture: picture) : []

        let columns = (x0..<x1).map { FitFillRenderer.foldIndex($0, lo: art.x, length: art.width, clamp: clamp) }
        let n = lowWidth * lowHeight, hasFar = !far.isEmpty
        for y in y0..<y1 {
            let row = FitFillRenderer.foldIndex(y, lo: art.y, length: art.height, clamp: clamp) * art.width
            for x in x0..<x1 {
                let p = y * W + x, o = p * 4
                let l = Int(level[p])
                if l == Int(BlurLevels.clear) {                                   // not blurred: the extension as it is
                    let i = (row + columns[x - x0]) * 4
                    out[o] = picture[i]; out[o + 1] = picture[i + 1]; out[o + 2] = picture[i + 2]
                    continue
                }
                var v: (Float, Float, Float) = (0, 0, 0)
                if l <= last {
                    let k = (y - y0) * tw + x - x0
                    v = (ring[k], ring[tw * th + k], ring[2 * tw * th + k])
                }
                let share: Float = l > last ? 1 : l == last ? toward[p] : 0
                if share > 0 && hasFar {
                    var c0: Float = 0, c1: Float = 0, c2: Float = 0
                    for j in 0..<4 {
                        let ry = upY.index[4 * y + j] * lowWidth, wy = upY.weight[4 * y + j]
                        var r0: Float = 0, r1: Float = 0, r2: Float = 0
                        for i in 0..<4 {
                            let q = ry + upX.index[4 * x + i], wx = upX.weight[4 * x + i]
                            r0 += wx * far[q]; r1 += wx * far[n + q]; r2 += wx * far[2 * n + q]
                        }
                        c0 += wy * r0; c1 += wy * r1; c2 += wy * r2
                    }
                    v.0 += share * c0; v.1 += share * c1; v.2 += share * c2
                }
                if dither > 0 {                                                   // static, the same in every frame and channel
                    let d = FitFillRenderer.noise(x, y) * dither
                    v.0 += d; v.1 += d; v.2 += d
                }
                out[o] = FitFillRenderer.pixel(v.0); out[o + 1] = FitFillRenderer.pixel(v.1); out[o + 2] = FitFillRenderer.pixel(v.2)
            }
        }
    }

    @inline(__always)
    static func pixel(_ v: Float) -> UInt16 { UInt16(min(65535, max(0, v.rounded()))) }

    /// 16-bit codes per level of an 8-bit channel (65535 / 255).
    static let level8: Float = 257

    /// Static triangular noise at canvas pixel (x, y) in (-257, 257): +-1 level of 8 bits at full amplitude, mean 0.
    @inline(__always)
    static func noise(_ x: Int, _ y: Int) -> Float {
        func hash(_ salt: UInt32) -> UInt32 {
            // x, y and the salt each go through their own multiplier: with the salt added to y, hash(2) at row y would
            // be hash(1) at row y + 1 and neighbouring rows would share one of their two uniform numbers
            var h = UInt32(truncatingIfNeeded: x) &* 0x9E37_79B1 ^ UInt32(truncatingIfNeeded: y) &* 0x85EB_CA6B ^ salt &* 0xC2B2_AE35
            h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
            return h
        }
        return ((Float(hash(1) >> 8) + Float(hash(2) >> 8)) / Float(1 << 24) - 1) * level8
    }

    /// The full-resolution layers 0...`top` for the tile at (x0, y0), mixed by each pixel's own weights: planar RGB of
    /// the tile (0 where a pixel does not use them). The layers are cascaded Gaussians (each one blurs the one before
    /// by sqrt(sigma_k^2 - sigma_(k-1)^2)) on the tile with `pad` pixels around it, edges mirrored.
    private func ringLayers(x0: Int, y0: Int, width tw: Int, height th: Int, top: Int, picture: UnsafePointer<UInt16>) -> [Float] {
        let P = FitFillRenderer.pad, W = canvas.width, H = canvas.height
        let bw = tw + 2 * P, bh = th + 2 * P, n = bw * bh
        let clamp = fill.extend == .clamp
        let columns = (0..<bw).map {
            FitFillRenderer.foldIndex(Blur.reflect(x0 - P + $0, W), lo: art.x, length: art.width, clamp: clamp)
        }
        let rows = (0..<bh).map {
            FitFillRenderer.foldIndex(Blur.reflect(y0 - P + $0, H), lo: art.y, length: art.height, clamp: clamp)
        }
        var cur = [Float](repeating: 0, count: 3 * n)
        for r in 0..<bh {
            for c in 0..<bw {
                let i = (rows[r] * art.width + columns[c]) * 4
                for ch in 0..<3 { cur[ch * n + r * bw + c] = Float(picture[i + ch]) }
            }
        }
        var acc = [Float](repeating: 0, count: 3 * tw * th)
        var scratch = [Float](repeating: 0, count: n)
        var previous = 0.0
        for j in 0...top {
            let sigma = levels.sigmas[j]
            let step = (sigma * sigma - previous * previous).squareRoot()
            previous = sigma
            cur.withUnsafeMutableBufferPointer { cp in
                scratch.withUnsafeMutableBufferPointer { sp in
                    for ch in 0..<3 { Blur.mirrorGaussian(cp.baseAddress! + ch * n, width: bw, height: bh, sigma: step, scratch: sp.baseAddress!) }
                }
            }
            for ty in 0..<th {
                for tx in 0..<tw {
                    let p = (y0 + ty) * W + x0 + tx
                    let l = Int(level[p])
                    if l == Int(BlurLevels.clear) || l > levels.lastFull { continue }
                    let w: Float = l == j ? 1 - toward[p] : l + 1 == j ? toward[p] : 0
                    if w == 0 { continue }
                    let src = (ty + P) * bw + tx + P, dst = ty * tw + tx
                    for ch in 0..<3 { acc[ch * tw * th + dst] += w * cur[ch * n + src] }
                }
            }
        }
        return acc
    }
}

/// Four-tap cubic (Keys, a = -0.6, the weights ffmpeg's default "bicubic" scaler uses) scaling of one axis, pixel
/// centres aligned, edges clamped.
struct CubicAxis {
    let index: [Int]                                           // 4 per destination pixel
    let weight: [Float]

    init(source ns: Int, destination nd: Int) {
        var index = [Int](), weight = [Float]()
        index.reserveCapacity(4 * nd); weight.reserveCapacity(4 * nd)
        for i in 0..<nd {
            let p = (Double(i) + 0.5) * Double(ns) / Double(nd) - 0.5
            let base = Int(p.rounded(.down)), f = p - Double(base)
            for k in -1...2 {
                index.append(min(ns - 1, max(0, base + k)))
                weight.append(Float(CubicAxis.kernel(Double(k) - f)))
            }
        }
        self.index = index
        self.weight = weight
    }

    static func kernel(_ x: Double) -> Double {
        let a = -0.6, x = abs(x)
        if x < 1 { return (a + 2) * x * x * x - (a + 3) * x * x + 1 }
        if x < 2 { return a * x * x * x - 5 * a * x * x + 8 * a * x - 4 * a }
        return 0
    }
}

/// Gaussian blur on planar Float RGB (3 planes of width x height), edges clamped.
enum Blur {
    /// Large sigmas run on a block-averaged copy (block = sigma / 2.5, rounded) and are scaled back up linearly.
    static func gaussian(_ img: [Float], width w: Int, height h: Int, sigma: Double) -> [Float] {
        if sigma < 0.3 { return img }
        if sigma <= 3.5 { return separable(img, width: w, height: h, sigma: sigma) }
        let g = max(1, Int((sigma / 2.5).rounded(.toNearestOrEven)))
        let pw = w + (g - w % g) % g, ph = h + (g - h % g) % g
        let sw = pw / g, sh = ph / g
        var small = [Float](repeating: 0, count: 3 * sw * sh)
        let inv = 1 / Float(g * g)
        for c in 0..<3 {
            for by in 0..<sh {
                for bx in 0..<sw {
                    var s: Float = 0
                    for yy in 0..<g {
                        let y = min(h - 1, by * g + yy)
                        for xx in 0..<g { s += img[c * w * h + y * w + min(w - 1, bx * g + xx)] }
                    }
                    small[c * sw * sh + by * sw + bx] = s * inv
                }
            }
        }
        small = separable(small, width: sw, height: sh, sigma: sigma / Double(g))
        return resizeLinear(small, from: (sw, sh), to: (pw, ph), keep: (w, h))
    }

    /// Like scipy's gaussian_filter (truncate 4, mode "nearest").
    static func separable(_ img: [Float], width w: Int, height h: Int, sigma: Double) -> [Float] {
        let r = Int(4 * sigma + 0.5)
        var k = (-r...r).map { Float(exp(-0.5 * Double($0 * $0) / (sigma * sigma))) }
        let total = k.reduce(0, +)
        k = k.map { $0 / total }
        var tmp = [Float](repeating: 0, count: img.count), out = tmp
        let n = w * h
        img.withUnsafeBufferPointer { src in
            tmp.withUnsafeMutableBufferPointer { dst in
                for c in 0..<3 {
                    for y in 0..<h {
                        let row = c * n + y * w
                        for x in 0..<w {
                            var s: Float = 0
                            for j in -r...r { s += k[j + r] * src[row + min(w - 1, max(0, x + j))] }
                            dst[row + x] = s
                        }
                    }
                }
            }
        }
        tmp.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for c in 0..<3 {
                    for y in 0..<h {
                        for x in 0..<w {
                            var s: Float = 0
                            for j in -r...r { s += k[j + r] * src[c * n + min(h - 1, max(0, y + j)) * w + x] }
                            dst[c * n + y * w + x] = s
                        }
                    }
                }
            }
        }
        return out
    }

    /// Linear scaling with pixel centres aligned, cut to the top-left `keep` of the result.
    static func resizeLinear(_ img: [Float], from src: (Int, Int), to dst: (Int, Int), keep: (Int, Int)) -> [Float] {
        func axis(_ ns: Int, _ nd: Int) -> ([Int], [Int], [Float]) {
            var i0 = [Int](), i1 = [Int](), f = [Float]()
            for i in 0..<nd {
                let p = min(Double(ns - 1), max(0, (Double(i) + 0.5) * Double(ns) / Double(nd) - 0.5))
                let a = Int(p.rounded(.down))
                i0.append(a); i1.append(min(a + 1, ns - 1)); f.append(Float(p - Double(a)))
            }
            return (i0, i1, f)
        }
        let (sw, sh) = src, (kw, kh) = keep
        let (y0, y1, fy) = axis(sh, dst.1), (x0, x1, fx) = axis(sw, dst.0)
        var out = [Float](repeating: 0, count: 3 * kw * kh)
        for c in 0..<3 {
            let p = c * sw * sh
            for y in 0..<kh {
                let r0 = p + y0[y] * sw, r1 = p + y1[y] * sw, wy = fy[y]
                for x in 0..<kw {
                    let a = img[r0 + x0[x]] * (1 - fx[x]) + img[r0 + x1[x]] * fx[x]
                    let b = img[r1 + x0[x]] * (1 - fx[x]) + img[r1 + x1[x]] * fx[x]
                    out[c * kw * kh + y * kw + x] = a * (1 - wy) + b * wy
                }
            }
        }
        return out
    }

    // MARK: in place on one plane, mirrored edges (the full-resolution layers)

    /// Index of `i` mirrored into 0..<n across the edge pixels (d c b | a b c d | c b a, scipy's "mirror").
    @inline(__always)
    static func reflect(_ i: Int, _ n: Int) -> Int {
        if n == 1 { return 0 }
        let period = 2 * (n - 1)
        let m = ((i % period) + period) % period
        return m < n ? m : period - m
    }

    /// Gaussian blur of one `width` x `height` plane in place, like scipy's gaussian_filter with mode "mirror" and
    /// truncate 4 (kernel radius int(4 sigma + 0.5)). `scratch` holds a plane of the same size.
    static func mirrorGaussian(_ plane: UnsafeMutablePointer<Float>, width w: Int, height h: Int, sigma: Double,
                               scratch: UnsafeMutablePointer<Float>) {
        let r = Int(4 * sigma + 0.5)
        guard r > 0 else { return }
        var kernel = (-r...r).map { Float(exp(-0.5 * Double($0 * $0) / (sigma * sigma))) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        let taps = 2 * r + 1
        var ext = [Float](repeating: 0, count: w + 2 * r)
        kernel.withUnsafeBufferPointer { k in
            ext.withUnsafeMutableBufferPointer { e in
                for y in 0..<h {                                           // along the rows: plane -> scratch
                    let row = plane + y * w, dst = scratch + y * w
                    for i in 0..<(w + 2 * r) { e[i] = row[reflect(i - r, w)] }
                    for x in 0..<w { dst[x] = 0 }
                    for j in 0..<taps {
                        let kj = k[j]
                        for x in 0..<w { dst[x] += kj * e[x + j] }
                    }
                }
                for y in 0..<h {                                           // down the columns: scratch -> plane
                    let dst = plane + y * w
                    for x in 0..<w { dst[x] = 0 }
                    for j in 0..<taps {
                        let src = scratch + reflect(y + j - r, h) * w, kj = k[j]
                        for x in 0..<w { dst[x] += kj * src[x] }
                    }
                }
            }
        }
    }
}
