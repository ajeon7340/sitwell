import SwiftUI
import UIKit
import AVKit

/// Today: your turtle mirrors your posture live, followed by one compact dashboard.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showConnectHeadphones = false
    @State private var recalibrating = false
    @State private var selectedInsightPage = 0
    @State private var showTurtleNamePrompt = false
    @State private var turtleNameDraft = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                GeometryReader { proxy in
                    Group {
                        // Standard Dynamic Type is a one-screen dashboard on every phone.
                        // Accessibility text can scroll rather than shrinking controls.
                        if dynamicTypeSize.isAccessibilitySize {
                            ScrollView {
                                dashboardLayout(heroMinimumHeight: compactHeroHeight(for: proxy.size.height),
                                                fillsAvailableHeight: false)
                            }
                                .scrollIndicators(.hidden)
                        } else {
                            dashboardLayout(heroMinimumHeight: compactHeroHeight(for: proxy.size.height),
                                            fillsAvailableHeight: true)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { queueTurtleNamePromptIfNeeded() }
            .onChange(of: store.game.activeTurtleName) { _, name in
                if name.isEmpty {
                    queueTurtleNamePromptIfNeeded()
                } else {
                    turtleNameDraft = name
                    showTurtleNamePrompt = false
                }
            }
            .alert(motionAlertTitle, isPresented: $showConnectHeadphones) {
                if store.motionBlockedReason == .permissionDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                Text(motionAlertMessage)
            }
            .sheet(isPresented: $recalibrating) {
                RecalibrateSheet().environmentObject(store)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showTurtleNamePrompt) {
                TurtleNamePrompt(
                    avatar: store.look.avatar,
                    initialName: turtleNameDraft,
                    allowsDismissal: !store.game.activeTurtleName.isEmpty
                ) { name in
                    store.nameNextTurtle(name)
                    showTurtleNamePrompt = false
                }
                .interactiveDismissDisabled(store.game.activeTurtleName.isEmpty)
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
            }
            .overlay(alignment: .top) {
                if let celebration = store.turtleCareCelebration {
                    TurtleCareCelebrationBanner(message: celebration.message) {
                        store.selectedTab = 1
                        store.turtleCareCelebration = nil
                    } dismiss: {
                        store.turtleCareCelebration = nil
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: celebration.id) {
                        try? await Task.sleep(for: .seconds(5))
                        if store.turtleCareCelebration?.id == celebration.id {
                            store.turtleCareCelebration = nil
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.18), value: store.turtleCareCelebration)
        }
    }

    /// Reserve enough vertical room for live posture, goal, and the daily insight card.
    /// The turtle remains visually large because its canvas fills the card width.
    private func compactHeroHeight(for screenHeight: CGFloat) -> CGFloat {
        let embeddedHeaderAllowance: CGFloat = 22
        if screenHeight < 700 {
            return min(254, max(190, screenHeight * 0.30) + embeddedHeaderAllowance)
        }
        return min(298, max(224, screenHeight * 0.30) + embeddedHeaderAllowance)
    }

    private func dashboardLayout(heroMinimumHeight: CGFloat,
                                 fillsAvailableHeight: Bool) -> some View {
        // Keep the small rhythm around the insight card consistent with the gap above it.
        // On regular text sizes, the remaining height belongs to the companion instead of
        // becoming a visibly larger gap above the tab bar.
        let sectionGap: CGFloat = 12

        return VStack(spacing: 10) {
            hero(minimumHeight: heroMinimumHeight, expandsToFill: fillsAvailableHeight)
                .layoutPriority(1)
            if (store.settings.alertBanner || store.settings.sessionNotices),
               store.notificationsAuthorized != true {
                alertsCard
            }
            dashboardCard
            todayInsightCard
                .padding(.top, 2)
        }
        .padding(.horizontal, Theme.screenPadding)
        .padding(.top, 6)
        .padding(.bottom, sectionGap)
        .frame(maxWidth: .infinity,
               maxHeight: fillsAvailableHeight ? .infinity : nil,
               alignment: .top)
    }

    /// Your turtle, mirroring you.
    private func hero(minimumHeight: CGFloat, expandsToFill: Bool) -> some View {
        CompanionScene(look: store.look, pose: store.otterPose,
                       recoveryStretchStart: store.recoveryStretchStart,
                       recoveryStartProgress: store.recoveryStartProgress,
                       connectionWakeStart: store.connectionWakeStart,
                       connectionSleepStart: store.connectionSleepStart,
                       walking: store.companionIsWalking,
                       speaking: false,
                       characterVerticalOffset: -16,
                       fillsContainer: true)
            .equatable()
            // Let the companion be the visual focus. The height is calculated from
            // the available screen so normal iPhones feel full without pushing the
            // live controls below the fold; short/accessibility layouts can scroll.
            .frame(maxWidth: .infinity)
            .frame(minHeight: minimumHeight,
                   maxHeight: expandsToFill ? .infinity : minimumHeight)
            .background(Theme.paper)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(isSlouchingNow ? Theme.warn : Theme.hairline, lineWidth: isSlouchingNow ? 2.5 : 1)
                    // Only the state border should ease. Animating the complete hero
                    // crossfaded labels and layout during rapid posture changes, which
                    // produced ghosted text in a screen recording.
                    .animation(.easeInOut(duration: 0.15), value: isSlouchingNow)
            )
            .overlay(alignment: .top) {
                StatusPill(text: heroStatus, color: statusColor)
                    .padding(.top, 12)
            }
            .overlay(alignment: .bottom) {
                if !store.game.activeTurtleName.isEmpty {
                    Button {
                        turtleNameDraft = store.game.activeTurtleName
                        showTurtleNamePrompt = true
                    } label: {
                        StatusPill(text: store.game.activeTurtleName, color: Theme.green)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename \(store.game.activeTurtleName)")
                    .padding(.bottom, 11)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .onTapGesture { openUprightSetup() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your \(store.look.species.rawValue). \(heroStatus). Set upright posture.")
            .accessibilityHint("Double tap to save your upright posture baseline.")
            .accessibilityAddTraits(.isButton)
    }

    private func queueTurtleNamePromptIfNeeded() {
        guard store.game.activeTurtleName.isEmpty else { return }
        Task { @MainActor in
            // Let the completion moment read as a completion moment before asking for the
            // next resident. On a later cold launch, this is only a tiny presentation delay.
            let delay: TimeInterval = store.turtleCareCelebration == nil ? 0.2 : 4.8
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, store.game.activeTurtleName.isEmpty else { return }
            turtleNameDraft = store.displayName.isEmpty ? "Moss" : store.displayName
            showTurtleNamePrompt = true
        }
    }

    private var heroStatus: String {
        guard store.isTrackingSession else { return store.motionAvailable ? "Paused" : "Waiting for AirPods" }
        switch store.status {
        case .good: return "Sitting tall"
        case .slouching: return liveTitle
        case .calibrating: return "Calibrating"
        case .unavailable: return "Waiting for AirPods"
        }
    }

    private var statusColor: Color {
        guard store.isTrackingSession else { return Theme.subText }
        switch store.status {
        case .good: return Theme.green
        case .slouching: return Theme.warn
        default: return Theme.subText
        }
    }

    private var isSlouchingNow: Bool {
        store.isTrackingSession && store.status == .slouching
    }

    /// Background tint for the live-status row: orange when slouching, green when
    /// sitting well, neutral otherwise.
    private var liveAreaColor: Color {
        guard store.isTrackingSession else { return Theme.ink.opacity(0.04) }
        switch store.status {
        case .slouching: return Theme.warn.opacity(0.14)
        case .good:      return Theme.green.opacity(0.10)
        default:         return Theme.ink.opacity(0.04)
        }
    }

    // One consolidated card: live status + tilt angle (with start/pause) and today's
    // stats — so Home stays a single clean dashboard instead of many cards.
    private var dashboardCard: some View {
        let tracking = store.isTrackingSession
        let showAngle = tracking && (store.status == .good || store.status == .slouching)
        let angleColor: Color = store.status == .slouching ? Theme.warn : Theme.green
        let today = store.dailyLog[DayKey.key(for: Date())]
        let goodSeconds = today?.good ?? 0
        let slouchSeconds = today?.bad ?? 0
        let trackedSeconds = goodSeconds + slouchSeconds
        let goodPercent = trackedSeconds > 0 ? Int((goodSeconds / trackedSeconds * 100).rounded()) : 0

        return VStack(spacing: 10) {
            // Live row
            HStack(spacing: 12) {
                Image(systemName: liveSymbol)
                    .font(.system(size: 26)).foregroundStyle(angleColor)
                    .frame(width: 34)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(liveTitle)
                        .font(Theme.rounded(.subheadline, .heavy))
                        .foregroundStyle(Theme.ink)
                    Text(showAngle
                         ? "\(Int(max(0, store.forwardDeviation)))° past upright (limit \(Int(store.settings.thresholdDegrees))°)"
                         : liveHint)
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(Theme.subText)
                }
                Spacer()
                if store.motionAvailable {
                    Button {
                        store.setTracking(!tracking)
                    } label: {
                        Image(systemName: tracking ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(Theme.card)
                            .frame(width: Theme.controlSize, height: Theme.controlSize)
                            .background(tracking ? Theme.subText : Theme.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tracking ? "Pause tracking" : "Start tracking")
                } else {
                    connectHeadphonesButton
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(liveAreaColor)
                    // Avoid animating the text and controls in this high-frequency card.
                    .animation(.easeInOut(duration: 0.15), value: liveAreaColor)
            )

            Divider().padding(.horizontal, 2)

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    postureStat(CalendarView.duration(goodSeconds), "Good", Theme.green, "checkmark.circle.fill")
                    postureStat(CalendarView.duration(slouchSeconds), "Slouch", Theme.warn, "exclamationmark.circle.fill")
                    percentageSummary("\(goodPercent)%", trackedSeconds > 0)
                }
                .frame(height: 68)

                Divider().padding(.horizontal, 2)

                Button { store.selectedTab = 1 } label: {
                    turtleTimeProgress(goodSeconds: goodSeconds)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your Companion Garden")
            }
        }
        .cardStyle(14)
    }

    /// The one daily target: one measured upright hour graduates one named turtle.
    private func turtleTimeProgress(goodSeconds: TimeInterval) -> some View {
        let target = GameState.secondsPerTurtleCarePledge
        let progress = min(1, max(0, goodSeconds / target))
        let complete = store.game.hasTurtleCarePledge(for: DayKey.key(for: Date()))
        let elapsed = max(0, Int(goodSeconds.rounded(.down)))
        let activeName = store.game.activeTurtleName
        let name = activeName.isEmpty ? "Name your companion" : activeName
        let time = complete ? "1h / 1h" : "\(elapsed / 60)m \(elapsed % 60)s / 1h"

        return VStack(spacing: 7) {
            HStack {
                Text("1 HOUR = 1 TURTLE")
                    .font(Theme.rounded(.caption, .heavy))
                    .foregroundStyle(Theme.green)
                Spacer(minLength: 8)
                Text(name)
                    .font(Theme.rounded(.caption, .bold))
                    .foregroundStyle(activeName.isEmpty ? Theme.warn : Theme.ink)
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(Theme.subText)
                Text(time)
                    .font(Theme.rounded(.caption2, .medium))
                    .monospacedDigit()
                    .foregroundStyle(complete ? Theme.green : Theme.subText)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.08))
                    Capsule().fill(Theme.green)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 7)
            .animation(.easeOut(duration: 0.15), value: progress)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(complete
                            ? "One hour complete. One companion graduated today."
                            : "\(name). \(elapsed / 60) minutes \(elapsed % 60) seconds of one hour tracked.")
    }

    private func postureStat(_ value: String, _ label: String, _ tint: Color, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(Theme.rounded(.caption2, .medium))
                    .foregroundStyle(Theme.subText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(value)
                .font(Theme.display(.headline))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .stroke(tint.opacity(0.28), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(value)")
    }

    private func percentageSummary(_ value: String, _ hasData: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Upright")
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(Theme.subText)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(Theme.display(.headline))
                .foregroundStyle(hasData ? Theme.green : Theme.ink)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Theme.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Upright, \(value) today")
    }

    /// A compact, swipeable summary of today's own posture data. This is deliberately
    /// available to everyone; Premium adds saved head-motion sessions and deeper trends.
    private var todayInsightCard: some View {
        let days = PostureStats.lastDays(1, calendar: .current)
        let stats = PostureStats.advancedSummary(for: days, in: store.dailyLog)
        let hasTiming = stats.averageTimeBeforeSlouch > 0
        let resetValue = hasTiming
            ? "\(minuteCount(max(60, stats.averageTimeBeforeSlouch - 180))) min" : "—"
        let slouchStartValue = hasTiming
            ? "\(minuteCount(stats.averageTimeBeforeSlouch)) min" : "—"
        let slouchDurationValue = stats.averageSlouchRun > 0
            ? compactInsightDuration(stats.averageSlouchRun)
            : "—"
        let slouchesPerHourValue = stats.trackedSeconds > 0
            ? String(format: "%.1f×", stats.slouchesPerHour)
            : "—"
        let recoveryValue = !stats.nudgeRecoverySeconds.isEmpty
            ? compactInsightDuration(stats.averageRecoverySeconds)
            : "—"
        let hasResolvedRecovery = stats.selfCorrections + stats.nudgeRecoverySeconds.count > 0
        let selfCorrectionValue = hasResolvedRecovery
            ? "\(Int((stats.selfCorrectionRate * 100).rounded()))%"
            : "—"

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Today's insight")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                NavigationLink {
                    PremiumAnalyticsView()
                        .environmentObject(store)
                } label: {
                    HStack(spacing: 4) {
                        Text("DETAILS")
                            .font(Theme.rounded(.caption2, .heavy))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.vertical, 5)
                    .padding(.leading, 7)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens detailed posture analytics.")
            }

            TabView(selection: $selectedInsightPage) {
                insightPage(
                    title: "Reset timing",
                    firstLabel: "Reset around",
                    firstValue: resetValue,
                    firstTint: Theme.coin,
                    secondLabel: "Slouch starts",
                    secondValue: slouchStartValue,
                    secondTint: Theme.warn,
                    summary: "Reset just before your usual dip."
                )
                .tag(0)

                insightPage(
                    title: "Slouch pattern",
                    firstLabel: "Typical slouch",
                    firstValue: slouchDurationValue,
                    firstTint: Theme.warn,
                    secondLabel: "Per hour",
                    secondValue: slouchesPerHourValue,
                    secondTint: Theme.warn,
                    summary: "See how often and how long you slouch."
                )
                .tag(1)

                insightPage(
                    title: "Recovery",
                    firstLabel: "Back upright",
                    firstValue: recoveryValue,
                    firstTint: Theme.green,
                    secondLabel: "Self-corrected",
                    secondValue: selfCorrectionValue,
                    secondTint: Theme.friend,
                    summary: "See how quickly you sit tall again."
                )
                .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 92)

            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { page in
                    Capsule(style: .continuous)
                        .fill(page == selectedInsightPage ? Theme.coin : Theme.hairline)
                        .frame(width: page == selectedInsightPage ? 13 : 5, height: 5)
                        .animation(.easeOut(duration: 0.2), value: selectedInsightPage)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
        .cardStyle(12)
    }

    private func minuteCount(_ seconds: Double) -> Int {
        max(1, Int((seconds / 60).rounded()))
    }

    private func compactInsightDuration(_ seconds: Double) -> String {
        if seconds < 60 { return "\(max(1, Int(seconds.rounded()))) sec" }
        return "\(max(1, Int((seconds / 60).rounded()))) min"
    }

    private func insightPage(title: String,
                             firstLabel: String, firstValue: String,
                             firstTint: Color,
                             secondLabel: String, secondValue: String,
                             secondTint: Color,
                             summary: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.rounded(.subheadline, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            HStack(spacing: 4) {
                compactInsightMetric(firstLabel, value: firstValue, tint: firstTint)
                compactInsightMetric(secondLabel, value: secondValue, tint: secondTint)
            }
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
                .padding(.top, 4)
            Text(summary)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(Theme.subText)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func compactInsightMetric(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(Theme.subText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            mosaicInsightValue(value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .stroke(tint.opacity(0.12), lineWidth: 1)
        )
    }

    private func mosaicInsightValue(_ value: String) -> some View {
        Text(value)
            .font(Theme.rounded(.subheadline, .heavy))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .accessibilityLabel(value)
    }

    private var liveSymbol: String {
        guard store.isTrackingSession else { return "pause.circle.fill" }
        switch store.status {
        case .good: return "checkmark.circle.fill"
        case .slouching: return "exclamationmark.bubble.fill"
        case .calibrating: return "hourglass.circle.fill"
        case .unavailable: return "airpods"
        }
    }

    private var liveTitle: String {
        guard store.isTrackingSession else { return "Paused" }
        switch store.status {
        case .good: return "Great posture"
        case .slouching:
            switch store.slouchSide {
            case .left:  return "Leaning left"
            case .right: return "Leaning right"
            default:     return "Leaning forward"
            }
        case .calibrating: return "Calibrating…"
        case .unavailable: return "Waiting for AirPods"
        }
    }

    /// Compact action beside Paused. The route picker opens Apple's chooser directly.
    @ViewBuilder
    private var connectHeadphonesButton: some View {
        if store.motionBlockedReason == .permissionDenied {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Image(systemName: "gear")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: Theme.controlSize, height: Theme.controlSize)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                        .stroke(Theme.accent.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Motion settings")
        } else {
            ZStack {
                Image(systemName: "airpods")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.accent)
                // Keep Apple's route picker as the hit target while giving the
                // action a quiet, card-shaped action that matches Recalibrate.
                AirPodsRoutePicker()
                    .frame(width: Theme.controlSize, height: Theme.controlSize)
                    .opacity(0.02)
            }
            .frame(width: Theme.controlSize, height: Theme.controlSize)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .stroke(Theme.accent.opacity(0.28), lineWidth: 1)
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Connect AirPods")
        }
    }

    /// Notifications are optional while a posture session is active.
    private var alertsCard: some View {
        let denied = store.notificationsAuthorized == false
        return HStack(spacing: 9) {
            Image(systemName: "bell.badge.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.coin)
            Text(denied ? "Notifications are off" : "Turn on posture alerts")
                .font(Theme.rounded(.caption, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(denied ? "Open Settings" : "Allow notifications") {
                if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } else {
                    Task { await store.requestNotifications() }
                }
            }
            .font(Theme.rounded(.caption2, .bold))
            .foregroundStyle(Theme.accent)
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    private var liveHint: String {
        guard store.motionAvailable else {
            switch store.motionBlockedReason {
            case .permissionDenied:
                return "Motion access needed"
            case .unsupported:
                return "Head motion unavailable"
            case .notStreaming:
                return "Connect AirPods to start"
            }
        }
        switch store.status {
        case .calibrating: return "Finding your baseline. Sit how you'd like to sit."
        default: return store.isTrackingSession ? "Tracking your posture" : "Paused. Tap play to track."
        }
    }

    /// AirPods connected for audio ≠ head-motion available: permission can be denied,
    /// 1st/2nd-gen AirPods have no motion sensors, and buds in the case don't stream.
    /// Name the actual blocker instead of a blanket "connect your headphones".
    private var motionAlertTitle: String {
        switch store.motionBlockedReason {
        case .permissionDenied: return "Allow Motion access"
        case .unsupported:      return "Head motion unavailable"
        case .notStreaming:     return "Put in your AirPods"
        }
    }

    private var motionAlertMessage: String {
        switch store.motionBlockedReason {
        case .permissionDenied:
            return "Sitwell needs Motion & Fitness access to read your AirPods' head motion. Turn it on in Settings → Apps → Sitwell."
        case .unsupported:
            return "This iPhone can't read head motion from these headphones. Sitwell works with AirPods Pro, AirPods (3rd generation and later), AirPods Max, and Beats Fit Pro."
        case .notStreaming:
            return "Put both AirPods in your ears. Being connected isn't enough. Works with AirPods Pro, AirPods (3rd generation and later), AirPods Max, and Beats Fit Pro."
        }
    }

    private func openUprightSetup() {
        if store.motionAvailable {
            recalibrating = true
        } else {
            showConnectHeadphones = true
        }
    }
}

/// The original softly irregular painted speech shape, now as a closed label without
/// a pointer. It keeps the companion's visual language while avoiding a misplaced tail.
private struct CompanionSpeechLabelShape: Shape {
    func path(in rect: CGRect) -> Path {
        let left = rect.minX + 1
        let right = rect.maxX - 1
        let top = rect.minY + 1
        let bottom = rect.maxY - 1

        var path = Path()
        path.move(to: CGPoint(x: left + 17, y: top))
        path.addCurve(
            to: CGPoint(x: right - 14, y: top + 1),
            control1: CGPoint(x: rect.width * 0.34, y: top - 1),
            control2: CGPoint(x: rect.width * 0.72, y: top + 2)
        )
        path.addCurve(
            to: CGPoint(x: right, y: top + 15),
            control1: CGPoint(x: right - 5, y: top + 1),
            control2: CGPoint(x: right, y: top + 7)
        )
        path.addCurve(
            to: CGPoint(x: right - 14, y: bottom - 1),
            control1: CGPoint(x: right + 1, y: rect.midY),
            control2: CGPoint(x: right - 1, y: bottom - 7)
        )
        path.addCurve(
            to: CGPoint(x: left + 15, y: bottom),
            control1: CGPoint(x: rect.width * 0.70, y: bottom + 1),
            control2: CGPoint(x: rect.width * 0.32, y: bottom - 1)
        )
        path.addCurve(
            to: CGPoint(x: left, y: bottom - 15),
            control1: CGPoint(x: left + 6, y: bottom),
            control2: CGPoint(x: left, y: bottom - 7)
        )
        path.addCurve(
            to: CGPoint(x: left + 17, y: top),
            control1: CGPoint(x: left - 1, y: rect.midY),
            control2: CGPoint(x: left, y: top + 4)
        )
        path.closeSubpath()
        return path
    }
}

/// The closest iOS allows to “bring AirPods here”: present the system audio-route
/// chooser. The app cannot forcibly disconnect AirPods from a Mac or another iPhone.
private struct AirPodsRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = UIColor(Theme.ink)
        view.activeTintColor = UIColor(Theme.green)
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Gold star icon, ink title.
private struct StarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(Theme.coin)
            configuration.title
        }
    }
}

/// Recalibrate with guidance: get into position during a short countdown, *then* capture,
/// then confirm — so the baseline isn't taken while you're still reading or tapping.
private struct RecalibrateSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Phase: Equatable { case countdown(Int), capturing, done }
    @State private var phase: Phase = .countdown(3)

    var body: some View {
        VStack(spacing: 16) {
            OtterView(avatar: store.look.avatar, pose: .upright, blinks: phase != .capturing)
                .frame(height: 135)
            phaseIndicator
            Text(title)
                .font(Theme.display(.title2))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(Theme.rounded(.body))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if phase == .done {
                Button("Done") { dismiss() }
                    .buttonStyle(ChunkyButtonStyle())
            } else {
                Button("Cancel") { dismiss() }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)
                    .frame(minHeight: 44)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity)
        .background(AppBackground())
        .animation(.snappy, value: phase)
        .task { await run() }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var phaseIndicator: some View {
        switch phase {
        case .countdown(let number):
            Text("\(number)")
                .font(Theme.display(.title2))
                .foregroundStyle(Theme.card)
                .frame(width: 54, height: 54)
                .background(Theme.green, in: Circle())
                .contentTransition(.numericText())
        case .capturing:
            ProgressView()
                .tint(Theme.green)
                .controlSize(.large)
                .frame(width: 54, height: 54)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(Theme.card)
                .frame(width: 54, height: 54)
                .background(Theme.green, in: Circle())
        }
    }

    private var title: String {
        switch phase {
        case .countdown: return "Sit upright"
        case .capturing: return "Saving your posture"
        case .done: return "Upright posture set"
        }
    }

    private var subtitle: String {
        switch phase {
        case .countdown: return "Relax your shoulders and look ahead."
        case .capturing: return "Hold this position for a moment."
        case .done: return "Sitwell will measure slouching from here."
        }
    }

    @MainActor
    private func run() async {
        for n in stride(from: 3, through: 1, by: -1) {
            phase = .countdown(n)
            Haptics.tap()
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
        }
        phase = .capturing
        store.recalibrate()
        // Wait for the engine to settle a new baseline (or give up after a few seconds).
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
            if store.status != .calibrating, store.status != .unavailable { break }
        }
        phase = .done
        Haptics.success()
    }
}


private struct TurtleNamePrompt: View {
    @Environment(\.dismiss) private var dismiss
    let avatar: Avatar
    let initialName: String
    let allowsDismissal: Bool
    let save: (String) -> Void
    @State private var name: String
    @FocusState private var nameFocused: Bool

    init(avatar: Avatar, initialName: String, allowsDismissal: Bool, save: @escaping (String) -> Void) {
        self.avatar = avatar
        self.initialName = initialName
        self.allowsDismissal = allowsDismissal
        self.save = save
        _name = State(initialValue: initialName)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 14) {
            OtterView(avatar: avatar, pose: .upright)
                .frame(width: 104, height: 94)
                .background(Circle().fill(Theme.greenLight).frame(width: 112, height: 112))

            VStack(spacing: 4) {
                Text(allowsDismissal ? "Rename your companion" : "What’s your companion’s name?")
                    .font(Theme.display(.title2))
                    .foregroundStyle(Theme.ink)
                if !allowsDismissal {
                    Text("Your next hour is waiting.")
                        .font(Theme.rounded(.footnote, .medium))
                        .foregroundStyle(Theme.subText)
                }
            }

            TextField("e.g. Moss", text: $name)
                .font(Theme.rounded(.body, .medium))
                .focused($nameFocused)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit(saveName)
                .padding(.horizontal, 14)
                .frame(height: Theme.controlSize)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))

            HStack(spacing: 10) {
                if allowsDismissal {
                    Button("Cancel") { dismiss() }
                        .font(Theme.rounded(.subheadline, .semibold))
                        .foregroundStyle(Theme.subText)
                        .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
                }
                Button("Save name", action: saveName)
                    .buttonStyle(ChunkyButtonStyle())
                    .disabled(trimmedName.isEmpty)
                    .opacity(trimmedName.isEmpty ? 0.48 : 1)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(20)
        .background(AppBackground())
        .task { nameFocused = true }
    }

    private func saveName() {
        guard !trimmedName.isEmpty else { return }
        save(trimmedName)
        dismiss()
    }
}


/// A compact, non-blocking acknowledgement. It has a visible checkmark and copy, so the
/// achievement remains understandable even if the five-second auto-dismiss is missed.
private struct TurtleCareCelebrationBanner: View {
    let message: String
    let openGarden: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.green)
                .frame(width: 30, height: 30)
                .background(Theme.greenLight, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text("Companion graduated")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text(message)
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("View Garden", action: openGarden)
                    .font(Theme.rounded(.caption, .bold))
                    .foregroundStyle(Theme.green)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.subText)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss companion graduation message")
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .stroke(Theme.green.opacity(0.35), lineWidth: 1))
        .shadow(color: Theme.ink.opacity(0.10), radius: 12, x: 0, y: 6)
        .accessibilityElement(children: .contain)
    }
}

