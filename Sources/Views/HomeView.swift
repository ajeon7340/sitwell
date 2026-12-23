import SwiftUI
import UIKit
import AVKit

/// Today: your turtle mirrors your posture live, followed by one compact dashboard.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.companionTint) private var companionTint
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showConnectHeadphones = false
    @State private var bannerVisible = false
    @State private var recalibrating = false
    @State private var showTurtleNamePrompt = false
    @State private var turtleNameDraft = ""

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    if premium.allowsAds {
                        TodayAdBanner()
                    }
                    GeometryReader { proxy in
                        ScrollView {
                            dashboardLayout(heroMinimumHeight: compactHeroHeight(for: proxy.size.height))
                                .frame(minHeight: proxy.size.height, alignment: .top)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollIndicators(.hidden)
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
                    .presentationDetents([.medium])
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
        }
    }

    /// Reserve enough vertical room for live posture and the daily goal.
    private func compactHeroHeight(for screenHeight: CGFloat) -> CGFloat {
        let needsAlerts = (store.settings.alertBanner || store.settings.sessionNotices)
            && store.notificationsAuthorized != true
        let controls: CGFloat = needsAlerts ? 330 : 277   // + the open-app notice
        return max(dynamicTypeSize.isAccessibilitySize ? 232 : 174, screenHeight - controls)
    }

    private func dashboardLayout(heroMinimumHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            hero(minimumHeight: heroMinimumHeight)
            if (store.settings.alertBanner || store.settings.sessionNotices),
               store.notificationsAuthorized != true {
                alertsCard
            }
            dashboardCard
            Text(AppStore.openAppNotice)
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

    private func hero(minimumHeight: CGFloat) -> some View {
        CompanionScene(look: store.look, pose: store.otterPose,
                       recoveryStretchStart: store.recoveryStretchStart,
                       recoveryStartProgress: store.recoveryStartProgress,
                       connectionWakeStart: store.connectionWakeStart,
                       connectionSleepStart: store.connectionSleepStart,
                       walking: store.companionIsWalking,
                       speaking: false,
                       characterVerticalOffset: 0,
                       characterWidthFraction: bannerVisible ? 0.68 : 0.87,
                       characterHeightFraction: bannerVisible ? 0.70 : 0.91,
                       fillsContainer: true,
                       backgroundColor: companionTint.opacity(0.08))
            .equatable()
            // Let the companion be the visual focus. The height is calculated from
            // the available screen so normal iPhones feel full without pushing the
            // live controls below the fold; short/accessibility layouts can scroll.
            .frame(maxWidth: .infinity)
            .frame(height: minimumHeight)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(isSlouchingNow ? Theme.warn : Theme.hairline, lineWidth: isSlouchingNow ? 2.5 : 1)
                    // Only the state border should ease. Animating the complete hero
                    // crossfaded labels and layout during rapid posture changes, which
                    // produced ghosted text in a screen recording.
                    .animation(.easeInOut(duration: 0.15), value: isSlouchingNow)
            )
            .overlay(alignment: .topLeading) {
                StatusPill(text: heroStatus, color: statusColor)
                    .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    turtleNameDraft = store.game.companionName
                    showTurtleNamePrompt = true
                } label: {
                    Text(store.game.companionName)
                        .font(Theme.rounded(.caption, .bold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1).truncationMode(.tail)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.card.opacity(0.94), in: Capsule())
                        .frame(maxWidth: 99, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SitwellPress())
                .accessibilityLabel("Rename \(store.game.companionName)")
                .padding(.trailing, 10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .onTapGesture { openUprightSetup() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your \(store.look.species.rawValue). \(heroStatus). Set upright posture.")
            .accessibilityHint("Double tap to save your upright posture baseline.")
            .accessibilityAddTraits(.isButton)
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
                            .background(tracking ? Theme.subText : companionTint, in: Circle())
                    }
                    .buttonStyle(SitwellPress())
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

            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                postureStat(CalendarView.duration(goodSeconds), "Upright", Theme.leafInk)
                postureStat(CalendarView.duration(slouchSeconds), "Leaning", Theme.warnEdge)
                postureStat(trackedSeconds > 0 ? "\(goodPercent)%" : "–", "Upright %", Theme.ink)
            }
            .padding(.vertical, 3)
            Divider()
            dailyGoal(today ?? DayRecord())
        }
        .cardStyle(14)
    }

    private func dailyGoal(_ record: DayRecord) -> some View {
        let minutes = Int(min(DayRecord.dailyGoalMinutes, max(0, record.good / 60)))
        let reached = record.metDailyGoal
        return VStack(spacing: 7) {
            HStack {
                Label(reached ? "Daily goal reached" : "Upright goal", systemImage: reached ? "checkmark.circle.fill" : "target")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text("\(minutes) / 60 min")
                    .font(Theme.rounded(.subheadline, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
            }
            ProgressView(value: record.dailyGoalProgress)
                .tint(companionTint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily upright goal")
        .accessibilityValue(reached ? "One hour reached" : "\(minutes) of 60 minutes")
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
        if store.motionAccessDeferred {
            Button("Allow") { store.requestDeferredMotionAccess() }
                .font(Theme.rounded(.subheadline, .bold))
                .frame(minWidth: Theme.controlSize, minHeight: Theme.controlSize)
                .accessibilityLabel("Allow Motion access")
        } else if store.motionBlockedReason == .permissionDenied {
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
            .buttonStyle(SitwellPress())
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
        if store.motionAccessDeferred { return "Allow motion to start tracking" }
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
