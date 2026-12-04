import SwiftUI
import StoreKit

/// Settings, in the app's own card style: your turtle up top, then posture,
/// reminders and auto-start as quiet grouped cards, and — in developer builds
/// only — a Debug card.
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool
    @State private var showPremium = false
    @State private var webDestination: InAppWebDestination?
    #if DEBUG
    @State private var simPitch: Double = 0
    @State private var simRoll: Double = 0
    #endif

    private var settings: Binding<PostureSettings> {
        Binding(get: { store.settings }, set: { store.updateSettings($0) })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        youCard
                        companionCard
                        premiumCard
                        postureCard
                        remindersCard
                        legalCard
                        #if DEBUG
                        debugCard
                        #endif
                        Text("History stays on this iPhone.")
                            .font(Theme.rounded(.footnote))
                            .foregroundStyle(Theme.subText)
                            .padding(.horizontal, 6)
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
                #if DEBUG
                // SC_SCROLL=bottom opens scrolled to the end, for screenshots.
                .defaultScrollAnchor(ProcessInfo.processInfo.environment["SC_SCROLL"] == "bottom" ? .bottom : .top)
                #endif
            }
            .toolbar(.hidden, for: .navigationBar)
            .tint(Theme.green)
            .onAppear { nameDraft = store.game.activeTurtleName.isEmpty ? store.displayName : store.game.activeTurtleName }
        }
        .sheet(isPresented: $showPremium) {
            PremiumSheet()
                .environmentObject(store)
                .presentationDetents([.large])
        }
        .sheet(item: $webDestination) { destination in
            InAppWebSheet(destination: destination)
        }
    }

    // MARK: Turtle

    /// The one bold card: the turtle currently being raised and its name.
    private var youCard: some View {
        HStack(spacing: 16) {
            OtterHeadView(avatar: store.look.avatar, centersTurtleFace: true)
                .frame(width: 84, height: 84)
                .background(Theme.paper, in: Circle())
                .clipShape(Circle())
                .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("Companion name", text: $nameDraft)
                        .font(Theme.display(.title2))
                        .foregroundStyle(Theme.ink)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit(saveName)
                        .onChange(of: nameDraft) { _, new in if new.count > 20 { nameDraft = String(new.prefix(20)) } }
                    if nameFocused || nameDraft != store.game.activeTurtleName {
                        Button("Save", action: saveName)
                            .font(Theme.rounded(.subheadline, .bold))
                            .foregroundStyle(Theme.green)
                            .disabled(nameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    } else {
                        Image(systemName: "pencil")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.subText)
                            .accessibilityHidden(true)
                    }
                }
                Text("Your posture companion")
                    .font(Theme.rounded(.caption, .semibold))
                    .foregroundStyle(Theme.subText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(18)
    }

    private var companionCard: some View {
        SettingsGroup("Companion") {
            CompanionPicker(premium: store.premium, selection: store.look.species) { species in
                if species.requiresPremium && !store.premium.isPremiumActive {
                    showPremium = true
                } else {
                    store.selectCompanion(species)
                }
            }
            .padding(12)
        }
    }

    private func saveName() {
        store.rename(nameDraft)
        nameDraft = store.game.activeTurtleName
        nameFocused = false
    }

    // MARK: Premium

    /// Premium should have a stable home instead of only appearing after someone reaches
    /// a locked analytics surface. The row remains useful after subscribing as the
    /// membership-management entry point.
    private var premiumCard: some View {
        SettingsGroup("Sitwell Premium", footer: "Deeper posture clarity.") {
            Button { showPremium = true } label: {
                RowLabel(icon: store.premium.isPremiumActive ? "checkmark.seal.fill" : "sparkles",
                         tint: store.premium.isPremiumActive ? Theme.green : Theme.coin,
                         title: store.premium.isPremiumActive ? "Premium active" : "Explore Premium",
                         subtitle: premiumSubtitle) {
                    HStack(spacing: 5) {
                        if store.premium.isPremiumActive, let planPrice = store.premium.activePlanPrice {
                            Text(planPrice)
                                .font(Theme.rounded(.caption, .bold))
                                .foregroundStyle(Theme.green)
                        } else if !store.premium.isPremiumActive, let product = store.premium.products.first {
                            Text(product.displayPrice)
                                .font(Theme.rounded(.caption, .bold))
                                .foregroundStyle(Theme.coin)
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Theme.subText)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Sitwell Premium plans and membership details.")
        }
        .task {
            if store.premium.products.isEmpty {
                await store.premium.refresh()
            }
        }
    }

    private var premiumSubtitle: String {
        if store.premium.isPremiumActive {
            if let planPrice = store.premium.activePlanPrice {
                return "Current plan: \(planPrice)."
            }
            return "Your deeper insights are unlocked."
        }
        return "Personal patterns and session graphs."
    }

    // MARK: Posture

    private var postureCard: some View {
        SettingsGroup("Posture", footer: "Choose when Sitwell nudges you.") {
            SliderRow(icon: "angle", tint: Theme.green, title: "Slouch threshold",
                      value: "\(Int(store.settings.thresholdDegrees))°", binding: settings.thresholdDegrees, range: 8...30, step: 1)
            RowDivider()
            SliderRow(icon: "timer", tint: Theme.green, title: "Hold for",
                      value: "\(Int(store.settings.sustainedSeconds))s", binding: settings.sustainedSeconds,
                      range: 0...60, step: 1, centeredAt: 5)
            RowDivider()
            SliderRow(icon: "moon.zzz", tint: Theme.green, title: "Quiet after a reminder",
                      value: "\(Int(store.settings.cooldownSeconds))s", binding: settings.cooldownSeconds,
                      range: 0...120, step: 5, centeredAt: 5)
        }
    }

    // MARK: Reminders

    private var remindersCard: some View {
        SettingsGroup("Reminders", footer: "Delivery and sound follow iPhone Settings.") {
            ToggleRow(icon: "figure.stand", tint: Theme.coin, title: "Slouch reminders", isOn: settings.alertBanner)
            RowDivider()
            ToggleRow(icon: "airpods", tint: Theme.coin, title: "Session start & end", isOn: settings.sessionNotices)
            RowDivider()
            ToggleRow(icon: "iphone.radiowaves.left.and.right", tint: Theme.coin, title: "Vibrate while the app is open",
                      isOn: settings.alertHaptics)
            RowDivider()
            notificationSettingsRow
        }
    }

    private var notificationSettingsRow: some View {
        Button {
            if store.notificationsAuthorized == nil {
                Task { await store.requestNotifications() }
            } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            RowLabel(icon: "gear", tint: Theme.subText,
                     title: store.notificationsAuthorized == nil ? "Allow notifications" : "iPhone notification settings") {
                Image(systemName: store.notificationsAuthorized == nil ? "chevron.right" : "arrow.up.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.subText)
            }
        }
        .buttonStyle(.plain)
    }

    private var legalCard: some View {
        SettingsGroup("Help & legal") {
            legalLink("questionmark.circle", title: "Support", destination: AppLinks.support)
            RowDivider()
            legalLink("hand.raised", title: "Privacy Policy", destination: AppLinks.privacy)
            RowDivider()
            legalLink("doc.text", title: "Terms of Use", destination: AppLinks.terms)
        }
    }

    private func legalLink(_ icon: String, title: String, destination: URL) -> some View {
        Button {
            webDestination = InAppWebDestination(title: title, url: destination)
        } label: {
            RowLabel(icon: icon, tint: Theme.subText, title: title) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.subText)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Debug (developer builds only)

    #if DEBUG
    private var debugCard: some View {
        SettingsGroup("Debug", footer: "Developer builds only.") {
            ToggleRow(icon: "ladybug.fill", tint: Theme.subText, title: "Debug mode", isOn: Binding(
                get: { store.debugMode },
                set: { store.setDebugMode($0) }
            ))
            if store.debugMode {
                VStack(alignment: .leading, spacing: 10) {
                    Text(store.motionDiagnostics)
                        .font(.caption2.monospaced()).foregroundStyle(Theme.subText)
                    Button("Add 200 stars") { store.addDebugCredits(200) }
                    Button("Graduate turtle") { store.debugGraduateTurtle() }
                    Button("Seed sample calendar") { store.seedDebugCalendar() }
                    Button("Friend says: sit up") {
                        Task {
                            if await NotificationManager.shared.authorization() == nil {
                                await store.requestNotifications()
                            }
                            store.social.debugReceiveIncomingNudge()
                        }
                    }
                    Toggle("Demo friends (no iCloud)", isOn: Binding(
                        get: { store.social.usingDemo },
                        set: { store.social.setDemo($0) }
                    ))
                    Toggle("Premium preview", isOn: Binding(
                        get: { store.premium.debugPremiumOverride },
                        set: { enabled in
                            store.premium.debugPremiumOverride = enabled
                            if enabled && store.dailyLog.isEmpty {
                                store.seedDebugCalendar()
                            }
                        }
                    ))
                    Toggle("Use simulated head motion", isOn: Binding(
                        get: { store.usingSimulatedSource },
                        set: { store.setUsingSimulatedSource($0) }
                    ))
                    if store.usingSimulatedSource {
                        Text("Simulated forward tilt: \(Int(simPitch))°")
                            .onAppear {
                                simPitch = store.simulatedSource.pitch
                                simRoll = store.simulatedSource.roll
                            }
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.subText)
                        Slider(value: $simPitch, in: -10...45, step: 1)
                            .onChange(of: simPitch) { _, new in store.simulatedSource.setPitch(new) }
                        Text("Simulated lateral tilt: \(Int(simRoll))° (− left / + right)")
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.subText)
                        Slider(value: $simRoll, in: -45...45, step: 1)
                            .onChange(of: simRoll) { _, new in store.simulatedSource.setRoll(new) }
                    }
                }
                .font(Theme.rounded(.subheadline))
                .foregroundStyle(Theme.ink)
                .padding(14)
            }
        }
    }
    #endif
}

/// Friend-specific privacy and nudge behavior lives primarily on the Friends screen.
/// Settings keeps the same controls as a collapsed secondary entry point.
struct FriendSettingsPanel: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var social: SocialStore
    private let collapsible: Bool
    @State private var isExpanded: Bool
    @State private var confirmDeleteData = false

    init(collapsedByDefault: Bool = false) {
        collapsible = collapsedByDefault
        _isExpanded = State(initialValue: !collapsedByDefault)
    }

    private var settings: Binding<PostureSettings> {
        Binding(get: { store.settings }, set: { store.updateSettings($0) })
    }

    var body: some View {
        SettingsGroup("Friend settings", footer: "Live status only. History stays private.") {
            if !social.isFriendsEnabled {
                Button {
                    Task { await social.enableFriends() }
                } label: {
                    RowLabel(icon: "person.2.badge.plus", tint: Theme.friend,
                             title: "Enable Friends") {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.subText)
                    }
                }
                .buttonStyle(.plain)
            } else {
                if collapsible {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.2.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.friend)
                                .frame(width: 32, height: 32)
                                .background(Theme.friend.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Text("Sharing, safety & data")
                                .font(Theme.rounded(.body, .medium))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.subText)
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if isExpanded {
                    if collapsible { RowDivider() }
                    friendRows
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .confirmationDialog("Delete Friends data?", isPresented: $confirmDeleteData,
                            titleVisibility: .visible) {
            Button("Delete Friends Data", role: .destructive) {
                Task { await social.deleteFriendsData() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your Friends profile and connections from iCloud, clears local friend activity, and turns Friends off. Your posture history is not affected.")
        }
    }

    @ViewBuilder
    private var friendRows: some View {
        ToggleRow(icon: "dot.radiowaves.left.and.right", tint: Theme.friend,
                  title: "Show my live status", isOn: settings.shareLiveStatus)
        RowDivider()
        ToggleRow(icon: "exclamationmark.bubble.fill", tint: Theme.friend,
                  title: "Tell friends when I slouch", isOn: settings.shareSlouchAlerts)
        if store.settings.shareSlouchAlerts {
            RowDivider()
            SliderRow(icon: "hourglass", tint: Theme.friend, title: "After slouching for",
                      value: "\(Int(store.settings.friendAlertMinutes)) min",
                      binding: settings.friendAlertMinutes, range: 2...20, step: 1)
        }
        RowDivider()
        ToggleRow(icon: "person.2.fill", tint: Theme.friend,
                  title: "Alert me when friends slouch", isOn: $social.receiveSlouchAlerts)
        RowDivider()
        SliderRow(icon: "hand.wave.fill", tint: Theme.friend,
                  title: "Nudge cooldown",
                  value: "\(Int(store.settings.nudgeCooldownMinutes)) min",
                  binding: settings.nudgeCooldownMinutes, range: 1...30, step: 1)
        RowDivider()
        Button { confirmDeleteData = true } label: {
            RowLabel(icon: "trash.fill", tint: Theme.danger,
                     title: "Delete Friends data") {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.danger)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Building blocks

private struct CompanionPicker: View {
    @ObservedObject var premium: PremiumStore
    let selection: Species
    let select: (Species) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Species.allCases) { species in
                let selected = selection == species
                let locked = species.requiresPremium && !premium.isPremiumActive
                let shape = RoundedRectangle(cornerRadius: Theme.tileRadius)
                Button { select(species) } label: {
                    VStack(spacing: 5) {
                        Image(OtterSprite.name(Avatar(species: species), "Idle", 0))
                            .resizable()
                            .scaledToFit()
                            .frame(height: 61)
                            .accessibilityHidden(true)
                        HStack(spacing: 3) {
                            if locked || selected {
                                Image(systemName: locked ? "lock.fill" : "checkmark")
                            }
                            Text(species.name)
                        }
                        .font(Theme.rounded(.caption, .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .background(selected ? Theme.companionWash(species) : Theme.paper.opacity(0.45), in: shape)
                    .overlay(shape.strokeBorder(selected ? Theme.companionAccent(species) : Theme.hairline))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(species.name)
                .accessibilityValue(locked ? "Premium" : "")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// A titled card of rows with an optional footnote under it.
fileprivate struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
            if let footer {
                Text(footer)
                    .font(Theme.rounded(.caption))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
        }
    }
}

/// The small tinted square that leads every row.
private struct IconTile: View {
    let icon: String
    let tint: Color
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: Theme.tileRadius - 3, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct RowLabel<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    init(icon: String, tint: Color, title: String, subtitle: String? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon; self.tint = tint; self.title = title; self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            IconTile(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.rounded(.body, .medium))
                    .foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.rounded(.caption))
                        .foregroundStyle(Theme.subText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }
}

fileprivate struct ToggleRow: View {
    let icon: String
    let tint: Color
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        RowLabel(icon: icon, tint: tint, title: title) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(Theme.green)
        }
        .accessibilityElement(children: .combine)
    }
}

fileprivate struct SliderRow: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    let binding: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double
    var centeredAt: Double? = nil

    private var sliderBinding: Binding<Double> {
        guard let centeredAt else { return binding }
        let maxValue = range.upperBound
        return Binding(
            get: {
                let value = min(max(binding.wrappedValue, range.lowerBound), maxValue)
                if value <= centeredAt {
                    return 0.5 * (value - range.lowerBound) / max(centeredAt - range.lowerBound, 0.001)
                }
                return 0.5 + 0.5 * (value - centeredAt) / max(maxValue - centeredAt, 0.001)
            },
            set: { position in
                let value: Double
                if position <= 0.5 {
                    value = range.lowerBound + (position / 0.5) * (centeredAt - range.lowerBound)
                } else {
                    value = centeredAt + ((position - 0.5) / 0.5) * (maxValue - centeredAt)
                }
                binding.wrappedValue = (value / step).rounded() * step
            }
        )
    }

    var body: some View {
        VStack(spacing: -4) {
            RowLabel(icon: icon, tint: tint, title: title) {
                Text(value)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                    .monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(tint.opacity(0.12), in: Capsule())
            }
            Slider(value: sliderBinding,
                   in: centeredAt == nil ? range : 0...1,
                   step: centeredAt == nil ? step : step / range.upperBound)
                .tint(tint)
                .padding(.leading, 58)
                .padding(.trailing, 14)
                .padding(.bottom, 12)
                .accessibilityLabel(title)
                .accessibilityValue(value)
        }
    }
}

fileprivate struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 58)
    }
}

struct PremiumSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var webDestination: InAppWebDestination?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                premiumHero

                if store.premium.isPremiumActive {
                    activeMembershipCard
                } else {
                    planContent
                }

                legalFooter
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .task {
            if store.premium.products.isEmpty && !store.premium.isPremiumActive {
                await store.premium.refresh()
            }
        }
        .sheet(item: $webDestination) { destination in
            InAppWebSheet(destination: destination)
        }
        .alert("Premium", isPresented: Binding(
            get: { store.premium.message != nil },
            set: { if !$0 { store.premium.message = nil } }
        )) {
            Button("OK", role: .cancel) { store.premium.message = nil }
        } message: {
            Text(store.premium.message ?? "")
        }
    }

    private var premiumHero: some View {
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: store.premium.isPremiumActive ? "checkmark.circle.fill" : "sparkles")
                Text(store.premium.isPremiumActive ? "MEMBERSHIP ACTIVE" : "SITWELL PREMIUM")
            }
            .font(Theme.rounded(.caption, .heavy))
            .tracking(0.9)
            .foregroundStyle(store.premium.isPremiumActive ? Theme.green : Theme.coin)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background((store.premium.isPremiumActive ? Theme.green : Theme.coin).opacity(0.13), in: Capsule())

            Text(store.premium.isPremiumActive ? "Your posture, in focus." : "Sit better.\nSee the change.")
                .font(Theme.display(.largeTitle))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(store.premium.isPremiumActive
                 ? "Your movement story is ready."
                 : "A clearer picture of how you sit.")
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)

            PremiumPreviewArtwork(active: store.premium.isPremiumActive)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.coinLight.opacity(0.9), Theme.card, Theme.companionWash(.turtle)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Theme.coin.opacity(0.22), lineWidth: 1)
        }
    }

    private var activeMembershipCard: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Theme.green)
                .frame(width: 44, height: 44)
                .background(Theme.green.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("Premium is ready")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Text(store.premium.activePlanPrice.map { "Current plan: \($0)." }
                     ?? "Your session graphs and personalized patterns are unlocked on this Apple ID.")
                    .font(Theme.rounded(.footnote, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .cardStyle(15)
    }

    @ViewBuilder
    private var planContent: some View {
        if store.premium.isLoading && store.premium.products.isEmpty {
            VStack(spacing: 10) {
                ProgressView().tint(Theme.accent)
                Text("Loading plans…")
                    .font(Theme.rounded(.footnote, .medium))
                    .foregroundStyle(Theme.subText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading Premium plans")
        } else if store.premium.products.isEmpty {
            VStack(spacing: 10) {
                Label("Plans are not ready yet", systemImage: "clock.badge.exclamationmark")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text("Please check again in a moment. Your tracking data stays safely on this iPhone.")
                    .font(Theme.rounded(.caption))
                    .foregroundStyle(Theme.subText)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await store.premium.refresh() } }
                    .buttonStyle(QuietButtonStyle(tint: Theme.accent))
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(Theme.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        } else {
            let monthly = store.premium.products.filter { $0.id == PremiumStore.monthlyID }
            ForEach(monthly.isEmpty ? Array(store.premium.products.prefix(1)) : monthly, id: \.id) { product in
                Button {
                    Task { await store.premium.purchase(product) }
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("MONTHLY MEMBERSHIP")
                                    .font(Theme.rounded(.caption2, .heavy))
                                    .tracking(0.6)
                                    .foregroundStyle(Theme.coin)
                                Text("Cancel anytime")
                                    .font(Theme.rounded(.caption, .medium))
                                    .foregroundStyle(Theme.subText)
                            }
                            Spacer(minLength: 10)
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(product.displayPrice)
                                    .font(Theme.display(.title2))
                                    .foregroundStyle(Theme.ink)
                                Text("per month")
                                    .font(Theme.rounded(.caption2, .medium))
                                    .foregroundStyle(Theme.subText)
                            }
                        }
                        HStack {
                            Text(store.premium.isLoading ? "Starting…" : "Start Premium")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.card)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                            .stroke(Theme.coin.opacity(0.42), lineWidth: 1.5)
                    }
                }
                .buttonStyle(.plain)
                .disabled(store.premium.isLoading)
                .opacity(store.premium.isLoading ? 0.6 : 1)
                .accessibilityLabel("Subscribe to \(product.displayName) for \(product.displayPrice)")
            }
        }
    }

    private var legalFooter: some View {
        VStack(spacing: 5) {
            if !store.premium.isPremiumActive {
                Text("Renews until canceled.")
                    .font(Theme.rounded(.caption2))
                    .foregroundStyle(Theme.subText)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 14) {
                if !store.premium.isPremiumActive {
                    Button("Restore") { Task { await store.premium.restore() } }
                        .disabled(store.premium.isLoading)
                }
                Button("Privacy Policy") {
                    webDestination = InAppWebDestination(title: "Privacy Policy", url: AppLinks.privacy)
                }
                Button("Terms of Use") {
                    webDestination = InAppWebDestination(title: "Terms of Use", url: AppLinks.terms)
                }
                Button(store.premium.isPremiumActive ? "Done" : "Not now") { dismiss() }
            }
            .font(Theme.rounded(.caption2, .semibold))
            .foregroundStyle(Theme.green)
        }
    }

}

/// A quiet visual cue for the deeper view Premium unlocks. It avoids duplicating the
/// analytics feature list as another wall of text on a purchase screen.
private struct PremiumPreviewArtwork: View {
    let active: Bool
    private let heights: [CGFloat] = [0.32, 0.47, 0.41, 0.66, 0.54, 0.78, 0.62, 0.83, 0.72]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(heights.enumerated()), id: \.offset) { index, height in
                Capsule()
                    .fill(index == 7 ? Theme.coin : Theme.green.opacity(active ? 0.72 : 0.42))
                    .frame(maxWidth: .infinity)
                    .frame(height: 74 * height)
                }
            }
            Rectangle().fill(Theme.ink.opacity(0.10)).frame(height: 1)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .bottom)
        .background(Theme.card.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(Theme.ink.opacity(0.06), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
