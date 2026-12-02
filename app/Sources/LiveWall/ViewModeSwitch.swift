import AppKit
import SwiftUI

/// 视频 / 壁纸, over the canvas, in the order people work (user 12-01: 「视频tab放第一个，锁屏放第二个」; 12-02: 「保留之前的视频
/// 吧，另一个改成壁纸」). The first is where the video is trimmed and framed, the second the wallpaper as the lock screen
/// shows it. On macOS 27
/// this is AppKit's segmented control with the `tabs` role: the system's switch whose selection slides and stretches
/// across (Xcode's navigator/inspector switch). SwiftUI's segmented `Picker` has no such role and its selection jumps.
/// Older systems get the plain segmented `Picker`.
struct ViewModeSwitch: View {
    @Binding var selection: Project.ViewMode

    var body: some View {
        if #available(macOS 27, *) {
            // SwiftUI hands its own control size to the AppKit control: set it here, or it comes out small and square
            TabsSegmentedControl(selection: $selection).controlSize(.extraLarge).fixedSize()
        } else {
            Picker("显示", selection: $selection) {
                Text("视频").tag(Project.ViewMode.source)
                Text("壁纸").tag(Project.ViewMode.lockScreen)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.large)
            .fixedSize()
        }
    }
}

@available(macOS 27, *)
private struct TabsSegmentedControl: NSViewRepresentable {
    @Binding var selection: Project.ViewMode

    private static let modes: [Project.ViewMode] = [.source, .lockScreen]

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: ["视频", "壁纸"], trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.role = .tabs
        control.controlSize = .extraLarge
        control.setAccessibilityLabel("显示")
        control.selectedSegment = Self.modes.firstIndex(of: selection) ?? 0
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        let index = Self.modes.firstIndex(of: selection) ?? 0
        // changed elsewhere (menu, ⌘1/⌘2, dragging in the trim bar): slide there like a click would
        if control.selectedSegment != index { Self.slide(control, to: index) }
    }

    /// The slide only runs inside an animation group that allows implicit animation: through `animator()` alone, or
    /// from SwiftUI's own animation transaction, the selection jumps (measured in a window recording).
    static func slide(_ control: NSSegmentedControl, to index: Int) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { control.selectedSegment = index; return }
        NSAnimationContext.runAnimationGroup { context in
            context.allowsImplicitAnimation = true
            control.animator().selectedSegment = index
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator: NSObject {
        var selection: Binding<Project.ViewMode>
        init(selection: Binding<Project.ViewMode>) { self.selection = selection }

        /// A click slides by itself (with the real SDK recorded in the binary; see build-app.sh).
        @MainActor @objc func changed(_ sender: NSSegmentedControl) {
            selection.wrappedValue = TabsSegmentedControl.modes[max(0, sender.selectedSegment)]
        }
    }
}
