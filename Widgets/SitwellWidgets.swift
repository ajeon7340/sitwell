import WidgetKit
import SwiftUI
import ActivityKit

@main
struct SitwellWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PostureSessionActivityWidget()
    }
}

// The widget extension can't see the app's Theme, so the status colors are restated as
// bright-on-dark variants: island and Lock Screen sit on near-black, where the in-app
// shades (tuned for white cards) go muddy.
private let goodOnDark = Color(red: 0xB5 / 255, green: 0xCF / 255, blue: 0x9C / 255)   // sage, lifted
private let slouchOnDark = Color(red: 0xF0 / 255, green: 0xA0 / 255, blue: 0x7E / 255)  // clay, lifted
/// Lock Screen card: Sitwell's deep otter brown.
private let inkCard = Color(red: 0x4A / 255, green: 0x38 / 255, blue: 0x2E / 255)

private func statusColor(isSlouching: Bool) -> Color {
    isSlouching ? slouchOnDark : goodOnDark
}

/// Your companion's head, muted while you slouch (the app's motion is in the full rig;
/// the island just needs a recognizable face).
private struct AvatarIcon: View {
    let avatar: Avatar
    let isSlouching: Bool

    var body: some View {
        OtterHeadView(avatar: avatar, sleeping: false)
            .saturation(isSlouching ? 0.85 : 1)
    }
}

/// The compact-trailing posture light: green check while sitting tall, flipping to an
/// orange warning the moment a slouch registers.
private struct StatusIndicator: View {
    let isSlouching: Bool
    var body: some View {
        Image(systemName: isSlouching ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(statusColor(isSlouching: isSlouching))
            .frame(maxHeight: .infinity, alignment: .center)
            .contentTransition(.symbolEffect(.replace))
    }
}

/// The posture session in the Dynamic Island (compact/expanded/minimal) and as a Lock
/// Screen banner. Rendering only — all state arrives via `PostureActivityAttributes`.
struct PostureSessionActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PostureActivityAttributes.self) { context in
            LockScreenPostureView(context: context)
                .activityBackgroundTint(inkCard.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.state.isSlouching ? "Sit tall" : "Great posture")
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    } icon: {
                        AvatarIcon(avatar: context.attributes.avatar, isSlouching: context.state.isSlouching)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Label("\(context.state.goodMinutes) min", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(goodOnDark)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.isSlouching
                             ? "Lift your head and lengthen your back"
                             : "Sitting well. Keep it up.")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text(context.attributes.sessionStart, style: .timer)
                            .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(maxWidth: 50)
                    }
                }
            } compactLeading: {
                AvatarIcon(avatar: context.attributes.avatar, isSlouching: context.state.isSlouching)
                    .frame(maxHeight: .infinity)
            } compactTrailing: {
                StatusIndicator(isSlouching: context.state.isSlouching)
            } minimal: {
                AvatarIcon(avatar: context.attributes.avatar, isSlouching: context.state.isSlouching)
                    .frame(maxHeight: .infinity)
            }
            .keylineTint(statusColor(isSlouching: context.state.isSlouching))
        }
    }
}

/// Lock Screen / notification-area presentation of the same activity.
private struct LockScreenPostureView: View {
    let context: ActivityViewContext<PostureActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            AvatarIcon(avatar: context.attributes.avatar, isSlouching: context.state.isSlouching)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.state.isSlouching ? "Sit tall" : "Great posture")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text("\(context.state.goodMinutes) min of good posture this session")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
            }
            Spacer()
            Text(context.attributes.sessionStart, style: .timer)
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(statusColor(isSlouching: context.state.isSlouching))
                .frame(maxWidth: 56)
        }
        .padding(14)
    }
}
