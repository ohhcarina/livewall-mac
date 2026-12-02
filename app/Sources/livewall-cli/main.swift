import CoreGraphics
import Foundation
import LiveWallCore

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

/// `--key value` options and bare positionals.
struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ raw: [String], flagNames: Set<String> = []) {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a.hasPrefix("--") {
                let name = String(a.dropFirst(2))
                if flagNames.contains(name) { flags.insert(name); i += 1; continue }
                guard i + 1 < raw.count else { fail("missing value for \(a)") }
                options[name] = raw[i + 1]
                i += 2
            } else {
                positional.append(a)
                i += 1
            }
        }
    }

    func double(_ name: String) -> Double? { options[name].flatMap(Double.init) }
}

let usage = """
usage:
  livewall-cli patch <in.mov> <out.mov> --still SECONDS
  livewall-cli frames <video> --times t1,t2,... --out DIR [--size WxH] [--p3] [--aspect A --mode fit-blur|--fill-params P ...]
      (with fit-blur: the whole canvas the wallpaper shows, fill included, before the Display P3 conversion unless --p3)
  livewall-cli encode <frames dir with f00.png...> <out.mov>   (P3 PNGs -> HEVC, for pipeline tests)
  livewall-cli plan <video> --start S --end E          (prints the 11 times of a decreasing-step window)
  livewall-cli check <video> --times t1,...,t11 [--width W]   (the window checks; W = decode width, default full)
  livewall-cli build <video> (--times t1,...,tN | --range S,E [--path now|even|even-blend|app|app-smooth] [--bands] [--blend] [--last-step X]) --aspect A --name NAME --out DIR [--mode squeeze|crop|fit-blur] [--fill-params P] [--canvas WxH] [--focus X,Y] [--area X,Y,W,H] [--quality Q] [--video-zoom Z] [--max-long-side N] [--cover-quality Q]
      --path (with --range; experiments for #0017, default now): now = the App's planner (decreasing steps, calm end);
      even = 11 frames spread evenly over the range; even-blend = even, last frames mixed toward the cover so the
      last step is about --last-step (default 3); --blend mixes the same way on any path
      --blend-profile d1,d2,...: mix so the frames before the cover sit d1, d2, ... from it (second-to-last first)
      --app-blend (with --times): mix the tail toward the cover the way the App does
      --quality: VideoToolbox quality 0...1 for the video (default 0.85); --max-mbps: bitrate cap (default 40);
      --max-frame-kb: largest single frame cap in KB (default 729; this is what iOS actually refuses, research-notes 一.1)
      --reverse (with --range or --cover): take the 10 frames from AFTER the cover and play them backwards into it (the
      last frame is still the cover, the last step still the smallest); --range S,E then means cover S, start E.
      Without it nothing changes (frames from before the cover, in time order)
      --cover C --span L: the same as --range C-L,C (with --reverse: C,C+L); L = source seconds the window reaches
      --mode fit-blur: the whole picture, uncut and undistorted, on the screen's canvas; the space around it is the
      picture's own mirror image under one variable-radius Gaussian blur (FitFill.swift says how). Landscape canvas
      (the Duo's): nothing is blurred inside a clear zone around the picture's middle and the blur grows with the
      distance from it, also over the picture's outer part. Portrait canvas: the blur depends on the row only, strong
      above the picture and below it, fading in over its top and bottom edge, the same at both edges.
      Options (any of them implies fit-blur):
      --fill-params P: a parameter string, e.g. '#v=4&...&sc=100&vd=50&td=0&vp=50&ak=80&an=1.7&af=1.42&ac=0.58&ap=1.31&am=0.14&ae=m&av=0'
          (or just 'sc=70&av=1'). Keys used (sc vd td vp ak are percent, the rest plain numbers): landscape canvas: sc size,
          vd vertical position, td top cut (of the canvas height), ak clear zone (of the picture's half size where there
          is room), an its shape (exponent), af its size where there is no room (a factor, 0 = no limit), ac / ap / am
          blur growth (gain, power, cap as a share of the picture's short side), av 1 = keep the inner screen (with
          sc 70); portrait canvas: vp (of the space left, goes above), pc (percent of the canvas width: ceiling of the blur radius, default 14); both: dt (static noise on the blurred pixels, +-dt levels of 8 bits, 0...3, default 1), ae m (mirror) or c (clamp). Other keys (dev, a, sch, rg, sg,
          tn, ms, md, lv, ad, ...) are ignored; missing keys keep the defaults sc 100 td 0 vd 50 / vp 50 ak 80 an 1.7
          af 1.42 ac 0.58 ap 1.31 am 0.14 ae m av 0; values are clamped to each key's range.
      --canvas WxH: cover size (default: the phone's own pixels for the Duo and iPhone aspects, else the smallest
          canvas of that aspect holding the picture)
  livewall-cli inspect <package.pvt> [--width W]   (window steps, each frame's distance to the cover and the video bitrate,
      measured on the exported video at full size unless W; for comparing device-test packages)
  livewall-cli cover <image.png sRGB-encoded> <out.heic>      (converts to Display P3, writes the HEIC)
  livewall-cli proxy <video> <out.mov>   (the App's small editing copy; build --proxy PATH plans with one)
"""

let raw = Array(CommandLine.arguments.dropFirst())
guard let command = raw.first else { fail(usage) }
let args = Args(Array(raw.dropFirst()), flagNames: ["p3", "blend", "app-blend", "bands", "reverse", "help"])
if command == "--help" || command == "-h" || args.flags.contains("help") { print(usage); exit(0) }

func parseSize(_ s: String) -> (Int, Int) {
    let parts = s.split(separator: "x").compactMap { Int($0) }
    guard parts.count == 2 else { fail("bad size \(s), expected WxH") }
    return (parts[0], parts[1])
}

/// Whether the command line asks for fit-blur: `--mode fit-blur`, or any of its own options (`--fill-params`,
/// `--canvas`). `--mode squeeze|crop` alone is not, so those calls keep their old meaning.
func wantsFitFill(_ args: Args) -> Bool {
    args.options["mode"] == "fit-blur" || ["fill-params", "canvas"].contains { args.options[$0] != nil }
}

/// The fit-blur options; nil when `wantsFitFill` is false.
func fitFillOption(_ args: Args, aspect: Double) -> FitFill? {
    guard wantsFitFill(args) else { return nil }
    var fill = FitFill()
    if let p = args.options["fill-params"] {
        do {
            let used = try fill.apply(parameters: p, portrait: aspect < 1)
            print("  fill parameters used (\(aspect < 1 ? "portrait" : "landscape") canvas): " + (used.isEmpty ? "none" : used.joined(separator: " ")))
        } catch { fail("--fill-params: \(error)") }
    }
    if let c = args.options["canvas"] {
        let (w, h) = parseSize(c)
        guard w >= 16, h >= 16 else { fail("--canvas WxH (at least 16x16)") }
        fill.canvas = .init(width: w, height: h)
    }
    return fill
}

func planTimes(_ source: FrameSource, start: Double, end: Double, crop: CGRect = WindowPlanner.fullFrame) async throws -> [Double] {
    try await WindowPlanner.plan(source: source, start: start, end: end, crop: crop)
}

do {
    switch command {
    case "patch":
        guard args.positional.count == 2, let still = args.double("still") else { fail(usage) }
        let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: args.positional[0])))
        let output = try LivePhotoMov.prepareWallpaperVideo(input, stillImageTime: still)
        try Data(output).write(to: URL(fileURLWithPath: args.positional[1]))
        print("wrote \(args.positional[1]) (\(output.count) bytes)")

    case "frames":
        guard args.positional.count == 1, let timesArg = args.options["times"], let outDir = args.options["out"] else { fail(usage) }
        let times = timesArg.split(separator: ",").compactMap { Double($0) }
        let source = try await FrameSource(url: URL(fileURLWithPath: args.positional[0]))
        print("source: \(Int(source.size.width))x\(Int(source.size.height)) @ \(source.frameRate) fps, \(source.duration) s")
        var images = try await source.frames(at: times)
        if wantsFitFill(args) {
            guard let aspect = args.double("aspect"), let fill = fitFillOption(args, aspect: aspect) else {
                fail("frames: --mode fit-blur / --fill-params need --aspect")
            }
            var recipe = WallpaperRecipe(sourceTimes: times, aspect: aspect)
            recipe.fitFill = fill
            let plan = recipe.reframePlan(sourceSize: source.size)
            let renderer = try FitFillRenderer(fill: fill, crop: plan.cropRect, canvas: .init(width: plan.coverSize.width, height: plan.coverSize.height))
            let a = renderer.art
            print("canvas \(plan.coverSize.width)x\(plan.coverSize.height), picture \(a.width)x\(a.height) at (\(a.x),\(a.y)), "
                  + String(format: "largest blur sigma %.0f px in %d layers", renderer.maxSigma, renderer.layerCount))
            images = try images.map { try renderer.render($0) }
        }
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        for (i, var img) in images.enumerated() {
            if let s = args.options["size"] {
                let (w, h) = parseSize(s)
                img = try img.resized(width: w, height: h)
            }
            var space = CGColorSpace(name: CGColorSpace.sRGB)!
            if args.flags.contains("p3") {
                ColorPipeline.convertSRGBToDisplayP3(&img)
                space = CGColorSpace(name: CGColorSpace.displayP3)!
            }
            let url = URL(fileURLWithPath: outDir).appendingPathComponent(String(format: "f%02d.png", i))
            try img.writePNG(to: url, colorSpace: space)
            images[i] = img
        }
        print("wrote \(images.count) frames to \(outDir)")

    case "encode":
        guard args.positional.count == 2 else { fail(usage) }
        let dir = URL(fileURLWithPath: args.positional[0])
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".png") }.sorted()
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let imgs = try files.map { try RGB16Image(contentsOf: dir.appendingPathComponent($0), assumedColorSpace: p3) }
        guard !imgs.isEmpty else { fail("no .png frames in \(dir.path)") }
        let seq = Array(repeating: imgs.first!, count: WallpaperRecipe.defaultLeadFrames) + imgs
            + Array(repeating: imgs.last!, count: WallpaperRecipe.defaultTailFrames)
        try await HEVCWriter.write(frames: seq, settings: .init(width: imgs[0].width, height: imgs[0].height), to: URL(fileURLWithPath: args.positional[1]))
        print("wrote \(args.positional[1]), colr: \(String(describing: try HEVCWriter.readColorTag(of: URL(fileURLWithPath: args.positional[1]))))")

    case "plan":
        guard args.positional.count == 1, let start = args.double("start"), let end = args.double("end") else { fail(usage) }
        let source = try await FrameSource(url: URL(fileURLWithPath: args.positional[0]))
        let times = try await planTimes(source, start: start, end: end)
        print(times.map { String(format: "%.4f", $0) }.joined(separator: ","))

    case "check":
        guard args.positional.count == 1, let timesArg = args.options["times"] else { fail(usage) }
        let source = try await FrameSource(url: URL(fileURLWithPath: args.positional[0]))
        let frames = try await source.frames(at: timesArg.split(separator: ",").compactMap { Double($0) },
                                             width: args.options["width"].flatMap(Int.init))
        let r = try WindowAnalysis.analyze(frames: frames)
        print("steps \(r.stepDiffs.map { String(format: "%.1f", $0) }.joined(separator: " "))   reversal \(String(format: "%.1f", r.reversalMean))")
        for f in r.findings { print("  \(f.severity == .error ? "ERROR" : "warning"): \(f.message)") }

    case "inspect":
        // what a device round needs to compare packages that did and did not enable motion (11-11 rounds R1-R4)
        guard args.positional.count == 1 else { fail(usage) }
        let pkg = URL(fileURLWithPath: args.positional[0])
        guard let movName = try FileManager.default.contentsOfDirectory(atPath: pkg.path).first(where: { $0.hasSuffix(".mov") })
        else { fail("no .mov in \(pkg.path)") }
        let mov = pkg.appendingPathComponent(movName)
        let source = try await FrameSource(url: mov)
        let fps = 30.0, lead = WallpaperRecipe.defaultLeadFrames, count = 11
        let frames = try await source.frames(at: (0..<count).map { (Double(lead + $0) + 0.25) / fps },
                                             width: args.options["width"].flatMap(Int.init))
        let cover = frames.last!
        let steps = zip(frames.dropFirst(), frames).map { $0.meanAbsDiff($1) }
        let dist = frames.map { $0.meanAbsDiff(cover) }
        let bytes = (try FileManager.default.attributesOfItem(atPath: mov.path)[.size] as? NSNumber)?.doubleValue ?? 0
        let maxFrame = try HEVCWriter.maxFrameBytes(of: mov) ?? 0
        print("\(pkg.lastPathComponent)  \(Int(source.size.width))x\(Int(source.size.height))  "
              + String(format: "%.1f Mbps  largest frame %d KB", bytes * 8 / source.duration / 1e6, maxFrame / 1024))
        print("  steps         " + steps.map { String(format: "%5.1f", $0) }.joined())
        print("  dist to cover " + dist.dropLast().map { String(format: "%5.1f", $0) }.joined())

    case "proxy":
        guard args.positional.count == 2 else { fail(usage) }
        let source = try await FrameSource(url: URL(fileURLWithPath: args.positional[0]))
        let t0 = Date()
        try await ProxyMaker.make(from: source, to: URL(fileURLWithPath: args.positional[1]))
        print(String(format: "editing copy in %.1f s (worth it: %@)", Date().timeIntervalSince(t0), await ProxyMaker.isWorthIt(source) ? "yes" : "no"))

    case "build":
        guard args.positional.count == 1, let aspect = args.double("aspect"),
              let name = args.options["name"], let outDir = args.options["out"] else { fail(usage) }
        let source = try await FrameSource(url: URL(fileURLWithPath: args.positional[0]))
        if let p = args.options["proxy"] { source.proxy = try await FrameSource(url: URL(fileURLWithPath: p)) }
        var recipe = WallpaperRecipe(sourceTimes: [], aspect: aspect)
        if let m = args.options["mode"], m != "fit-blur" { guard let mode = ReframeMode(rawValue: m) else { fail("--mode squeeze|crop|fit-blur") }; recipe.mode = mode }
        recipe.fitFill = fitFillOption(args, aspect: aspect)
        if let l = args.options["max-long-side"] {
            guard let n = Int(l), n >= 16 else { fail("--max-long-side N (a whole number of pixels)") }
            recipe.maxVideoLongSide = n
        }
        if let raw = args.options["cover-quality"] {
            guard let q = Double(raw), q > 0, q <= 1 else { fail("--cover-quality Q (0 < Q <= 1)") }
            recipe.coverQuality = q
        }
        if let f = args.options["focus"] {
            let v = f.split(separator: ",").compactMap { Double($0) }
            guard v.count == 2 else { fail("--focus X,Y") }
            recipe.focus = CGPoint(x: v[0], y: v[1])
        }
        if let a = args.options["area"] {
            let v = a.split(separator: ",").compactMap { Double($0) }
            guard v.count == 4 else { fail("--area X,Y,W,H (fractions of the picture)") }
            recipe.area = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
        }
        let direction: PlayDirection = args.flags.contains("reverse") ? .reverse : .forward
        if let timesArg = args.options["times"] {
            if direction == .reverse { fail("--reverse plans the frames: use it with --range or --cover, --times are already in playback order") }
            recipe.sourceTimes = timesArg.split(separator: ",").compactMap { Double($0) }
            if args.flags.contains("app-blend") {
                // the App's tail mixing on given times (to rebuild an App export from its times, 11-11 R7-1)
                let crop = recipe.reframePlan(sourceSize: source.size).cropFraction(of: source.size)
                let frames = try await WindowPlanner.windowFrames(source: source, times: recipe.sourceTimes, crop: crop)
                recipe.coverBlend = TailBlend.alphas(window: frames, allowed: SegmentPlanner.tailTargets(frames))
                print("  blend toward cover: " + recipe.coverBlend.map { String(format: "%.2f", $0) }.joined(separator: " "))
            }
        } else if args.options["range"] != nil || args.options["cover"] != nil {
            // v[0] = where the animation starts, v[1] = the cover (reverse: the start is after the cover)
            let v: [Double]
            if let range = args.options["range"] {
                let r = range.split(separator: ",").compactMap { Double($0) }
                guard r.count == 2 else { fail("--range S,E") }
                v = direction == .forward ? r : [r[1], r[0]]
            } else {
                guard let c = args.double("cover"), let l = args.double("span"), l > 0 else { fail("--cover C --span L (seconds, L > 0)") }
                v = [direction == .forward ? c - l : c + l, c]
            }
            if direction == .reverse {
                print(String(format: "  reverse: cover %.3f, frames from %.3f back to it", v[1], v[0]))
            }
            // planned on the part that ends up on the wallpaper
            let crop = recipe.reframePlan(sourceSize: source.size).cropFraction(of: source.size)
            switch args.options["path"] ?? "now" {
            case "now":
                recipe.sourceTimes = direction == .forward ? try await planTimes(source, start: v[0], end: v[1], crop: crop)
                    : try await WindowPlanner.plan(source: source, start: v[0], end: v[1], crop: crop, direction: direction)
            case "even":
                recipe.sourceTimes = try PathPlanner.even(start: v[0], end: v[1], direction: direction)
            case "even-blend":
                recipe.sourceTimes = try PathPlanner.even(start: v[0], end: v[1], direction: direction)
            case "app", "app-smooth":
                // the App's planner: whole range, tail pulled onto the cover; app-smooth ignores S and starts at the
                // smoothest start for the cover E
                var start = v[0]
                if args.options["path"] == "app-smooth" {
                    let t0 = Date()
                    start = try await SegmentPlanner.smoothestStart(source: source, cover: v[1], crop: crop, direction: direction)
                    print(String(format: "  smoothest start %.3f (%.1f s %@) in %.1f s", start, abs(v[1] - start),
                                 direction == .forward ? "back" : "after", Date().timeIntervalSince(t0)))
                }
                let plan = try await SegmentPlanner.plan(source: source, start: start, cover: v[1], crop: crop, direction: direction)
                recipe.sourceTimes = plan.times
                recipe.coverBlend = plan.blend
                print("  feel \(plan.feel)  max step \(String(format: "%.1f", plan.maxStep))"
                      + (plan.blend.contains { $0 > 0 } ? "  blend " + plan.blend.map { String(format: "%.2f", $0) }.joined(separator: " ") : ""))
                print("  times " + plan.times.map { String(format: "%.4f", $0) }.joined(separator: " "))
                if args.flags.contains("bands") {
                    // the App's colour bar under the start row, as seconds before the cover
                    for b in try await SegmentPlanner.feelBands(source: source, cover: v[1], crop: crop, direction: direction) {
                        print(direction == .forward
                              ? String(format: "  bar %6.2f - %6.2f s back  ", v[1] - b.to, v[1] - b.from) + "\(b.feel)"
                              : String(format: "  bar %6.2f - %6.2f s after  ", b.from - v[1], b.to - v[1]) + "\(b.feel)")
                    }
                }
            default:
                fail("--path now|even|even-blend|app|app-smooth")
            }
            if args.options["path"]?.hasPrefix("app") == true {
                // blend already planned
            } else if let profile = args.options["blend-profile"] {
                let frames = try await WindowPlanner.windowFrames(source: source, times: recipe.sourceTimes, crop: crop)
                recipe.coverBlend = TailBlend.alphas(window: frames, allowed: profile.split(separator: ",").compactMap { Double($0) })
                print("  blend toward cover: " + recipe.coverBlend.map { String(format: "%.2f", $0) }.joined(separator: " "))
            } else if args.options["path"] == "even-blend" || args.flags.contains("blend") {
                let frames = try await WindowPlanner.windowFrames(source: source, times: recipe.sourceTimes, crop: crop)
                recipe.coverBlend = TailBlend.alphas(window: frames, lastStepTarget: args.double("last-step") ?? TailBlend.lastStepTarget)
                print("  blend toward cover: " + recipe.coverBlend.map { String(format: "%.2f", $0) }.joined(separator: " "))
            }
            print("  planned times: " + recipe.sourceTimes.map { String(format: "%.3f", $0) }.joined(separator: ","))
            let planned = try await WindowPlanner.measure(source: source, times: recipe.sourceTimes, crop: crop, blend: recipe.coverBlend)
            print("  steps (planner's measure): \(planned.stepDiffs.map { String(format: "%.1f", $0) }.joined(separator: " "))   reversal \(String(format: "%.1f", planned.reversalMean))")
        } else { fail(usage) }
        if let q = args.double("quality") { recipe.videoQuality = q }
        if let m = args.double("max-mbps") { recipe.maxVideoBitrate = m * 1e6 }
        if let kb = args.double("max-frame-kb") { guard kb > 0 else { fail("--max-frame-kb KB (> 0)") }; recipe.maxFrameBytes = Int(kb * 1024) }
        if let z = args.double("video-zoom") { guard z >= 1, z < 1.05 else { fail("--video-zoom 1...1.05") }; recipe.videoZoom = z }
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let result = try await WallpaperBuilder.build(source: source, recipe: recipe, name: name, outputDirectory: URL(fileURLWithPath: outDir)) {
            print("  \($0)")
        }
        let steps = result.report.stepDiffs.map { String(format: "%.1f", $0) }.joined(separator: " ")
        let before = result.reportBeforeEncoding.stepDiffs.map { String(format: "%.1f", $0) }.joined(separator: " ")
        print("  steps (exported video): \(steps)   reversal \(String(format: "%.1f", result.report.reversalMean))")
        print("  steps (before encoding): \(before)   reversal \(String(format: "%.1f", result.reportBeforeEncoding.reversalMean))")
        for f in result.report.findings { print("  \(f.severity == .error ? "ERROR" : "warning"): \(f.message)") }
        print(String(format: "  video bitrate %.1f Mbps, largest frame %d KB, at quality %.2f", result.videoBitrate / 1e6,
                     result.maxFrameBytes / 1024, result.videoQuality))
        print("wrote \(result.packageURL.path)  video \(result.videoSize.width)x\(result.videoSize.height)  cover \(result.coverSize.width)x\(result.coverSize.height)  still-image-time \(result.stillImageTime)s")

    case "cover":
        guard args.positional.count == 2 else { fail(usage) }
        var img = try RGB16Image(contentsOf: URL(fileURLWithPath: args.positional[0]), assumedColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        ColorPipeline.convertSRGBToDisplayP3(&img)
        try CoverWriter.writeHEIC(img, assetIdentifier: UUID().uuidString, to: URL(fileURLWithPath: args.positional[1]))
        print("wrote \(args.positional[1]) \(img.width)x\(img.height)")


    default:
        fail(usage)
    }
} catch {
    fail("\(error)")
}
