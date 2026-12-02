import LiveWallCore
import SharedUI
import SwiftUI

/// 完整 / 铺满 / 模糊补边 as small pictures of what each does to this video on this screen, instead of words.
struct FitPicker: View {
    @Bindable var project: Project

    var body: some View {
        HStack(spacing: 10) {
            tile(.squeeze, title: "完整", caption: squeezeCaption)
            tile(.crop, title: "铺满", caption: sourceAspect > project.aspect ? "裁掉左右两边" : "裁掉上下两边")
            tile(.blurFill, title: "模糊补边", caption: "整幅画面不裁不变形，空处用它自己模糊后补上")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("画面")
    }

    private var squeezeCaption: String {
        let d = project.squeezeDistortion
        if d.amount < 0.03 { return "保留全部画面" }
        return "画面会被\(d.horizontal ? "挤窄" : "压扁") \(Int((d.amount * 100).rounded()))%"
    }

    /// The source picture at the cover, as it is (not reframed).
    private var still: CGImage? {
        let strip = project.filmstrip
        guard !strip.isEmpty, project.duration > 0 else { return nil }
        let i = Int((project.clip.cover / project.duration * Double(strip.count - 1)).rounded())
        let image = strip[min(max(0, i), strip.count - 1)]
        // only the kept part (the crop box), like the wallpaper
        let kept = Reframe.areaRect(project.area, in: CGSize(width: image.width, height: image.height))
        return image.cropping(to: kept) ?? image
    }

    /// The picture says what each does; the words stay in the tooltip and for VoiceOver.
    private func tile(_ fit: Project.Fit, title: String, caption: String) -> some View {
        let selected = project.fit == fit
        return Button {
            project.fit = fit
        } label: {
            // like the Appearance choices in System Settings: no card, the selection is a ring around the picture
            VStack(spacing: 6) {
                Group {
                    if fit == .blurFill {
                        BlurFillDemo(image: still, picture: project.areaSize ?? CGSize(width: sourceAspect, height: 1),
                                     screenAspect: project.aspect, preview: project.fillPreview, selected: selected,
                                     accent: .accentColor, playsOnHover: !SnapshotHook.scripted)
                    } else {
                        FitDemo(mode: fit == .crop ? .crop : .squeeze, image: still, sourceAspect: sourceAspect,
                                screenAspect: project.aspect, focus: CGPoint(x: project.focusX, y: project.focusY),
                                selected: selected, accent: .accentColor, playsOnHover: !SnapshotHook.scripted)
                    }
                }
                .frame(height: 72)
                Text(title).font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(fit == .crop ? "铺满：\(caption)。切到「视频」可以拖动取景框" : "\(title)：\(caption)")
        .accessibilityLabel(title)
        .accessibilityValue(caption)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sourceAspect: Double {
        guard let s = project.areaSize, s.height > 0 else { return 16.0 / 9.0 }
        return s.width / s.height
    }
}
