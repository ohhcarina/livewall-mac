// The static part of the fit-with-blurred-fill scheme: which pixels are blurred by how much (FitFill.swift has the
// whole story). Built once per canvas; the per-frame work (FitFillRenderer) only blurs and composes.
//
//   Duo (landscape canvas): a clear zone (a super-ellipse around the art's centre) that nothing blurs, the exact
//     Euclidean distance d of every other pixel to it, and sigma = min(gain * (d / L)^power, cap) * L, L = the art's
//     short side.
//   straight iPhone (portrait canvas): sigma depends on the row only, the same fade at the art's top and bottom edge (`portraitProfile`).
//
// The blur itself is a stack of fixed-sigma layers; every pixel takes the two layers around its sigma and mixes them
// linearly (`BlurLevels`).
import Foundation

/// Runs `body(0..<count)` on all cores (inline for 0 or 1). Each call must touch its own part of any shared buffer.
func parallelFor(_ count: Int, _ body: (Int) -> Void) {
    if count <= 1 { for i in 0..<count { body(i) }; return }
    DispatchQueue.concurrentPerform(iterations: count, execute: body)
}

/// The fixed sigmas of the blur layers: 0.5 * sqrt(2)^k up to the largest sigma in the picture. A pixel whose sigma is
/// under 0.5 px is not blurred at all.
struct BlurLevels {
    static let minSigma = 0.5
    static let ratio = 2.0.squareRoot()
    /// Layers up to this sigma (px) are worked out at full resolution (on the thin ring where they are used), bigger
    /// ones at a quarter of the canvas size: a Gaussian that wide is smooth enough to be scaled up afterwards.
    static let splitSigma = 8.0
    /// `FitFillRenderer.level` of a pixel that is not blurred.
    static let clear: UInt8 = 255

    let sigmas: [Double]
    /// Index of the last full-resolution layer.
    let lastFull: Int

    init(maxSigma: Double) {
        var s = [BlurLevels.minSigma]
        while s[s.count - 1] < maxSigma { s.append(s[s.count - 1] * BlurLevels.ratio) }
        sigmas = s
        lastFull = s.lastIndex { $0 <= BlurLevels.splitSigma * 1.0001 } ?? 0
    }

    /// The layer below `sigma` and how far the pixel is toward the next one (0...1); nil = not blurred.
    func locate(_ sigma: Float) -> (below: Int, toward: Float)? {
        let s = Double(sigma)
        guard s >= BlurLevels.minSigma else { return nil }
        let n = sigmas.count
        if n == 1 { return (0, 0) }
        var i = min(n - 2, max(0, Int((2 * log2(s / BlurLevels.minSigma)).rounded(.down))))
        while i > 0 && s < sigmas[i] { i -= 1 }
        while i < n - 2 && s >= sigmas[i + 1] { i += 1 }
        if s >= sigmas[n - 1] { return (n - 2, 1) }
        return (i, Float((s - sigmas[i]) / (sigmas[i + 1] - sigmas[i])))
    }

    /// Per pixel: the layer below its sigma (`clear` if it is not blurred) and the share of the layer above.
    func classify(_ sigma: [Float]) -> (level: [UInt8], toward: [Float]) {
        var level = [UInt8](repeating: BlurLevels.clear, count: sigma.count)
        var toward = [Float](repeating: 0, count: sigma.count)
        let chunk = 4096, chunks = (sigma.count + chunk - 1) / chunk
        level.withUnsafeMutableBufferPointer { lv in
            toward.withUnsafeMutableBufferPointer { tw in
                parallelFor(chunks) { c in
                    for i in c * chunk..<min(sigma.count, (c + 1) * chunk) {
                        if let (below, t) = locate(sigma[i]) { lv[i] = UInt8(below); tw[i] = t }
                    }
                }
            }
        }
        return (level, toward)
    }
}

enum Distance {
    /// Exact Euclidean distance (pixel centres) from every pixel to the nearest pixel with `inside` set, row-major;
    /// +infinity everywhere when nothing is inside. Felzenszwalb & Huttenlocher's two-pass transform of the squared
    /// distance: down the columns, then along the rows.
    static func toInside(_ inside: [Bool], width w: Int, height h: Int) -> [Float] {
        precondition(inside.count == w * h)
        var column = [Float](repeating: .infinity, count: w * h)       // squared distance within the pixel's own column
        var result = column
        inside.withUnsafeBufferPointer { ins in
            column.withUnsafeMutableBufferPointer { col in
                let chunk = 32, chunks = (w + chunk - 1) / chunk
                parallelFor(chunks) { c in
                    var f = [Double](repeating: 0, count: h), d = f
                    var v = [Int](repeating: 0, count: h), z = [Double](repeating: 0, count: h + 1)
                    for x in c * chunk..<min(w, (c + 1) * chunk) {
                        for y in 0..<h { f[y] = ins[y * w + x] ? 0 : .infinity }
                        squared1D(f, into: &d, v: &v, z: &z, count: h)
                        for y in 0..<h { col[y * w + x] = Float(d[y]) }
                    }
                }
            }
        }
        column.withUnsafeBufferPointer { col in
            result.withUnsafeMutableBufferPointer { res in
                let chunk = 16, chunks = (h + chunk - 1) / chunk
                parallelFor(chunks) { c in
                    var f = [Double](repeating: 0, count: w), d = f
                    var v = [Int](repeating: 0, count: w), z = [Double](repeating: 0, count: w + 1)
                    for y in c * chunk..<min(h, (c + 1) * chunk) {
                        for x in 0..<w { f[x] = Double(col[y * w + x]) }
                        squared1D(f, into: &d, v: &v, z: &z, count: w)
                        for x in 0..<w { res[y * w + x] = Float(d[x].squareRoot()) }
                    }
                }
            }
        }
        return result
    }

    /// d[q] = min over p of (q - p)^2 + f[p], by the lower envelope of the parabolas through (p, f[p]); entries of f
    /// that are +infinity are left out.
    static func squared1D(_ f: [Double], into d: inout [Double], v: inout [Int], z: inout [Double], count n: Int) {
        var k = -1
        for q in 0..<n where f[q] < .infinity {
            if k < 0 {
                k = 0; v[0] = q; z[0] = -.infinity; z[1] = .infinity
                continue
            }
            var s: Double
            while true {
                let p = v[k]
                s = ((f[q] + Double(q * q)) - (f[p] + Double(p * p))) / Double(2 * q - 2 * p)
                if s <= z[k] { k -= 1 } else { break }                 // z[0] is -infinity: k never goes below 0
            }
            k += 1
            v[k] = q; z[k] = s; z[k + 1] = .infinity
        }
        if k < 0 { for q in 0..<n { d[q] = .infinity }; return }
        var j = 0
        for q in 0..<n {
            while z[j + 1] < Double(q) { j += 1 }
            let p = v[j]
            d[q] = Double((q - p) * (q - p)) + f[p]
        }
    }
}

extension FitFill {
    // MARK: the straight iPhone's profile

    /// Sigma (px) at canvas height `y` for the portrait canvas: one exponential fade for the art's top edge (`artTop`)
    /// and the same fade mirrored for its bottom edge (`artBottom`), so both edges blur alike. The fade is the top term
    /// of the fit of how the Duo's outer screen blurs a 3:4 cover (worked back from screenshots of it): there the cover
    /// leaves 171 px (0.1223 x the screen width) free at the top, and the term falls off from that screen's top edge;
    /// here it starts `edgeGap` x width above the art's top edge, over the height from there to the art's bottom edge.
    /// Further out it stays at its largest.
    ///
    /// That screen's bottom term is not used (it was until 11-30). It is several times stronger because the art sits
    /// flush with the bottom there, under that screen's playback controls; a wallpaper has none, and the user wants the two edges
    /// alike.
    public static func portraitProfile(y: Double, canvasWidth W: Double, artTop: Double, artBottom: Double, cap: Double? = nil) -> Double {
        let start = artTop - edgeGap * W, height = artBottom - start
        func fade(_ v: Double) -> Double { edgeSigma * W * exp(-max(0, v - start) / (edgeDecay * height)) }
        let s = fade(y) + fade(artTop + artBottom - y)
        return cap.map { min(s, $0 * W) } ?? s
    }

    static let edgeSigma = 0.4296, edgeDecay = 0.04209
    static let edgeGap = 0.1223

    /// Sigma of every canvas pixel (row-major) for the portrait canvas: one value per row.
    func portraitSigma(canvas: PixelSize, art a: ArtRect) -> [Float] {
        let W = Double(canvas.width)
        let rows = (0..<canvas.height).map {
            Float(FitFill.portraitProfile(y: Double($0) + 0.5, canvasWidth: W, artTop: Double(a.y), artBottom: Double(a.maxY), cap: portraitCap))
        }
        var sigma = [Float](repeating: 0, count: canvas.width * canvas.height)
        for y in 0..<canvas.height {
            for x in 0..<canvas.width { sigma[y * canvas.width + x] = rows[y] }
        }
        return sigma
    }

    // MARK: the Duo's clear zone and sigma field

    /// The pixels nothing blurs: a super-ellipse around the art's centre, `clearShare` of the art's half width / height
    /// in a direction with empty canvas, `openFactor` times it in a direction without (0 = no limit there). With
    /// `keepInner` the vertical direction counts as without, and the zone is cut to the art's own height.
    func clearZone(canvas: PixelSize, art a: ArtRect) -> [Bool] {
        let w = canvas.width, h = canvas.height
        let room = (x: a.x > 0 || a.maxX < w, y: a.y > 0 || a.maxY < h)
        let cx = Double(a.x) + Double(a.width) / 2, cy = Double(a.y) + Double(a.height) / 2
        let keep = keepInner && room.y
        // nil = no limit in that direction (openFactor 0 where the canvas has no room)
        func half(_ room: Bool, _ size: Int) -> Double? {
            room ? clearShare * Double(size) / 2 : openFactor > 0 ? openFactor * Double(size) / 2 : nil
        }
        func term(_ count: Int, _ centre: Double, _ half: Double?) -> [Double] {
            guard let half else { return [Double](repeating: 0, count: count) }
            return (0..<count).map { half > 0 ? pow(abs(Double($0) + 0.5 - centre) / half, clearExponent) : .infinity }
        }
        let tx = term(w, cx, half(room.x, a.width))
        let ty = term(h, cy, keep ? half(false, a.height) : half(room.y, a.height))
        var inside = [Bool](repeating: false, count: w * h)
        for y in 0..<h where !keep || abs(Double(y) + 0.5 - cy) <= Double(a.height) / 2 {
            for x in 0..<w { inside[y * w + x] = ty[y] + tx[x] <= 1 }
        }
        return inside
    }

    /// Sigma of every canvas pixel (row-major) for the landscape canvas: 0 in the clear zone, else
    /// min(sigmaGain * (d / L)^sigmaPower, sigmaCap) * L with d the distance to the zone, L the art's short side.
    func landscapeSigma(canvas: PixelSize, art a: ArtRect) throws -> [Float] {
        let inside = clearZone(canvas: canvas, art: a)
        guard inside.contains(true) else { throw EngineError.invalid("the clear zone is empty (clearShare / openFactor too small)") }
        var sigma = Distance.toInside(inside, width: canvas.width, height: canvas.height)
        let L = Double(min(a.width, a.height))
        let reach = L * pow(sigmaCap / sigmaGain, 1 / sigmaPower)         // the distance from which sigma stays at the cap
        let cap = Float(sigmaCap * L)
        sigma.withUnsafeMutableBufferPointer { s in
            let chunk = 4096, chunks = (s.count + chunk - 1) / chunk
            parallelFor(chunks) { c in
                for i in c * chunk..<min(s.count, (c + 1) * chunk) {
                    let d = Double(s[i])
                    s[i] = d <= 0 ? 0 : d >= reach ? cap : Float(min(sigmaGain * pow(d / L, sigmaPower), sigmaCap) * L)
                }
            }
        }
        return sigma
    }
}
