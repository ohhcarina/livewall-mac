// Fit with a blurred fill: the whole picture, not cropped and not distorted, on a canvas of the screen's shape, and the
// space around it filled from the picture itself (a third way next to `ReframeMode.squeeze` and `.crop`).
//
// The fill is scheme "A1", the way the iPhone Duo's own lock screen shows a cover (worked back from screenshots of it,
// not a rule measured on a device), computed from each frame so it moves with the video (the export renders only the
// ~11 window frames plus the cover, so this is cheap):
//
//   art     the picture scaled into a rectangle A on the canvas (`artRect`), never cropped or moved by the fill.
//   E       the picture's extension over the whole canvas: A mirrored (reflected, repeated as far as needed). With
//           `extend = .clamp` the edge pixels are stretched instead. Inside A, E is the art itself.
//   blur    one variable-radius Gaussian blur of E, in the source's encoded values (not linear light); the radius
//           sigma of a pixel depends on where it is, and a pixel with sigma < 0.5 px is not blurred at all.
//
// Landscape canvas (aspect >= 1, the Duo's): a clear zone, a super-ellipse (|x-cx|/hx)^n + (|y-cy|/hy)^n <= 1 around A's
// centre with n = `clearExponent`, is not blurred. Its half axes are `clearShare` x A's half width / height in a
// direction where the canvas has room beside A, `openFactor` x it in a direction without (0 = no limit there), so with
// room around it the blur starts about 20 % inside A's edge and where A fills the canvas the zone is rounded off and
// the screen's corners blur a little. `keepInner` treats the vertical direction as without room and cuts the zone to
// A's own rows (with `scale` 0.7 the middle of the canvas then looks like a full-size picture). Outside the zone
//   sigma = min(sigmaGain * (d / L)^sigmaPower, sigmaCap) * L,
// d the Euclidean distance to the zone, L the short side of A.
//
// Portrait canvas (the straight iPhone): only vertical. The art is as wide as the canvas, the left and right are not
// touched, and sigma depends on the row only: one exponential fade for the art's top edge At and the same fade mirrored
// for its bottom edge Ab, so both edges blur alike,
//   sigma(y) = f(y) + f(At + Ab - y),   f(v) = 0.4296 W exp(-(v - v0)^+ / (0.04209 (Ab - v0))),   v0 = At - 0.1223 W,
// W the canvas width and (.)^+ the part above 0. f is the top term fitted to screenshots of the Duo's outer screen,
// carried over to our canvas (taller and narrower than that screen): a re-fit, not a measured rule. That screen's
// bottom term, several times stronger, is not used (it was until 11-30): the art sits flush with the bottom there,
// under that screen's playback controls, which a wallpaper does not have. Past f's start (and its mirror image) the radius stays
// at its largest, so the free space above and below A is a smooth mist.
//
// How the blur is computed (FitFillField.swift builds the geometry once, FitFillRenderer.swift renders a frame):
// a stack of fixed-sigma layers sigma_k = 0.5 sqrt(2)^k up to the largest sigma, and every pixel mixes the two layers
// around its own sigma linearly. Layers up to sigma 8 px run at full resolution, only where some pixel uses them (a
// thin ring around the clear zone, tile by tile); bigger ones at 1/4 of the canvas size, mixed into one picture,
// scaled up (cubic) and weighted by each pixel's share of those layers. Nothing is blurred inside the clear zone: the
// art there is the scaled source, exactly.
//
// Parameters (keys of the parameter string, shares are percent / 100; keys of the earlier scheme and `ad`, the system dimming
// that is only for comparing with screenshots and does not belong in a wallpaper, are ignored):
//   layout  `scale` (sc): art size against the largest box of the picture's shape that fits the canvas. `vertical`
//           (vd / vp): where that box sits in the canvas height left over (0 top, 1 bottom). `topCut` (td): share of
//           the canvas height cut off the top of the box (bottom edge stays, width follows; the art keeps at least
//           20 % of the canvas height). The art is always centred horizontally.
//             landscape canvas: the fitting box is the full canvas height, so scale = sc, vertical = vd, topCut = td.
//             portrait canvas: the fitting box is the full canvas width, scale = 1, topCut = 0, vertical = vp
//               ("top gap = vp x the space left").
//   A1      landscape only: `clearShare` ak (40...110 %), `clearExponent` an (1.5...6), `openFactor` af (0 or 1...2.5),
//           `sigmaGain` ac (0.1...2), `sigmaPower` ap (0.8...3), `sigmaCap` am (0.04...0.4, a share of L),
//           `keepInner` av (0 / 1). `extend` ae (m / c) applies to both canvases.
//   portrait `portraitCap` pc (5...60 %, default 14): ceiling of sigma as a share of the canvas width (45 or more = the
//           recipe's own ceiling).
//   both    `dither` dt (0...3, default 1): static noise of +-dt levels (8 bit) on the blurred pixels.
//   `canvas`: cover size; nil = the phone's own pixels when the aspect is one of `ScreenShape`, else the smallest
//           canvas of that aspect that holds the picture at 1:1.
import CoreGraphics
import Foundation

public struct FitFill: Equatable, Sendable {
    public struct PixelSize: Equatable, Sendable {
        public var width, height: Int
        public init(width: Int, height: Int) { self.width = width; self.height = height }
    }

    public struct ArtRect: Equatable, Sendable {
        public var x, y, width, height: Int
        public var maxX: Int { x + width }
        public var maxY: Int { y + height }
    }

    /// How the picture is carried past its own edges.
    public enum Extend: String, Equatable, Sendable { case mirror = "m", clamp = "c" }

    // layout
    public var scale = 1.0
    /// nil = `defaultVertical(aspect:)`.
    public var vertical: Double?
    public var topCut = 0.0
    // A1 (landscape canvas), defaults of the study's rules
    public var clearShare = 0.80
    public var clearExponent = 1.7
    public var openFactor = 1.42
    public var sigmaGain = 0.58
    public var sigmaPower = 1.31
    public var sigmaCap = 0.14
    public var keepInner = false
    // straight iPhone (portrait canvas): ceiling of the blur radius as a share of the canvas width. The Duo outer
    // screen's own recipe goes up to 0.43 W above and 0.44 W below the art, which on a canvas with this much free
    // space smears it into one flat colour; 0.14 is the Duo's `sigmaCap` (11-25, until a straight iPhone is measured)
    public var portraitCap = 0.14
    // both canvases
    /// Static noise on the blurred pixels, +-`dither` levels of 8 bits (triangular), the same pattern in every frame
    /// and the same in the three channels; 0 = none. It roughens the contour lines a smooth fill gets in the 8-bit
    /// video. 11-25 on 5 packs: +0-3 KB on the largest frame, +0-0.1 Mbps, the steps unchanged; the encoder still
    /// flattens part of it (the contours get ragged edges, they do not vanish).
    public var dither = 1.0
    public var extend = Extend.mirror
    public var canvas: PixelSize?

    public init() {}

    /// The art keeps at least this share of the canvas height however far the top is cut.
    public static let minArtHeight = 0.2
    /// Centred on both canvases (the Duo's pick, vd 50; the straight iPhone's, vp 50, 11-25: the same free space above
    /// and below). The straight iPhone's pick was 75 (3/4 of the space left above) until then.
    public static func defaultVertical(aspect: Double) -> Double { 0.5 }

    /// The phone's own pixels for the shapes in `ScreenShape`, else the smallest canvas of `aspect` holding `picture`.
    public static func defaultCanvas(aspect: Double, picture: CGSize) -> PixelSize {
        let known: [(Double, PixelSize)] = [(ScreenShape.duoInner, .init(width: 3222, height: 2266)),
                                            (ScreenShape.faceIDiPhone, .init(width: 1179, height: 2556)),
                                            (ScreenShape.homeButtoniPhone, .init(width: 750, height: 1334))]
        if let hit = known.first(where: { abs($0.0 - aspect) / $0.0 < 1e-4 }) { return hit.1 }
        let w = Double(picture.width), h = Double(picture.height)
        return w / h > aspect ? .init(width: Int(w.rounded()), height: Int((w / aspect).rounded()))
                              : .init(width: Int((h * aspect).rounded()), height: Int(h.rounded()))
    }

    public func canvasSize(aspect: Double, picture: CGSize) -> PixelSize {
        canvas ?? FitFill.defaultCanvas(aspect: aspect, picture: picture)
    }

    /// Where the art goes on a `canvas` for a picture of `pictureAspect` (width / height), in whole canvas pixels.
    public func artRect(canvas: PixelSize, pictureAspect ar: Double, vertical v: Double? = nil) -> ArtRect {
        let W = Double(canvas.width), H = Double(canvas.height)
        let fitH = min(H, W / ar)                            // the largest box of the picture's shape inside the canvas
        let h0 = fitH * min(1, max(0, scale))
        let y0 = (H - h0) * min(1, max(0, v ?? vertical ?? FitFill.defaultVertical(aspect: W / H))), y1 = y0 + h0
        let top = max(y0, min(y1 - FitFill.minArtHeight * H, y0 + max(0, topCut) * H))
        let vh = y1 - top, vw = vh * ar
        let x = Int(((W - vw) / 2).rounded(.toNearestOrEven)), y = Int(top.rounded(.toNearestOrEven))
        let w = Int(vw.rounded(.toNearestOrEven)), h = Int(vh.rounded(.toNearestOrEven))
        return ArtRect(x: max(0, x), y: max(0, y), width: max(1, min(w, canvas.width - max(0, x))),
                       height: max(1, min(h, canvas.height - max(0, y))))
    }

    // MARK: the study's parameter string

    /// Hash keys read from a parameter string; everything else in it is ignored.
    public static let parameterKeys = ["sc", "vd", "td", "vp", "pc", "dt", "ak", "an", "af", "ac", "ap", "am", "ae", "av"]
    /// The keys' ranges; values outside are clamped (af: 0, or 1...2.5).
    static let parameterLimits: [String: ClosedRange<Double>] = [
        "sc": 55...100, "vd": 0...100, "vp": 0...100, "td": 0...40, "pc": 5...60, "dt": 0...3,
        "ak": 40...110, "an": 1.5...6, "af": 1...2.5, "ac": 0.1...2, "ap": 0.8...3, "am": 0.04...0.4, "av": 0...1,
    ]

    /// Reads "#v=4&...&sc=100&vd=50&ak=80&..." (a leading "#" is optional). `portrait` picks the straight-iPhone rule
    /// (vertical = vp; sc, td and vd ignored, as are the A1 keys, which only the landscape canvas has) over the Duo
    /// rule (sc, vd, td and the A1 keys; vp ignored). Keys missing from the string keep `self`'s values. Returns the
    /// keys used.
    public mutating func apply(parameters text: String, portrait: Bool) throws -> [String] {
        var used: [String] = []
        var values: [String: Double] = [:]
        var extendKey: Extend?
        for pair in text.trimmingCharacters(in: .whitespaces).drop(while: { $0 == "#" }).split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, FitFill.parameterKeys.contains(kv[0]) else { continue }
            if kv[0] == "ae" { extendKey = Extend(rawValue: kv[1]); continue }       // anything but m / c: the value stays
            guard let v = Double(kv[1]), v.isFinite else { throw EngineError.invalid("fill parameter \(kv[0])=\(kv[1]) is not a number") }
            let limit = FitFill.parameterLimits[kv[0]]!
            values[kv[0]] = kv[0] == "af" && v <= 0 ? 0 : min(limit.upperBound, max(limit.lowerBound, v))
        }
        func take(_ key: String, per: Double = 100, _ set: (Double) -> Void) {
            if let v = values[key] { set(v / per); used.append(key) }
        }
        if portrait {
            scale = 1
            topCut = 0
            take("vp") { vertical = $0 }
            take("pc") { portraitCap = $0 }
        } else {
            take("sc") { scale = $0 }
            take("vd") { vertical = $0 }
            take("td") { topCut = $0 }
            take("ak") { clearShare = $0 }
            take("an", per: 1) { clearExponent = $0 }
            take("af", per: 1) { openFactor = $0 }
            take("ac", per: 1) { sigmaGain = $0 }
            take("ap", per: 1) { sigmaPower = $0 }
            take("am", per: 1) { sigmaCap = $0 }
            take("av", per: 1) { keepInner = $0 >= 1 }
        }
        take("dt", per: 1) { dither = $0 }
        if let e = extendKey { extend = e; used.append("ae") }
        return used
    }
}

public extension WallpaperRecipe {
    /// `Reframe.plan` for this recipe. With `fitFill`, `cropRect` is the part of the source used as the art (the whole
    /// kept area), `coverSize` the canvas and `videoSize` the canvas under the usual video caps.
    func reframePlan(sourceSize: CGSize) -> ReframePlan {
        guard let fill = fitFill else {
            return Reframe.plan(sourceSize: sourceSize, aspect: aspect, mode: mode, focus: focus, area: area,
                                maxVideoLongSide: maxVideoLongSide)
        }
        let kept = Reframe.areaRect(area, in: sourceSize)
        let canvas = fill.canvasSize(aspect: aspect, picture: kept.size)
        let video = Reframe.videoSize(coverWidth: canvas.width, coverHeight: canvas.height, maxVideoLongSide: maxVideoLongSide)
        return ReframePlan(cropRect: kept, coverSize: (canvas.width, canvas.height), videoSize: video)
    }
}
