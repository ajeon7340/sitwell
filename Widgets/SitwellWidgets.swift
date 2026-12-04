import WidgetKit
import SwiftUI
import ActivityKit

@main
struct SitwellWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PostureSessionActivityWidget()
    }
}

private let goodOnDark = Color(red: 0xB5 / 255, green: 0xCF / 255, blue: 0x9C / 255)
private let slouchOnDark = Color(red: 0xF0 / 255, green: 0xA0 / 255, blue: 0x7E / 255)
private let inkCard = Color(red: 0x4A / 255, green: 0x38 / 255, blue: 0x2E / 255)

private extension ActivityViewContext where Attributes == PostureActivityAttributes {
    var postureLabel: String {
        if isStale { return "Open Sitwell to check tracking" }
        switch state.posture {
        case .calibrating: return "Calibrating"
        case .upright: return "Sitting tall"
        case .slouching: return "Sit tall"
        }
    }

    var statusColor: Color {
        if isStale { return .white.opacity(0.68) }
        switch state.posture {
        case .calibrating: return .white.opacity(0.85)
        case .upright: return goodOnDark
        case .slouching: return slouchOnDark
        }
    }

    var statusSymbol: String {
        if isStale { return "clock.badge.exclamationmark" }
        switch state.posture {
        case .calibrating: return "scope"
        case .upright: return "checkmark.circle.fill"
        case .slouching: return "exclamationmark.circle.fill"
        }
    }
}

private struct AvatarIcon: View {
    let avatar: Avatar

    var body: some View {
        Image(avatar.headImage)
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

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
                        Text(context.postureLabel)
                            .font(.system(size: 14, weight: .heavy, design: .rounded))
                    } icon: {
                        AvatarIcon(avatar: context.attributes.avatar)
                            .frame(width: 26, height: 26)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale {
                        Text(context.attributes.sessionStart, style: .timer)
                            .monospacedDigit()
                            .frame(maxWidth: 56)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale {
                        Text("\(context.state.goodMinutes) min upright")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(goodOnDark)
                    }
                }
            } compactLeading: {
                AvatarIcon(avatar: context.attributes.avatar)
                    .frame(width: 21, height: 21)
            } compactTrailing: {
                Image(systemName: context.statusSymbol)
                    .foregroundStyle(context.statusColor)
                    .accessibilityLabel(context.postureLabel)
            } minimal: {
                Image(systemName: context.statusSymbol)
                    .foregroundStyle(context.statusColor)
                    .accessibilityLabel(context.postureLabel)
            }
            .keylineTint(context.statusColor)
        }
    }
}

private struct LockScreenPostureView: View {
    let context: ActivityViewContext<PostureActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            AvatarIcon(avatar: context.attributes.avatar)
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(context.isStale ? "Sitwell" : "Tracking posture")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                Text(context.postureLabel)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(context.statusColor)
            }
            Spacer(minLength: 8)
            if !context.isStale {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(context.attributes.sessionStart, style: .timer)
                        .font(.system(.headline, design: .rounded, weight: .bold).monospacedDigit())
                        .frame(maxWidth: 65)
                    Text("\(context.state.goodMinutes) min upright")
                        .font(.system(.caption2, design: .rounded, weight: .medium))
                }
                .foregroundStyle(.white)
            }
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}
