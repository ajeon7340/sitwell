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
private let pausedOnDark = Color(red: 0xD8 / 255, green: 0xCE / 255, blue: 0xBF / 255)
private let calibratingOnDark = Color(red: 0xED / 255, green: 0xE4 / 255, blue: 0xD8 / 255)
private let inkCard = Color(red: 0x4A / 255, green: 0x38 / 255, blue: 0x2E / 255)
private let slouchCard = Color(red: 0x5B / 255, green: 0x35 / 255, blue: 0x29 / 255)

private extension ActivityViewContext where Attributes == PostureActivityAttributes {
    var expired: Bool {
        isStale || (state.validUntil ?? .distantPast) <= Date()
    }

    var isNotMeasuring: Bool {
        state.accent(isStale: expired) == .paused
    }

    var isActivelyTracking: Bool {
        !expired && !isNotMeasuring
    }

    /// A posture that stopped being refreshed. It may still be measured, so don't call
    /// it paused: say that the card can't show it.
    var isOutdated: Bool {
        state.accent(isStale: expired) == .outdated
    }

    var isSlouching: Bool {
        state.accent(isStale: expired) == .orange
    }

    var postureLabel: String {
        if isOutdated { return "Posture not shown" }
        switch state.posture {
        case .calibrating: return "Calibrating"
        case .upright: return "Sitting tall"
        case .slouching: return "Leaning forward"
        case .paused: return "Waiting for AirPods"
        case .backgroundOff: return "Tracking paused"
        case .needsSetup: return "Set upright"
        case .inBackground: return "Tracking in background"
        }
    }

    var lockScreenSubtitle: String {
        if isOutdated { return "Open Sitwell to check posture" }
        switch state.posture {
        case .calibrating, .upright, .slouching:
            // SpringBoard may retain the last frame past staleDate.
            guard let updated = state.updatedAt else { return "Open Sitwell to check posture" }
            return "Last update " + updated.formatted(date: .omitted, time: .standard)
        case .paused: return "Open Sitwell if it stays"
        case .backgroundOff: return "Open Sitwell for Focus Sound"
        case .needsSetup: return "Open Sitwell to set posture"
        case .inBackground: return "Open Sitwell to see posture"
        }
    }

    var statusColor: Color {
        switch state.accent(isStale: expired) {
        case .neutral: return calibratingOnDark
        case .green: return goodOnDark
        case .orange: return slouchOnDark
        case .paused: return pausedOnDark
        case .outdated: return pausedOnDark.opacity(0.85)
        }
    }

    var cardTint: Color {
        isSlouching ? slouchCard.opacity(0.94) : inkCard.opacity(0.92)
    }

    var statusSymbol: String {
        if isOutdated { return "eye.slash.fill" }
        switch state.posture {
        case .calibrating, .needsSetup: return "scope"
        case .upright: return "checkmark.circle.fill"
        case .slouching: return "exclamationmark.triangle.fill"
        case .paused, .backgroundOff: return "pause.circle.fill"
        case .inBackground: return "waveform"
        }
    }

    var poseImageName: String {
        state.livePoseImageName(isStale: expired)
    }

    /// Minutes stop moving on a card that can't be updated, so it shows none.
    var showsUprightSummary: Bool {
        state.posture != .inBackground
    }

    var uprightSummary: String {
        "\(state.goodMinutes)\u{00A0}min upright"
    }
}

/// Bound the system-driven count even when the app dies without a callback.
private struct SessionTimer: View {
    let context: ActivityViewContext<PostureActivityAttributes>
    private var start: Date { context.attributes.sessionStart }
    let font: Font

    var body: some View {
        // Widen the template only if the count can reach an hour digit before the card
        // is drawn again, which off screen may be never.
        Text((context.state.validUntil ?? start).timeIntervalSince(start) < 3_600 ? "00:00" : "0:00:00")
            .font(font)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .overlay(alignment: .trailing) {
                Text(timerInterval: start...max(start, context.state.validUntil ?? start), countsDown: false)
                    .font(font)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(.white)
            }
    }
}

private struct CompanionPoseIcon: View {
    let imageName: String
    let accent: Color
    let emphasized: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(emphasized ? 0.22 : 0.14))
                .overlay(Circle().stroke(accent.opacity(0.65), lineWidth: 1.25))
            Image(imageName)
                .resizable()
                .scaledToFit()
                .padding(size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PostureSessionActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PostureActivityAttributes.self) { context in
            LockScreenPostureView(context: context)
                .activityBackgroundTint(context.cardTint)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CompanionPoseIcon(
                        imageName: context.poseImageName,
                        accent: context.statusColor,
                        emphasized: true,
                        size: 46
                    )
                    .padding(.leading, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: context.statusSymbol)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(context.statusColor)
                            Text(context.postureLabel)
                                .font(.system(size: 15, weight: .heavy, design: .rounded))
                                .foregroundStyle(context.statusColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(context.lockScreenSubtitle)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.isActivelyTracking {
                        VStack(alignment: .trailing, spacing: 1) {
                            SessionTimer(context: context,
                                         font: .system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            Text("session")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    } else {
                        Image(systemName: context.statusSymbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(context.statusColor)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        if context.showsUprightSummary {
                            Label(context.uprightSummary, systemImage: "figure.stand")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(context.statusColor)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if context.isSlouching {
                            Text("Straighten up")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(slouchOnDark)
                        } else if !context.isActivelyTracking {
                            Text("Tap to check")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(pausedOnDark)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                CompanionPoseIcon(
                    imageName: context.poseImageName,
                    accent: context.statusColor,
                    emphasized: context.isSlouching,
                    size: 24
                )
            } compactTrailing: {
                Image(systemName: context.statusSymbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(context.statusColor)
                    .accessibilityLabel(context.postureLabel)
            } minimal: {
                CompanionPoseIcon(
                    imageName: context.poseImageName,
                    accent: context.statusColor,
                    emphasized: true,
                    size: 22
                )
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
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(context.statusColor.opacity(context.isSlouching ? 0.24 : 0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(context.statusColor.opacity(context.isSlouching ? 0.72 : 0.32), lineWidth: 1.25)
                    )
                Image(context.poseImageName)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            }
            .frame(width: 50, height: 50)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: context.statusSymbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(context.statusColor)
                    Text(context.postureLabel)
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .foregroundStyle(context.statusColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text(context.lockScreenSubtitle)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(context.isSlouching ? slouchOnDark : .white.opacity(0.76))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                if context.isActivelyTracking {
                    SessionTimer(context: context,
                                 font: .system(.headline, design: .rounded, weight: .bold).monospacedDigit())
                } else if context.isNotMeasuring {
                    Text("Paused")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(context.statusColor)
                        .lineLimit(1)
                        .fixedSize()
                }
                // Paused cards need the width for what to do about it.
                if context.isActivelyTracking && context.showsUprightSummary {
                    Text(context.uprightSummary)
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(context.statusColor)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        // The card has a fixed height and width: larger sizes only truncate the labels.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .combine)
    }
}
