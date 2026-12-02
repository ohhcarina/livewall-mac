import AppKit
import SwiftUI

/// Development aid: `LIVEWALL_SNAPSHOT=/path/out.png LiveWall <video>` writes a PNG of the app's own window once the
/// preview is ready and quits. It renders the window's views directly, so no screen recording permission is needed and
/// nothing outside the window is captured. `LIVEWALL_EXPORT=/dir` additionally exports `app-export.pvt` (or
/// `$LIVEWALL_EXPORT_NAME.pvt`) there first (`LIVEWALL_EXPORT=temp` runs the app's own flow into the temporary folder) (alone,
/// without a snapshot path, it exports and leaves the window open on the finished-export sheet). `LIVEWALL_EXPORT=ask`
/// instead sends what ⌘E sends, so the whole route a person takes runs, the 「仍然导出」 question for a jumpy clip
/// included (the sheet's progress state is short; a debug build, whose pixel loops are slow, holds it for seconds).
@MainActor
enum SnapshotHook {
    static var outputPath: String? { ProcessInfo.processInfo.environment["LIVEWALL_SNAPSHOT"] }

    /// Started in a `LIVEWALL_STATE`: the pointer is wherever the person left it, so hover effects are ignored and
    /// the window looks the same in every capture.
    static let scripted = ProcessInfo.processInfo.environment["LIVEWALL_STATE"] != nil

    static func run(project: Project) async {
        // `LIVEWALL_DRAG=4` drags the cover on the lock screen that many times, each once the picture for the last one is
        // up (the calls the trim bar makes, 240 pointer moves in 4 s, back and forth), and says on stderr how each went:
        // how long the moves took (over 4 s: the main thread could not keep up) and how many pictures reached the
        // preview, and when the picture, the editing copy and a search for the smoothest start arrived. 11-19: a build
        // nobody had dragged in showed no picture from the second drag on.
        let rounds = ProcessInfo.processInfo.environment["LIVEWALL_DRAG"].flatMap({ Int($0) })
        let launch = Date()
        func say(_ text: String) {
            FileHandle.standardError.write(Data(String(format: "[%6.1f s] %@\n", Date().timeIntervalSince(launch), text).utf8))
        }
        // what arrives when, from the start: `LIVEWALL_STATE=find` searches before any drag begins
        if rounds != nil {
            Task { @MainActor in
                var picture = false, copy = false, searching = false
                var lastFailure: String?
                while true {
                    let p = !project.answersAreStale && project.planIsCurrent, c = project.exactPlayer != nil
                    if p != picture {
                        picture = p
                        if p { say(String(format: "picture up (%.2f s, %@)", project.span, project.clip.direction.rawValue)) }
                    }
                    if c != copy { copy = c; if c { say("editing copy in use") } }
                    if (project.searching != nil) != searching {
                        searching.toggle()
                        say(searching ? "search started" : String(format: "search done (smoothest %@)",
                            project.smoothStart.map { String(format: "%.2f s from the cover", abs(project.clip.cover - $0)) } ?? "none"))
                    }
                    if let failed = project.planFailed, failed != lastFailure { lastFailure = failed; say("plan failed: \(failed)") }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        // `LIVEWALL_STATE=source,crop,frame` starts in that state (to look at screens that need clicks to reach);
        // `trim` keeps the middle half in 视频 (`source` alone is the view a video opens on), `lock` and any state without those two start on 壁纸, `preview` clicks the start row (both through the calls the views make)
        if let state = ProcessInfo.processInfo.environment["LIVEWALL_STATE"]?.split(separator: ","), !state.isEmpty {
            for _ in 0..<40 where project.source == nil || project.phase == .loading { try? await Task.sleep(nanoseconds: 250_000_000) }
            // a video now opens on 视频 (12-02); every state that was made for the lock screen still starts there
            if state.contains("source") || state.contains("trim") { project.viewMode = .source } else { project.viewMode = .lockScreen }
            // the screen: Duo inner, Face ID iPhone, home-button iPhone (kept in this app's defaults like a pick would be)
            if state.contains("duo") { project.preset = .duo }
            if state.contains("iphone") { project.preset = .iphone }
            if state.contains("se") { project.preset = .iphoneSE }
            if state.contains("trim") {                      // 裁剪视频 with the middle half kept (the handles' calls)
                let d = project.duration
                project.viewMode = .source
                project.beginEdit()
                project.changeTrim { $0.trimStart(to: d / 4); $0.trimEnd(to: d * 3 / 4) }
                project.endEdit("裁剪视频")
                project.seek(to: d / 2)
            }
            if state.contains("crop") { project.mode = .crop }
            if state.contains("blur") { project.fit = .blurFill }
            if state.contains("frame") {                     // as if frame 4 was clicked in the trim bar
                for _ in 0..<80 where project.times.count < 4 { try? await Task.sleep(nanoseconds: 250_000_000) }
                project.showFrameDetails(3)
            }
            if state.contains("reverse") {                   // the same stretch played backwards
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
                project.setDirection(.reverse)
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
            }
            if state.contains("find") {                      // 「找最顺的起点」 pressed, and its answer in
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
                project.findSmoothestStart()
                for _ in 0..<480 where project.searching != nil { try? await Task.sleep(nanoseconds: 250_000_000) }
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
            }
            if state.contains("far") {                       // as if the start was dragged 6 s from the cover
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
                project.moveStart(to: project.clip.cover + (project.clip.direction == .forward ? -6 : 6))
                for _ in 0..<40 where project.phase != .ready { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if state.contains("preview") {                   // a click in the start row 1 s past the start, away from the cover
                for _ in 0..<80 where !project.planIsCurrent { try? await Task.sleep(nanoseconds: 250_000_000) }
                project.viewMode = .lockScreen
                project.preview(at: project.clip.start + (project.clip.direction == .forward ? -1 : 1))
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if state.contains("fit") {                       // for recording: switch 完整/铺满 every 3 s, 4 times
                for _ in 0..<240 where project.filmstrip.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                for _ in 0..<4 {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    project.mode = project.mode == .crop ? .squeeze : .crop
                }
            }
            if state.contains("wake") {                      // for recording the window: wake the preview every 4 s once
                for _ in 0..<240 where project.phase != .ready || project.frames.isEmpty || project.filmstrip.isEmpty {
                    try? await Task.sleep(nanoseconds: 250_000_000)       // everything loaded, so only the preview moves
                }
                for _ in 0..<4 {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    project.wake()
                }
            }
        }
        if let rounds {
            // the drag goes through the lock screen's timeline, and a video now opens on 视频 (12-02): without a
            // `LIVEWALL_STATE` to say where, go to 壁纸 first
            if ProcessInfo.processInfo.environment["LIVEWALL_STATE"] == nil {
                for _ in 0..<1200 where project.source == nil || project.phase == .loading { try? await Task.sleep(for: .milliseconds(50)) }
                project.viewMode = .lockScreen
            }
            for round in 0..<rounds {
                for _ in 0..<1200 where project.source == nil || !project.planIsCurrent || project.answersAreStale {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                try? await Task.sleep(for: .seconds(2))
                let began = Date(), span = project.span, onCopy = project.exactPlayer != nil
                var pictures = 0, last = project.scrubFrame
                // `LIVEWALL_DRAG_WHAT=start`: the start handle instead, out to 3, 9, 3, 9 ... s from the cover
                let start = ProcessInfo.processInfo.environment["LIVEWALL_DRAG_WHAT"] == "start"
                let away = (project.clip.direction == .forward ? -1.0 : 1.0) * (round % 2 == 0 ? 3 : 9)
                let from = project.clip.start, to = min(max(0, project.clip.cover + away), project.duration)
                project.pause()
                project.beginEdit()
                for k in 0..<240 {
                    if start {
                        project.moveStart(to: from + (to - from) * Double(k + 1) / 240)
                        project.scrub(at: project.clip.start)
                    } else {
                        project.moveCover(to: project.clip.cover + (round % 2 == 0 ? -0.05 : 0.03), keeping: span)
                        project.scrub(at: project.clip.cover)
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                    if project.scrubFrame !== last { pictures += 1; last = project.scrubFrame }
                }
                say(String(format: "drag %d (%@) on the %@: 240 moves in %.1f s, %d pictures", round + 1, start ? "start" : "cover",
                           onCopy ? "copy" : "original", Date().timeIntervalSince(began), pictures))
                // held still a moment before letting go, as people do (`LIVEWALL_DRAG_REST` ms, default 0)
                if let rest = ProcessInfo.processInfo.environment["LIVEWALL_DRAG_REST"].flatMap({ Int($0) }) {
                    try? await Task.sleep(for: .milliseconds(rest))
                }
                project.endScrub(keepPicture: !start)
                project.endEdit(start ? "调整起点" : "调整封面")
            }
        }
        let exportDir = ProcessInfo.processInfo.environment["LIVEWALL_EXPORT"]
        guard outputPath != nil || exportDir != nil else { return }
        for _ in 0..<240 {                                   // up to 60 s for the source to load and the preview to build
            try? await Task.sleep(nanoseconds: 250_000_000)
            if project.phase == .ready, !project.frames.isEmpty { break }
        }
        if let dir = exportDir {                             // also run the export, to check the whole flow
            let name = ProcessInfo.processInfo.environment["LIVEWALL_EXPORT_NAME"] ?? "app-export"
            if dir == "temp" { project.exportToTemporaryFolder() }      // the app's own flow: render first, pick a place after
            else if dir == "ask" { NotificationCenter.default.post(name: .exportWallpaper, object: nil) }     // as ⌘E does
            else { project.export(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).pvt")) }
            for _ in 0..<240 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if project.lastExport != nil { break }
                if case .failed = project.phase { break }
            }
            // what to give `livewall-cli build --path app --range S,E` (plus --reverse when reversed) to make the same package
            say(String(format: "exported %@: range %.9f,%.9f (%@), mode %@, aspect %.9f", project.lastExport?.packageURL.path ?? "nothing",
                       project.clip.lo, project.clip.hi, project.clip.direction.rawValue, project.fit.rawValue, project.aspect))
        }
        guard let path = outputPath else { return }          // export only: leave the window up (its sheet) for a window capture
        try? await Task.sleep(nanoseconds: 1_300_000_000)    // let the lock-screen simulation reach a mid frame
        if let item = project.player?.currentItem {
            print("player item status \(item.status.rawValue) (1 = ready), presentation size \(item.presentationSize)")
        }
        // the content view's superview is the window's frame view: includes the title bar and toolbar
        guard let content = NSApp.windows.first?.contentView, let view = content.superview ?? Optional(content),
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { NSApp.terminate(nil); return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        NSApp.terminate(nil)
    }
}
