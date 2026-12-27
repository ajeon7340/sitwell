import SwiftUI
import UIKit
import AVKit

/// Keep the turtle at its ad-free size, even while the banner loads or collapses.
/// The dashboard scrolls within the remaining viewport.
struct HomeHeroLayout: Equatable {
    let availableHeight: CGFloat
    let widthFraction: CGFloat
    let heightFraction: CGFloat

    init(species: Species, bannerVisible: Bool, fullHeight: CGFloat, remainingHeight: CGFloat) {
        let compact = species != .turtle && bannerVisible
        availableHeight = species == .turtle ? fullHeight : remainingHeight
        widthFraction = compact ? 0.68 : 0.87
        heightFraction = compact ? 0.70 : 0.91
    }
}

/// Today: your turtle mirrors your posture live, followed by one compact dashboard.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.companionTint) private var companionTint
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Measured heights of the two labels on the companion scene.
    @State private var statusPillHeight: CGFloat = 26
    @State private var namePillHeight: CGFloat = 26
    @State private var showConnectHeadphones = false
    @State private var bannerVisible = false
    @State private var recalibrating = false
    @State private var showFocusSoundSheet = false
    @State private var showTurtleNamePrompt = false
    @State private var turtleNameDraft = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                GeometryReader { screen in
                    VStack(spacing: 0) {
                        if premium.allowsAds {
                            TodayAdBanner()
                        }
                        GeometryReader { proxy in
                            let layout = HomeHeroLayout(
                                species: store.look.species, bannerVisible: bannerVisible,
                                fullHeight: screen.size.height, remainingHeight: proxy.size.height)
                            ScrollView {
                                dashboardLayout(layout)
                                    .frame(minHeight: proxy.size.height, alignment: .top)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .scrollIndicators(.hidden)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onPreferenceChange(TodayBannerVisible.self) { bannerVisible = $0 }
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
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            #if DEBUG
            // SC_SHEET=focusSound opens Focus Sound, for screenshots.
            .onAppear {
                if ProcessInfo.processInfo.environment["SC_SHEET"] == "focusSound" {
                    showFocusSoundSheet = true
                }
            }
            #endif
            .sheet(isPresented: $showFocusSoundSheet) {
                FocusSoundSheet().environmentObject(store)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showTurtleNamePrompt) {
                TurtleNamePrompt(
                    avatar: store.look.avatar,
                    initialName: turtleNameDraft
                ) { name in
                    store.renameCompanion(name)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .task(id: store.shouldOpenInitialCalibration) {
                guard store.hasOnboarded, store.shouldOpenInitialCalibration else { return }
                store.shouldOpenInitialCalibration = false
                // Wait for the onboarding cover dismissal to finish before presenting a sheet.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, store.motionAvailable, !recalibrating else { return }
                recalibrating = true
            }
        }
    }

    /// Reserve enough vertical room for live posture, action controls, Focus Sound, and the daily goal.
    private func compactHeroHeight(for screenHeight: CGFloat) -> CGFloat {
        let needsAlerts = (store.settings.alertBanner || store.settings.sessionNotices)
            && store.notificationsAuthorized != true
        let controls: CGFloat = needsAlerts ? 454 : 398
        return max(dynamicTypeSize.isAccessibilitySize ? 224 : 168, screenHeight - controls)
    }

    private func dashboardLayout(_ layout: HomeHeroLayout) -> some View {
        VStack(spacing: 10) {
            hero(layout)
            if (store.settings.alertBanner || store.settings.sessionNotices),
               store.notificationsAuthorized != true {
                alertsCard
            }
            dashboardCard
            focusSoundCard
            Text(store.trackingModeNotice)
                .font(Theme.rounded(.footnote, .medium))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Theme.screenPadding)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private var focusSoundEnabledBinding: Binding<Bool> {
        Binding(
            get: { store.settings.focusSoundEnabled },
            set: { enabled in
                var updated = store.settings
                updated.focusSoundEnabled = enabled
                store.updateSettings(updated)
            }
        )
    }

    private var focusSoundCard: some View {
        let enabled = store.settings.focusSoundEnabled
        let kind = store.settings.focusSoundKind
        // Said once on return, in the subtitle's own line so nothing on Today moves.
        let showsHint = store.showBackgroundHint && !enabled
        let oneLine: Int? = dynamicTypeSize.isAccessibilitySize ? nil : 1
        let subtitle: String = {
            if store.isBackgroundTrackingActive {
                if store.focusSound.isDucked {
                    return "Lowered while other audio plays"
                }
                return "Background active · Tap to adjust"
            }
            if enabled && store.focusSound.isInterrupted {
                return "Paused for another audio session"
            }
            if enabled {
                return "Starts with tracking · Tap to adjust"
            }
            if showsHint {
                return "Tracking stopped. Turn on here."
            }
            return "Turn on to track in the background"
        }()

        return HStack(spacing: 10) {
            Button {
                store.showBackgroundHint = false
                showFocusSoundSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(enabled ? companionTint : Theme.subText)
                        .frame(width: 34, height: 34)
                        .background(
                            (enabled ? companionTint.opacity(0.14) : Theme.ink.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(enabled ? "Focus Sound · \(kind.title)" : "Focus Sound")
                                .font(Theme.rounded(.subheadline, .bold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(oneLine)
                                .minimumScaleFactor(0.85)
                            if store.isBackgroundTrackingActive {
                                Circle()
                                    .fill(Theme.green)
                                    .frame(width: 6, height: 6)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(subtitle)
                            .font(Theme.rounded(.caption, .medium))
                            .foregroundStyle(store.isBackgroundTrackingActive ? Theme.leafInk
                                             : showsHint ? Theme.warnText : Theme.subText)
                            .lineLimit(oneLine)
                            .minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(enabled ? "Focus Sound, \(kind.title)" : "Focus Sound")
            .accessibilityValue(subtitle)
            .accessibilityHint("Opens Focus Sound options and volume controls.")

            Toggle("Focus Sound", isOn: focusSoundEnabledBinding)
                .labelsHidden()
                .tint(companionTint)
                .accessibilityLabel("Enable Focus Sound for background tracking")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(enabled ? companionTint.opacity(0.32)
                        : showsHint ? Theme.coin : Theme.ink.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: Theme.ink.opacity(0.035), radius: 0, x: 0, y: 1)
    }

    private static let heroPillInset: CGFloat = 6

    private func hero(_ layout: HomeHeroLayout) -> some View {
        let heroBorderColor: Color = isSlouchingNow
            ? Theme.warn
            : (store.isTrackingSession && store.status == .good ? Theme.green.opacity(0.42) : Theme.hairline)
        let heroBorderWidth: CGFloat = isSlouchingNow ? 2.5 : (store.isTrackingSession && store.status == .good ? 1.5 : 1)

        return CompanionScene(look: store.look, pose: store.otterPose,
                       recoveryStretchStart: store.recoveryStretchStart,
                       recoveryStartProgress: store.recoveryStartProgress,
                       connectionWakeStart: store.connectionWakeStart,
                       connectionSleepStart: store.connectionSleepStart,
                       walking: store.companionIsWalking,
                       speaking: false,
                       characterVerticalOffset: 0,
                       characterWidthFraction: layout.widthFraction,
                       characterHeightFraction: layout.heightFraction,
                       topClearance: statusPillHeight + Self.heroPillInset + 2,
                       bottomClearance: namePillHeight + Self.heroPillInset + 2,
                       fillsContainer: true,
                       backgroundColor: companionTint.opacity(0.08))
            .equatable()
            .frame(maxWidth: .infinity)
            .frame(height: compactHeroHeight(for: layout.availableHeight))
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(heroBorderColor, lineWidth: heroBorderWidth)
                    // Only the state border should ease. Animating the complete hero
                    // crossfaded labels and layout during rapid posture changes, which
                    // produced ghosted text in a screen recording.
                    .animation(.easeInOut(duration: 0.15), value: isSlouchingNow)
            )
            .overlay(alignment: .top) {
                StatusPill(text: heroStatus, color: statusColor)
                    .minimumScaleFactor(0.7)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { statusPillHeight = $0 }
                    // Capped so the labels leave room for the companion; the
                    // card below repeats the status at the full text size.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 10)
                    .padding(.top, Self.heroPillInset)
            }
            .overlay(alignment: .bottom) {
                Button {
                    turtleNameDraft = store.game.companionName
                    showTurtleNamePrompt = true
                } label: {
                    HStack(spacing: 4) {
                        Text(store.game.companionName)
                            .font(Theme.rounded(.caption, .bold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1).truncationMode(.tail)
                            .minimumScaleFactor(0.7)
                        Image(systemName: "pencil")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.subText)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.card.opacity(0.94), in: Capsule())
                    .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { namePillHeight = $0 }
                    .padding(.bottom, Self.heroPillInset)
                    .frame(minWidth: 44, minHeight: 44, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SitwellPress())
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityLabel("Rename \(store.game.companionName)")
                .padding(.horizontal, 10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .onTapGesture { openUprightSetup() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your \(store.look.species.rawValue). \(heroStatus). Set upright posture.")
            .accessibilityHint("Double tap to save your upright posture baseline.")
            .accessibilityAddTraits(.isButton)
    }

    private enum LiveDisplayState: Equatable {
        case deferredMotion
        case permissionDenied
        case unsupported
        case waitingForAirPods
        case paused
        case calibrating
        case good
        case slouching(SlouchSide)
        /// Back on screen, waiting for the first reading.
        case checking
    }

    private var liveState: LiveDisplayState {
        if store.motionAccessDeferred { return .deferredMotion }
        guard store.motionAvailable else {
            switch store.motionBlockedReason {
            case .permissionDenied: return .permissionDenied
            case .unsupported: return .unsupported
            case .notStreaming: return .waitingForAirPods
            }
        }
        guard store.isTrackingSession else { return .paused }
        if store.awaitingFreshSample { return .checking }
        switch store.status {
        case .good: return .good
        case .slouching: return .slouching(store.slouchSide)
        case .calibrating: return .calibrating
        case .unavailable: return .waitingForAirPods
        }
    }

    private var heroStatus: String {
        switch liveState {
        case .deferredMotion, .permissionDenied: return "Motion access off"
        case .unsupported: return "Head motion unavailable"
        case .waitingForAirPods: return "Waiting for AirPods"
        case .paused: return "Paused"
        case .calibrating: return "Calibrating…"
        case .checking: return "Checking…"
        case .good: return "Sitting tall"
        case .slouching(let side):
            switch side {
            case .left: return "Leaning left"
            case .right: return "Leaning right"
            default: return "Leaning forward"
            }
        }
    }

    private var statusColor: Color {
        switch liveState {
        case .good: return Theme.green
        case .slouching, .permissionDenied: return Theme.warn
        case .calibrating: return Theme.coin
        case .paused, .waitingForAirPods, .deferredMotion, .unsupported, .checking: return Theme.subText
        }
    }

    private var isSlouchingNow: Bool {
        if case .slouching = liveState { return true }
        return false
    }

    /// Background tint for the live-status row: clay when leaning, sage when
    /// sitting tall, honey when calibrating, neutral when paused or disconnected.
    private var liveAreaColor: Color {
        switch liveState {
        case .slouching: return Theme.warn.opacity(0.14)
        case .good: return Theme.green.opacity(0.10)
        case .calibrating: return Theme.coin.opacity(0.12)
        case .permissionDenied: return Theme.warn.opacity(0.08)
        case .paused, .waitingForAirPods, .deferredMotion, .unsupported, .checking: return Theme.ink.opacity(0.045)
        }
    }

    // One consolidated card: live status + primary controls + today's stats and goal.
    private var dashboardCard: some View {
        let showAngle = liveState == .good || isSlouchingNow
        let deviation = Int(max(0, store.forwardDeviation))
        let threshold = Int(store.settings.thresholdDegrees)
        let today = store.todayRecord
        let goodSeconds = today.good
        let slouchSeconds = today.bad
        let trackedSeconds = goodSeconds + slouchSeconds
        let goodPercent = trackedSeconds > 0 ? Int((goodSeconds / trackedSeconds * 100).rounded()) : 0
        let streak = PostureStats.currentStreak(in: store.dailyLog)

        return VStack(spacing: 10) {
            // Live status strip
            HStack(spacing: 10) {
                Image(systemName: liveSymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 28)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(liveTitle)
                        .font(Theme.rounded(.subheadline, .heavy))
                        .foregroundStyle(Theme.ink)
                    Text(showAngle
                         ? "\(deviation)° from upright · limit \(threshold)°"
                         : liveHint)
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(Theme.subText)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if showAngle {
                    Text("\(deviation)°")
                        .font(Theme.display(.subheadline))
                        .monospacedDigit()
                        .foregroundStyle(isSlouchingNow ? Theme.warnText : Theme.leafInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Theme.card.opacity(0.92), in: Capsule())
                        .overlay(Capsule().stroke(statusColor.opacity(0.35), lineWidth: 1))
                        .accessibilityLabel("\(deviation) degrees from upright")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(liveAreaColor)
                    // Avoid animating the text and controls in this high-frequency card.
                    .animation(.easeInOut(duration: 0.15), value: liveAreaColor)
            )
            .accessibilityElement(children: .combine)

            // Primary controls: start/pause (or connect) + explicit upright baseline reset
            let actionLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            actionLayout {
                primarySessionControl
                setUprightButton
            }

            let statsLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 6))
            statsLayout {
                postureStat(Self.liveDuration(goodSeconds), "Upright", Theme.leafInk)
                postureStat(Self.liveDuration(slouchSeconds), "Leaning", Theme.warnEdge)
                postureStat(trackedSeconds > 0 ? "\(goodPercent)%" : "–", "Upright %", Theme.ink)
            }
            .padding(.vertical, 2)

            Divider()
            dailyGoal(today, streak: streak)
        }
        .cardStyle(14)
    }

    @ViewBuilder
    private var primarySessionControl: some View {
        if store.motionAvailable {
            let tracking = store.isTrackingSession
            Button {
                store.setTracking(!tracking)
            } label: {
                Label(tracking ? "Pause" : "Resume", systemImage: tracking ? "pause.fill" : "play.fill")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(tracking ? Theme.ink : Theme.card)
                    .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
                    .padding(.horizontal, 12)
                    .background(
                        tracking ? Theme.paper : companionTint,
                        in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                            .stroke(tracking ? Theme.hairline : .clear, lineWidth: 1)
                    )
            }
            .buttonStyle(SitwellPress())
            .accessibilityLabel(tracking ? "Pause tracking" : "Resume tracking")
        } else {
            connectHeadphonesButton
        }
    }

    private var setUprightButton: some View {
        Button {
            openUprightSetup()
        } label: {
            Label("Set upright", systemImage: "scope")
                .font(Theme.rounded(.subheadline, .bold))
                .foregroundStyle(store.motionAvailable ? Theme.ink : Theme.subText)
                .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
                .padding(.horizontal, 12)
                .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(SitwellPress())
        .accessibilityHint("Saves your current upright posture as the baseline.")
    }

    private func dailyGoal(_ record: DayRecord, streak: Int) -> some View {
        let goal = Int(record.goalMinutes)
        let minutes = Int(min(record.goalMinutes, max(0, record.good / 60)))
        let reached = record.metDailyGoal
        return VStack(spacing: 7) {
            HStack(spacing: 8) {
                Label(reached ? "Daily goal reached" : "Daily upright goal",
                      systemImage: reached ? "checkmark.circle.fill" : "target")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(reached ? Theme.leafInk : Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if streak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.coin)
                        Text("\(streak)d")
                            .font(Theme.rounded(.caption, .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.coinText)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.coinLight, in: Capsule())
                    .accessibilityLabel("\(streak)-day streak")
                }
                Text("\(minutes) / \(goal) min")
                    .font(Theme.rounded(.subheadline, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
            }
            ProgressView(value: record.dailyGoalProgress)
                .tint(companionTint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily upright goal")
        .accessibilityValue(
            (reached ? "\(goal) minute goal reached" : "\(minutes) of \(goal) minutes")
            + (streak > 0 ? ", \(streak)-day streak" : "")
        )
    }

    /// "45s", "1m 05s", "1h 02m 05s". Today counts live, so seconds never drop off,
    /// and the lower units are padded so the text keeps its width as they tick.
    static func liveDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh %02dm %02ds", h, m, s) }
        if m > 0 { return String(format: "%dm %02ds", m, s) }
        return "\(s)s"
    }

    private func postureStat(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(Theme.display(.title3)).monospacedDigit()
                .foregroundStyle(tint)
                .minimumScaleFactor(0.68).lineLimit(1)
            Text(label)
                .font(Theme.rounded(.caption, .semibold))
                .foregroundStyle(Theme.subText)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var liveSymbol: String {
        switch liveState {
        case .deferredMotion: return "hand.raised.fill"
        case .permissionDenied: return "exclamationmark.circle.fill"
        case .unsupported, .waitingForAirPods: return "airpods"
        case .paused: return "pause.circle.fill"
        case .calibrating: return "scope"
        case .checking: return "ellipsis.circle"
        case .good: return "checkmark.circle.fill"
        case .slouching: return "exclamationmark.triangle.fill"
        }
    }

    private var liveTitle: String {
        switch liveState {
        case .deferredMotion: return "Allow Motion access"
        case .permissionDenied: return "Motion access needed"
        case .unsupported: return "Head motion unavailable"
        case .waitingForAirPods: return "Waiting for AirPods"
        case .paused: return "Tracking paused"
        case .calibrating: return "Setting upright baseline…"
        case .checking: return "Checking your posture…"
        case .good: return "Sitting tall"
        case .slouching(let side):
            switch side {
            case .left:  return "Leaning left"
            case .right: return "Leaning right"
            default:     return "Leaning forward"
            }
        }
    }

    /// Action when no headphone motion stream is active.
    @ViewBuilder
    private var connectHeadphonesButton: some View {
        if store.motionAccessDeferred {
            Button {
                store.requestDeferredMotionAccess()
            } label: {
                Label("Allow Motion", systemImage: "hand.raised.fill")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.card)
                    .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
                    .padding(.horizontal, 12)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            }
            .buttonStyle(SitwellPress())
            .accessibilityLabel("Allow Motion access")
        } else if store.motionBlockedReason == .permissionDenied {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Label("Open Settings", systemImage: "gear")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.card)
                    .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
                    .padding(.horizontal, 12)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            }
            .buttonStyle(SitwellPress())
            .accessibilityLabel("Open Motion settings")
        } else {
            HStack(spacing: 6) {
                Image(systemName: "airpods")
                Text("Connect AirPods")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(Theme.rounded(.subheadline, .bold))
            .foregroundStyle(Theme.card)
            .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
            .padding(.horizontal, 8)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            // Apple's route picker is the hit target. As an overlay it takes the
            // button's size; on its own it has no height limit and stretches the button.
            .overlay(AirPodsRoutePicker().opacity(0.02))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Connect AirPods")
        }
    }

    /// Notifications are optional while a posture session is active.
    private var alertsCard: some View {
        let denied = store.notificationsAuthorized == false
        return HStack(spacing: 10) {
            Image(systemName: "bell.badge.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.coin)
            Text(denied ? "Posture alerts are off" : "Turn on posture alerts")
                .font(Theme.rounded(.footnote, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Button(denied ? "Open Settings" : "Allow") {
                if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } else {
                    Task { await store.requestNotifications() }
                }
            }
            .font(Theme.rounded(.caption, .bold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.paper, in: Capsule())
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }

    private var liveHint: String {
        switch liveState {
        case .deferredMotion:
            return "Allow motion access to start measuring"
        case .permissionDenied:
            return "Turn on Motion & Fitness in iPhone Settings"
        case .unsupported:
            return "Requires AirPods Pro, 3rd gen+, Max, or Beats Fit Pro"
        case .waitingForAirPods:
            return "Put both AirPods in your ears to start"
        case .paused:
            return "Tap Resume to continue measuring"
        case .calibrating:
            return "Sit comfortably tall for a moment"
        case .checking:
            return "Reading your AirPods again"
        case .good, .slouching:
            return "Measuring your posture"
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
struct AirPodsRoutePicker: UIViewRepresentable {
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
/// then confirm ONLY when the posture engine actually locks in a new baseline.
private struct RecalibrateSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum FailureReason: Equatable {
        case trackingPaused
        case airPodsDisconnected
        case timedOut
    }

    enum Phase: Equatable {
        case paused
        case countdown(Int)
        case capturing
        case done
        case failed(FailureReason)
    }

    @State private var phase: Phase = .countdown(3)
    @State private var runToken = UUID()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OtterView(avatar: store.look.avatar, pose: phase == .paused ? .resting : .upright,
                          blinks: phase != .capturing)
                    .frame(height: 128)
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
                    .frame(maxWidth: 320)
                actionButtons
                    .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppBackground())
        .animation(.snappy, value: phase)
        .task(id: runToken) { await run() }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var phaseIndicator: some View {
        switch phase {
        case .paused:
            Image(systemName: "pause.fill")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(Theme.subText)
                .frame(width: 58, height: 58)
                .background(Theme.ink.opacity(0.08), in: Circle())
        case .countdown(let number):
            ZStack {
                Circle()
                    .stroke(Theme.green.opacity(0.18), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: CGFloat(number) / 3.0)
                    .stroke(Theme.green, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(number)")
                    .font(Theme.display(.title2))
                    .monospacedDigit()
                    .foregroundStyle(Theme.leafInk)
                    .contentTransition(.numericText())
            }
            .frame(width: 58, height: 58)
        case .capturing:
            ZStack {
                Circle()
                    .fill(Theme.greenLight.opacity(0.75))
                ProgressView()
                    .tint(Theme.green)
                    .controlSize(.regular)
            }
            .frame(width: 58, height: 58)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(Theme.card)
                .frame(width: 58, height: 58)
                .background(Theme.green, in: Circle())
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.card)
                .frame(width: 58, height: 58)
                .background(Theme.warn, in: Circle())
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch phase {
        case .paused:
            VStack(spacing: 8) {
                Button("Resume & set upright") {
                    store.setTracking(true)
                    runToken = UUID()
                }
                .buttonStyle(ChunkyButtonStyle())
                Button("Cancel") { dismiss() }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)
                    .frame(minHeight: 44)
            }
        case .done:
            Button("Done") { dismiss() }
                .buttonStyle(ChunkyButtonStyle())
        case .failed(let reason):
            VStack(spacing: 8) {
                Button("Try again") {
                    if reason == .trackingPaused && store.motionAvailable {
                        store.setTracking(true)
                    }
                    runToken = UUID()
                }
                .buttonStyle(ChunkyButtonStyle())
                Button("Close") { dismiss() }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)
                    .frame(minHeight: 44)
            }
        case .countdown, .capturing:
            Button("Cancel") { dismiss() }
                .font(Theme.rounded(.subheadline, .semibold))
                .foregroundStyle(Theme.subText)
                .frame(minHeight: 44)
        }
    }

    private var title: String {
        switch phase {
        case .paused: return "Tracking is paused"
        case .countdown: return "Sit upright"
        case .capturing: return "Saving your posture"
        case .done: return "Upright posture saved"
        case .failed(.airPodsDisconnected): return "AirPods disconnected"
        case .failed(.trackingPaused): return "Tracking was paused"
        case .failed(.timedOut): return "Couldn't save posture"
        }
    }

    private var subtitle: String {
        switch phase {
        case .paused:
            return "Resume tracking so Sitwell can read your AirPods and save your upright baseline."
        case .countdown:
            return "Relax your shoulders and look straight ahead."
        case .capturing:
            return "Hold still for a couple seconds while Sitwell locks in your baseline."
        case .done:
            return "Sitwell will measure leaning from this position."
        case .failed(.airPodsDisconnected):
            return "Put both AirPods back in your ears, then try again."
        case .failed(.trackingPaused):
            return "Keep tracking active during the countdown so Sitwell can capture your baseline."
        case .failed(.timedOut):
            return "Hold your head steady with both AirPods in your ears and try again."
        }
    }

    @MainActor
    private func run() async {
        guard store.motionAvailable else {
            phase = .failed(.airPodsDisconnected)
            Haptics.warning()
            return
        }
        guard store.isTrackingSession else {
            phase = .paused
            return
        }

        for n in stride(from: 3, through: 1, by: -1) {
            phase = .countdown(n)
            Haptics.tap()
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                if !store.motionAvailable {
                    phase = .failed(.airPodsDisconnected)
                    Haptics.warning()
                    return
                }
                if !store.isTrackingSession {
                    phase = .failed(.trackingPaused)
                    Haptics.warning()
                    return
                }
            }
        }

        phase = .capturing
        let startGeneration = store.calibrationGeneration
        guard store.startBaselineRecalibration() else {
            phase = .failed(store.motionAvailable ? .trackingPaused : .airPodsDisconnected)
            Haptics.warning()
            return
        }

        // Wait up to ~8.1s (covering 2s wear-settle + up to 4s calibration backstop)
        // and confirm ONLY when the engine actually commits a new baseline.
        for _ in 0..<54 {
            try? await Task.sleep(for: .milliseconds(150))
            if Task.isCancelled { return }
            if !store.motionAvailable {
                phase = .failed(.airPodsDisconnected)
                Haptics.warning()
                return
            }
            if !store.isTrackingSession {
                phase = .failed(.trackingPaused)
                Haptics.warning()
                return
            }
            if store.isBaselineCalibrated && store.calibrationGeneration > startGeneration {
                phase = .done
                Haptics.success()
                return
            }
        }

        phase = .failed(.timedOut)
        Haptics.warning()
    }
}


struct TurtleNamePrompt: View {
    @Environment(\.dismiss) private var dismiss
    let avatar: Avatar
    let save: (String) -> Void
    @State private var name: String
    @FocusState private var nameFocused: Bool

    init(avatar: Avatar, initialName: String, save: @escaping (String) -> Void) {
        self.avatar = avatar
        self.save = save
        _name = State(initialValue: initialName)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 14) {
            OtterView(avatar: avatar, pose: .upright)
                .frame(width: 104, height: 94)
                .background(Circle().fill(Theme.greenLight).frame(width: 112, height: 112))

            Text("Rename your companion")
                .font(Theme.display(.title2))
                .foregroundStyle(Theme.ink)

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
                Button("Cancel") { dismiss() }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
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

/// Quick sheet from Today to choose a Focus Soundscape, volume, and background chime.
struct FocusSoundSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.companionTint) private var companionTint
    @Environment(\.dismiss) private var dismiss

    private var settings: Binding<PostureSettings> {
        Binding(get: { store.settings }, set: { store.updateSettings($0) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Focus Sound")
                        .font(Theme.display(.title2))
                        .foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.leafInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Theme.greenLight, in: Capsule())
                        .frame(minHeight: 44)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: settings.focusSoundEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Focus Sound")
                                .font(Theme.rounded(.headline, .bold))
                                .foregroundStyle(Theme.ink)
                            Text("Needed to track in the background or with the screen locked. When it's off, tracking stops as soon as you leave Sitwell.")
                                .font(Theme.rounded(.caption, .medium))
                                .foregroundStyle(Theme.subText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(companionTint)
                }
                .cardStyle(14)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Soundscape")
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.ink)
                    HStack(spacing: 8) {
                        ForEach(FocusSoundKind.allCases) { kind in
                            let selected = store.settings.focusSoundKind == kind
                            Button {
                                var updated = store.settings
                                updated.focusSoundKind = kind
                                store.updateSettings(updated)
                                Haptics.tap()
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: kind.symbol)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(selected ? Theme.leafInk : Theme.subText)
                                    Text(kind.title)
                                        .font(Theme.rounded(.caption, .bold))
                                        .foregroundStyle(selected ? Theme.leafInk : Theme.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                    Text(kind.subtitle)
                                        .font(Theme.rounded(.caption2, .medium))
                                        .foregroundStyle(Theme.subText)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                                .frame(maxWidth: .infinity, minHeight: 74)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? Theme.greenLight : Theme.paper,
                                    in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                                        .stroke(selected ? Theme.green : Theme.hairline, lineWidth: selected ? 1.5 : 1)
                                )
                            }
                            .buttonStyle(SitwellPress())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }

                    Divider()

                    VStack(spacing: 4) {
                        HStack {
                            Label("Volume", systemImage: "speaker.wave.2.fill")
                                .font(Theme.rounded(.subheadline, .semibold))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text("\(Int((store.settings.focusSoundVolume * 100).rounded()))%")
                                .font(Theme.rounded(.subheadline, .bold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(companionTint.opacity(0.12), in: Capsule())
                        }
                        Slider(value: settings.focusSoundVolume,
                               in: PostureSettings.minFocusSoundVolume...PostureSettings.maxFocusSoundVolume,
                               step: 0.05)
                            .tint(companionTint)
                            .accessibilityLabel("Focus Sound volume")
                            .accessibilityValue("\(Int((store.settings.focusSoundVolume * 100).rounded())) percent")
                        // Centre mark: the middle of the slider is the normal level.
                        VStack(spacing: 1) {
                            Capsule().fill(Theme.subText).frame(width: 2, height: 5)
                            Text("Normal")
                                .font(Theme.rounded(.caption2, .medium))
                                .foregroundStyle(Theme.subText)
                                .lineLimit(1)
                        }
                        .accessibilityHidden(true)
                    }
                }
                .cardStyle(14)

                VStack(spacing: 12) {
                    Toggle(isOn: settings.focusSoundMixWithOthers) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mix with other audio")
                                .font(Theme.rounded(.subheadline, .semibold))
                                .foregroundStyle(Theme.ink)
                            Text("Play softly alongside music, podcasts, or videos.")
                                .font(Theme.rounded(.caption, .medium))
                                .foregroundStyle(Theme.subText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(companionTint)

                    Divider()

                    Toggle(isOn: settings.focusSoundPostureChime) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gentle posture chime")
                                .font(Theme.rounded(.subheadline, .semibold))
                                .foregroundStyle(Theme.ink)
                            Text("Play a soft two-note chime when you lean past your limit.")
                                .font(Theme.rounded(.caption, .medium))
                                .foregroundStyle(Theme.subText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(companionTint)

                    if store.focusSound.isPlaying && store.settings.focusSoundPostureChime {
                        Button {
                            _ = store.focusSound.playPostureChime()
                        } label: {
                            Label("Preview chime", systemImage: "bell.and.waves.left.and.right.fill")
                        }
                        .buttonStyle(QuietButtonStyle(tint: Theme.leafInk))
                    }
                }
                .cardStyle(14)

                if TrackingLog.isEnabled {
                    // Debug, TestFlight and App Review builds only.
                    Button("Copy diagnostic log") {
                        UIPasteboard.general.string = TrackingLog.text()
                        Haptics.success()
                    }
                    .buttonStyle(QuietButtonStyle(tint: Theme.leafInk))
                }
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(AppBackground())
    }
}
