import SwiftUI
import StoreKit

/// Settings, in the app's own card style: your turtle up top, then posture,
/// reminders and auto-start as quiet grouped cards, and — in developer builds
/// only — a Debug card.
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var ads: SitwellAds
    @Environment(\.companionTint) private var companionTint
    @State private var nameDraft = ""
    @State private var access = DeviceAccess.current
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
                    VStack(alignment: .leading, spacing: 16) {
                        ScreenHeader(title: "Settings") {}
                        youCard
                        companionCard
                        premiumCard
                        postureCard
                        focusSoundCard
                        remindersCard
                        SettingsGroup("Access & devices") {
                            DeviceAccessControls(access: $access, inSettings: true)
                        }
                        if ads.needsPrivacyOptions && !store.premium.isPremiumActive {
                            Button("Ad privacy choices") {
                                Task { await ads.showPrivacyOptions() }
                            }
                            .frame(minHeight: 44)
                            .cardStyle()
                        }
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
            .tint(companionTint)
            .onAppear {
                nameDraft = store.game.companionName
                #if DEBUG
                // SC_SHEET=premium opens the Premium plans, for screenshots.
                if ProcessInfo.processInfo.environment["SC_SHEET"] == "premium" { showPremium = true }
                #endif
            }
            .onChange(of: store.game.companionName) { previous, name in
                if nameDraft == previous || !nameFocused { nameDraft = name }
            }
        }
        .sheet(isPresented: $showPremium) {
            PremiumSheet()
                .environmentObject(store)
        }
        .sheet(item: $webDestination) { destination in
            InAppWebSheet(destination: destination)
        }
    }

    // MARK: Turtle

    /// The one bold card: the turtle currently being raised and its name.
    private var youCard: some View {
        HStack(spacing: 16) {
            Image(OtterSprite.name(store.look.avatar, "Idle", 0))
                .resizable()
                .scaledToFit()
                .frame(width: 76, height: 76)
                .background(Theme.companionWash(store.look.species), in: Circle())
                .accessibilityHidden(true)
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
                    if nameFocused || nameDraft != store.game.companionName {
                        Button("Save", action: saveName)
                            .font(Theme.rounded(.subheadline, .bold))
                            .foregroundStyle(Theme.leafInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Theme.greenLight, in: Capsule())
                            .frame(minHeight: 44)
                            .disabled(nameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            .opacity(nameDraft.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
                    } else {
                        Button { nameFocused = true } label: {
                            Image(systemName: "pencil")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.subText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Rename companion")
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
        store.renameCompanion(nameDraft)
        nameDraft = store.game.companionName
        nameFocused = false
    }

    // MARK: Premium

    /// Premium should have a stable home instead of only appearing after someone reaches
    /// a locked analytics surface. The row remains useful after subscribing as the
    /// membership-management entry point.
    private var premiumCard: some View {
        SettingsGroup("Sitwell Premium") {
            Button { showPremium = true } label: {
                RowLabel(icon: store.premium.isPremiumActive ? "checkmark.seal.fill" : "sparkles",
                         tint: store.premium.isPremiumActive ? Theme.green : Theme.coin,
                         title: store.premium.isPremiumActive ? "Premium active" : "Explore Premium",
                         subtitle: premiumSubtitle) {
                    HStack(spacing: 5) {
                        if store.premium.isPremiumActive, let planPrice = store.premium.activePlanPrice {
                            Text(planPrice)
                                .font(Theme.rounded(.caption, .bold))
                                .foregroundStyle(Theme.greenText)
                        } else if !store.premium.isPremiumActive, let product = store.premium.products.first {
                            Text(product.displayPrice + (product.id == PremiumStore.yearlyID ? " / yr" : " / mo"))
                                .font(Theme.rounded(.caption, .bold))
                                .foregroundStyle(Theme.coinText)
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
            return "Your deeper insights are unlocked."
        }
        return "Personal patterns and session graphs."
    }

    // MARK: Posture

    private var postureCard: some View {
        SettingsGroup("Posture", footer: "Adjust lean angle, hold time, and repeat spacing.") {
            SliderRow(icon: "angle", tint: companionTint, title: "Slouch threshold",
                      value: "\(Int(store.settings.thresholdDegrees))°", binding: settings.thresholdDegrees, range: 8...30, step: 1)
            RowDivider()
            SliderRow(icon: "timer", tint: companionTint, title: "Hold for",
                      value: "\(Int(store.settings.sustainedSeconds))s", binding: settings.sustainedSeconds,
                      range: 0...60, step: 1, centeredAt: 5)
            RowDivider()
            SliderRow(icon: "moon.zzz", tint: companionTint, title: "Quiet after a reminder",
                      value: "\(Int(store.settings.cooldownSeconds))s", binding: settings.cooldownSeconds,
                      range: 0...120, step: 5, centeredAt: 5)
        }
    }

    // MARK: Focus Sound

    private var focusSoundCard: some View {
        SettingsGroup("Focus Sound",
                      footer: "Plays calm ambient audio so iOS keeps AirPods posture tracking active in the background and when your screen locks.") {
            ToggleRow(icon: store.settings.focusSoundKind.symbol, tint: companionTint,
                      title: "Background Focus Sound", isOn: settings.focusSoundEnabled)
            RowDivider()
            HStack(spacing: 8) {
                ForEach(FocusSoundKind.allCases) { kind in
                    let selected = store.settings.focusSoundKind == kind
                    Button {
                        var updated = store.settings
                        updated.focusSoundKind = kind
                        store.updateSettings(updated)
                        Haptics.tap()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: kind.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(selected ? Theme.leafInk : Theme.subText)
                            Text(kind.title)
                                .font(Theme.rounded(.caption, .semibold))
                                .foregroundStyle(selected ? Theme.leafInk : Theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 6)
                        .background(
                            selected ? Theme.greenLight : Theme.paper.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                                .stroke(selected ? Theme.green : Theme.hairline, lineWidth: selected ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(SitwellPress())
                    .accessibilityLabel(kind.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            RowDivider()
            SliderRow(icon: "speaker.wave.2.fill", tint: companionTint, title: "Sound volume",
                      value: "\(Int((store.settings.focusSoundVolume * 100).rounded()))%",
                      binding: settings.focusSoundVolume,
                      range: PostureSettings.minFocusSoundVolume...PostureSettings.maxFocusSoundVolume,
                      step: 0.05)
            RowDivider()
            ToggleRow(icon: "music.note.list", tint: companionTint,
                      title: "Mix with other audio", isOn: settings.focusSoundMixWithOthers)
            RowDivider()
            ToggleRow(icon: "bell.and.waves.left.and.right.fill", tint: companionTint,
                      title: "Gentle posture chime", isOn: settings.focusSoundPostureChime)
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
        }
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

struct RowLabel<Trailing: View>: View {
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
            Group {
                if centeredAt == nil {
                    Slider(value: sliderBinding, in: range, step: step)
                } else {
                    // Nonlinear centered sliders snap to `step` inside `sliderBinding.set`,
                    // avoiding coarse `step / upperBound` quantization jumps.
                    Slider(value: sliderBinding, in: 0...1)
                }
            }
                .tint(tint)
                .padding(.leading, 58)
                .padding(.trailing, 14)
                .padding(.bottom, 12)
                .accessibilityLabel(title)
                .accessibilityValue(value)
        }
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 58)
    }
}

struct PremiumSheet: View {
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @State private var webDestination: InAppWebDestination?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sitwell Premium")
                    .font(Theme.display(.title))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 32, height: 32)
                        .background(Theme.ink.opacity(0.07), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Meadow()
                        .frame(height: 122)
                        .overlay(alignment: .bottom) {
                            HStack(alignment: .bottom, spacing: -8) {
                                ForEach([Species.otter, .turtle, .fox]) { species in
                                    Image(OtterSprite.name(Avatar(species: species), "Idle", 0))
                                        .resizable().scaledToFit()
                                        .frame(maxWidth: 112, maxHeight: species == .turtle ? 112 : 90)
                                }
                            }
                            .padding(.bottom, 6)
                            .accessibilityHidden(true)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                    benefits
                    if typeSize.isAccessibilitySize { checkout }
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            if !typeSize.isAccessibilitySize {
                Divider()
                checkout
                    .frame(maxWidth: 500)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(Theme.card)
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.card.ignoresSafeArea())
        .presentationDetents([.large])
        .task {
            if premium.products.isEmpty && !premium.isPremiumActive {
                await premium.refresh()
            }
        }
        .sheet(item: $webDestination) { destination in
            InAppWebSheet(destination: destination)
        }
        .alert("Premium", isPresented: Binding(
            get: { premium.message != nil },
            set: { if !$0 { premium.message = nil } }
        )) {
            Button("OK", role: .cancel) { premium.message = nil }
        } message: {
            Text(premium.message ?? "")
        }
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 0) {
            benefit("clock", "Find out when you tend to lean")
            Divider()
            benefit("chart.xyaxis.line", "Revisit saved session graphs")
            Divider()
            benefit("pawprint.fill", "Choose Otter or Fox")
            if SitwellAds.isBannerConfigured {
                Divider()
                benefit("rectangle.slash", "Use Sitwell without ads")
            }
        }
    }

    private func benefit(_ symbol: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.green)
                .frame(width: 34, height: 34)
                .background(Theme.green.opacity(0.1), in: Circle())
                .accessibilityHidden(true)

            Text(title)
                .font(Theme.rounded(.body, .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var checkout: some View {
        VStack(spacing: 8) {
            if premium.isPremiumActive {
                Label("Premium is active", systemImage: "checkmark.seal.fill")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.green)
                if let price = premium.activePlanPrice { Text(price) }
            } else if let plan = premium.products.first(where: { $0.id == PremiumStore.monthlyID })
                        ?? premium.products.first(where: { $0.id == PremiumStore.yearlyID }) {
                let period = plan.id == PremiumStore.yearlyID ? "year" : "month"
                Button {
                    Task { await premium.purchase(plan) }
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("Subscribe")
                            Spacer(minLength: 12)
                            Text("\(plan.displayPrice) / \(period)")
                        }
                        VStack(spacing: 4) {
                            Text("Subscribe")
                            Text("\(plan.displayPrice) / \(period)")
                        }
                    }
                    .font(Theme.rounded(.headline, .bold))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(Theme.card)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(SitwellPress())
                .disabled(premium.isLoading)
                Text("Renews automatically. Cancel anytime.")
                    .font(Theme.rounded(.caption))
                    .foregroundStyle(Theme.subText)
            } else if premium.isLoading {
                ProgressView("Loading subscription…").padding(.vertical, 8)
            } else {
                Text("Subscription unavailable").font(Theme.rounded(.headline, .bold))
                Button("Retry") { Task { await premium.refresh() } }
                    .buttonStyle(QuietButtonStyle(tint: Theme.accent))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { footerLinks }
                VStack(spacing: 2) { footerLinks }
            }
            .font(Theme.rounded(.footnote, .semibold))
            .foregroundStyle(Theme.subText)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var footerLinks: some View {
        if !premium.isPremiumActive {
            Button("Restore purchases") { Task { await premium.restore() } }
                .disabled(premium.isLoading)
        }
        Button("Privacy") {
            webDestination = InAppWebDestination(title: "Privacy Policy", url: AppLinks.privacy)
        }
        Button("Terms") {
            webDestination = InAppWebDestination(title: "Terms of Use", url: AppLinks.terms)
        }
    }
}
