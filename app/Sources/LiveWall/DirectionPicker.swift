import LiveWallCore
import SwiftUI

/// 正放 / 倒放 over the same stretch as two small previews playing side by side (user 12-01 picked 「并排挑」), each
/// from the stretch's one end to the cover on the other. Both show the shown plan's 11 pictures, one in order and one
/// backwards, so the second costs no decoding; the frames each direction really picks differ a little near its cover,
/// and choosing it plans those.
struct DirectionPicker: View {
    @Bindable var project: Project
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            tile(.forward, title: "正放")
            tile(.reverse, title: "倒放")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("播放方向")
    }

    private func pictures(_ direction: PlayDirection) -> [CGImage] {
        direction == project.shownDirection ? project.frames : project.frames.reversed()
    }

    /// 「0:03.1 → 0:03.6」: from where this direction starts to the cover it stops on.
    private func stretch(_ direction: PlayDirection) -> String {
        var clip = project.clip
        clip.direction = direction
        return "\(Project.clock(clip.start)) → \(Project.clock(clip.cover))"
    }

    private func tile(_ direction: PlayDirection, title: String) -> some View {
        let selected = project.clip.direction == direction
        return Button {
            project.setDirection(direction)
        } label: {
            // like the 完整 / 铺满 pictures above: no card, the selection is a ring around the picture
            VStack(spacing: 6) {
                LoopingPictures(images: pictures(direction), aspect: project.aspect,
                                moving: !reduceMotion && !SnapshotHook.scripted)
                    .frame(maxHeight: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : .white.opacity(0.12), lineWidth: selected ? 3 : 1))
                VStack(spacing: 1) {
                    Text(title).font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                    Text(stretch(direction)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(direction == .forward ? "正放：从这一段的开头播到末尾，停在末尾那一帧" : "倒放：从这一段的末尾倒着播到开头，停在开头那一帧")
        .accessibilityLabel(title)
        .accessibilityValue(stretch(direction))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The animation's pictures over and over: the 10 steps in about the lock screen's 0.75 s, then a rest on the cover.
private struct LoopingPictures: View {
    let images: [CGImage]
    let aspect: Double
    let moving: Bool

    private static let step = 0.075
    /// Steps per round: 10 moving, the rest on the cover.
    private static let round = 22

    var body: some View {
        TimelineView(.periodic(from: .now, by: moving ? Self.step : 3600)) { context in
            if let image = image(at: context.date) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(aspect, contentMode: .fit)
            } else {
                Rectangle().fill(.white.opacity(0.07)).aspectRatio(aspect, contentMode: .fit)
            }
        }
    }

    private func image(at date: Date) -> CGImage? {
        guard !images.isEmpty else { return nil }
        guard moving else { return images.last }
        let k = Int((date.timeIntervalSinceReferenceDate / Self.step).rounded()) % Self.round
        return images[min(images.count - 1, k)]
    }
}
