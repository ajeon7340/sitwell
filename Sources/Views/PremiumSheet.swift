import StoreKit
import SwiftUI

/// The Premium page: what you get, then the plans, with the button pinned below.
struct PremiumSheet: View {
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var webDestination: InAppWebDestination?
    @State private var choice: String?
    @State private var showsManagement = false
    @State private var showsDetails = false

    private var isLarge: Bool { typeSize.isAccessibilitySize }

    private var plans: [PremiumPlans.Offer] { premium.offers }
    private var selected: PremiumPlans.Offer? {
        let id = PremiumPlans.selection(choice: choice, available: plans.map(\.id),
                                        preferred: PremiumStore.yearlyID)
        return plans.first { $0.id == id }
    }
    private var saving: Int? {
        PremiumPlans.savingPercent(
            monthly: plans.first { $0.id == PremiumStore.monthlyID }?.price,
            yearly: plans.first { $0.id == PremiumStore.yearlyID }?.price)
    }

    var body: some View {
        GeometryReader { geometry in
            // Short screens and larger type get a smaller picture and one-line benefits,
            // so both plans stay in view above the button.
            let compact = geometry.size.height < 750 || typeSize > .large
            VStack(spacing: 0) {
                topBar
                ScrollView {
                    VStack(spacing: compact ? 12 : 18) {
                        if isLarge { title }
                        hero(height: compact ? 96 : min(geometry.size.height * 0.2, 172))
                        benefits(showsDetail: !compact)
                        if premium.isPremiumActive {
                            activeCard
                        } else {
                            planPicker
                        }
                        // At accessibility sizes a pinned bar would cover the page.
                        if isLarge { actions }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                #if DEBUG
                // SC_SCROLL=bottom opens scrolled to the end, for screenshots.
                .defaultScrollAnchor(ProcessInfo.processInfo.environment["SC_SCROLL"] == "bottom" ? .bottom : .top)
                #endif
                if !isLarge { pinnedBar }
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .presentationDetents([.large])
        .task {
            #if DEBUG
            // SC_INFO=1 opens the subscription details, for screenshots.
            if ProcessInfo.processInfo.environment["SC_INFO"] == "1" { showsDetails = true }
            #endif
            if premium.products.isEmpty && !premium.isPremiumActive {
                await premium.refresh()
            }
        }
        .manageSubscriptionsSheet(isPresented: $showsManagement)
        .sheet(item: $webDestination) { destination in
            InAppWebSheet(destination: destination)
        }
        .sheet(isPresented: $showsDetails) {
            if let product = selected {
                SubscriptionDetailsSheet(lines: PremiumPlans.details(
                    trial: product.trial, price: product.displayPrice, period: product.period))
            }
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

    // MARK: Header

    /// Close keeps its own row, so it never floats over prices or legal text.
    private var topBar: some View {
        Group {
            // A large title takes several lines; it scrolls with the page instead.
            if isLarge {
                Color.clear.frame(height: Theme.controlSize)
            } else {
                title
            }
        }
        .padding(.horizontal, 54)
        .frame(maxWidth: .infinity, minHeight: Theme.controlSize)
        .overlay(alignment: .trailing) { closeButton }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var title: some View {
        Text("Sitwell Premium")
            .font(Theme.display(.title2))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.subText)
                .frame(width: 32, height: 32)
                .background(Theme.ink.opacity(0.07), in: Circle())
                .frame(width: Theme.controlSize, height: Theme.controlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(SitwellPress())
        .padding(.trailing, 10)
        .accessibilityLabel("Close")
    }

    /// All three companions idling on one ground line, the outer two facing inwards.
    private func hero(height: CGFloat) -> some View {
        Meadow()
            .frame(height: height)
            .overlay {
                GeometryReader { geometry in
                    // One canvas size for all three keeps their authored relative sizes.
                    let side = min(geometry.size.width / 2.2, height * 1.02)
                    ZStack(alignment: .bottom) {
                        companion(.otter, side: side, phase: 0)
                            .offset(x: -side * 0.67)
                        companion(.turtle, side: side, phase: 1.1)
                        companion(.fox, side: side, phase: 2.05)
                            .scaleEffect(x: -1, y: 1)
                            .offset(x: side * 0.68)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, height * 0.04)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)
    }

    private func companion(_ species: Species, side: CGFloat, phase: TimeInterval) -> some View {
        let avatar = Avatar(species: species)
        return Group {
            if reducedMotion {
                Image(OtterSprite.name(avatar, "Idle", 0))
                    .resizable()
                    .scaledToFit()
            } else {
                OtterView(avatar: avatar, idlePhase: phase, warmsPosture: false)
            }
        }
        .frame(width: side, height: side / OtterSprite.aspect)
        .background(alignment: .bottom) {
            Ellipse().fill(Theme.ink.opacity(0.12))
                .frame(width: side * 0.6, height: side * 0.07)
                .offset(y: -side * 0.01)
        }
    }

    // MARK: Benefits

    private func benefits(showsDetail: Bool) -> some View {
        VStack(alignment: .leading, spacing: showsDetail ? 12 : 8) {
            benefit("chart.xyaxis.line", Theme.greenText, Theme.greenLight, "Trends and session graphs",
                    showsDetail ? "See when you tend to lean, and look back at each session." : nil)
            benefit("pawprint.fill", Theme.warnText, Theme.warnLight, "Otter and Fox",
                    showsDetail ? "Two more companions to sit with you." : nil)
            if SitwellAds.isBannerConfigured {
                benefit("rectangle.slash", Theme.coinText, Theme.coinLight, "No ads",
                        showsDetail ? "Use Sitwell without banners or videos." : nil)
            }
        }
        .cardStyle(showsDetail ? 14 : 10)
    }

    private func benefit(_ symbol: String, _ tint: Color, _ fill: Color,
                         _ title: String, _ detail: String?) -> some View {
        HStack(alignment: detail == nil ? .center : .top, spacing: 12) {
            if !isLarge {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.rounded(.callout, .bold))
                if let detail {
                    Text(detail)
                        .font(Theme.rounded(.footnote))
                        .foregroundStyle(Theme.subText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Plans

    @ViewBuilder private var planPicker: some View {
        if plans.isEmpty {
            VStack(spacing: 10) {
                if premium.isBusy {
                    ProgressView("Loading plans…")
                } else {
                    Text("Plans aren't available right now")
                        .font(Theme.rounded(.headline, .bold))
                    Text("Check your connection and try again.")
                        .font(Theme.rounded(.subheadline))
                        .foregroundStyle(Theme.subText)
                    Button("Try again") { Task { await premium.refresh() } }
                        .buttonStyle(QuietButtonStyle())
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 104)
            .cardStyle(14)
        } else {
            VStack(spacing: 10) {
                ForEach(plans) { planCard($0) }
            }
        }
    }

    private func planCard(_ product: PremiumPlans.Offer) -> some View {
        let isSelected = product.id == selected?.id
        let isYearly = product.id == PremiumStore.yearlyID
        let badge = isYearly ? saving.map { "Save \($0)%" } : nil
        let trialTag = PremiumPlans.trialTag(for: product, yearlyID: PremiumStore.yearlyID)
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)

        return Button {
            withAnimation(reducedMotion ? nil : .easeOut(duration: 0.16)) { choice = product.id }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let trialTag { tag(trialTag) }
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(isSelected ? Theme.ink : Theme.subText)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                planName(isYearly, badge: badge)
                                monthlyEquivalent(product.perMonth)
                            }
                            Spacer(minLength: 0)
                            planPrice(product, alignment: .trailing)
                        }
                        // Larger type: the badge moves under the name so the price keeps its column.
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                planName(isYearly, badge: badge, stacked: true)
                                monthlyEquivalent(product.perMonth)
                            }
                            Spacer(minLength: 0)
                            planPrice(product, alignment: .trailing)
                        }
                        // Very large type or a long local price: stack, with the billed amount first.
                        VStack(alignment: .leading, spacing: 6) {
                            planName(isYearly, badge: badge, stacked: isLarge)
                            planPrice(product, alignment: .leading)
                            monthlyEquivalent(product.perMonth)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(minHeight: 66)
            .background(isSelected ? Theme.card : Theme.card.opacity(0.55), in: shape)
            .overlay(shape.strokeBorder(isSelected ? Theme.ink : Theme.ink.opacity(0.14),
                                        lineWidth: isSelected ? 2.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(SitwellPress())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([isYearly ? "Yearly plan" : "Monthly plan",
                             "\(product.displayPrice) \(product.period.perText)",
                             product.perMonth.map { "\($0) a month" },
                             badge, trialTag].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func planName(_ isYearly: Bool, badge: String?, stacked: Bool = false) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(isYearly ? "Yearly" : "Monthly")
                .font(Theme.rounded(.headline, .bold))
            if let badge { tag(badge) }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(Theme.rounded(.caption, .bold))
            .foregroundStyle(Theme.card)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.leafInk, in: Capsule())
    }

    @ViewBuilder private func monthlyEquivalent(_ price: String?) -> some View {
        if let price {
            Text("\(price) a month")
                .font(Theme.rounded(.footnote, .medium))
                .foregroundStyle(Theme.subText)
        }
    }

    /// The billed amount stays the largest price on the page.
    private func planPrice(_ product: PremiumPlans.Offer, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(product.displayPrice)
                .font(Theme.display(.title2))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(product.period.perText)
                .font(Theme.rounded(.footnote, .medium))
                .foregroundStyle(Theme.subText)
        }
    }

    private var activeCard: some View {
        VStack(spacing: 8) {
            Label("Premium is active", systemImage: "checkmark.seal.fill")
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.greenText)
            if let price = premium.activePlanPrice {
                Text(price).font(Theme.rounded(.subheadline, .medium))
            }
        }
        .frame(maxWidth: .infinity)
        .cardStyle(16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Button and legal

    private var pinnedBar: some View {
        actions
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
            .background(Theme.card.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var actions: some View {
        VStack(spacing: 0) {
            if premium.isPremiumActive {
                primaryButton("Manage subscription") { showsManagement = true }
            } else if let product = selected {
                let trial = product.trial
                let period = product.period
                primaryButton(PremiumPlans.buttonTitle(trial: trial, price: product.displayPrice, period: period),
                              busy: premium.isBusy) {
                    Task { await premium.purchase(productID: product.id) }
                }
                termsLine(product)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }
            footer
        }
        .frame(maxWidth: .infinity)
    }

    /// One quiet line. A long local price gets a slightly smaller size before it may wrap.
    private func termsLine(_ product: PremiumPlans.Offer) -> some View {
        let text = PremiumPlans.terms(trial: product.trial, price: product.displayPrice,
                                      period: product.period)
        let wrapped = Text(text)
            .font(Theme.rounded(.caption))
            .fixedSize(horizontal: false, vertical: true)
        return Group {
            if isLarge {
                wrapped
            } else {
                ViewThatFits(in: .horizontal) {
                    Text(text).font(Theme.rounded(.caption)).lineLimit(1)
                    Text(text).font(Theme.rounded(.caption2)).lineLimit(1)
                    wrapped
                }
            }
        }
        .foregroundStyle(Theme.subText)
        .multilineTextAlignment(.center)
        .accessibilityLabel(PremiumPlans.spokenTerms(trial: product.trial, price: product.displayPrice,
                                                     period: product.period))
    }

    private func primaryButton(_ title: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(Theme.card) }
                Text(title)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(ChunkyButtonStyle())
        .disabled(busy)
    }

    /// One row when it fits; larger type breaks it into two rows, then a column.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            // Spacing comes from the words themselves, so every dot sits midway.
            HStack(spacing: 9) {
                if !premium.isPremiumActive {
                    restoreButton
                    separator
                }
                termsButton
                separator
                privacyButton
                if showsInfoButton {
                    separator
                    infoButton
                }
            }
            VStack(spacing: 0) {
                HStack(spacing: 20) {
                    restoreButton
                    infoButton
                }
                HStack(spacing: 20) {
                    termsButton
                    privacyButton
                }
            }
            VStack(spacing: 0) {
                restoreButton
                termsButton
                privacyButton
                infoButton
            }
        }
        .font(Theme.rounded(.footnote, .semibold))
        .foregroundStyle(Theme.subText)
    }

    private var separator: some View {
        Text("·").accessibilityHidden(true)
    }

    /// Details describe the plan that can be bought, so there is none without one.
    private var showsInfoButton: Bool { !premium.isPremiumActive && selected != nil }

    @ViewBuilder private var restoreButton: some View {
        if !premium.isPremiumActive {
            footerButton("Restore", spoken: "Restore purchases") { Task { await premium.restore() } }
                .disabled(premium.isLoading)
        }
    }

    private var termsButton: some View {
        footerButton("Terms", spoken: "Terms of Use") {
            webDestination = InAppWebDestination(title: "Terms of Use", url: AppLinks.terms)
        }
    }

    private var privacyButton: some View {
        footerButton("Privacy", spoken: "Privacy Policy") {
            webDestination = InAppWebDestination(title: "Privacy Policy", url: AppLinks.privacy)
        }
    }

    @ViewBuilder private var infoButton: some View {
        if showsInfoButton {
            Button { showsDetails = true } label: {
                Image(systemName: "info.circle")
                    .font(.body.weight(.semibold))
                    .tapArea(extending: 14)
            }
            .accessibilityLabel("Subscription details")
        }
    }

    private func footerButton(_ title: String, spoken: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fixedSize()
                .tapArea(extending: 6)
        }
        .accessibilityLabel(spoken)
    }
}

private extension View {
    /// A 44 pt tall target that reaches `side` points past each edge without taking up
    /// that room. The footer's gaps are wide enough that neighbors never overlap.
    func tapArea(extending side: CGFloat) -> some View {
        frame(minHeight: Theme.controlSize)
            .padding(.horizontal, side)
            .contentShape(Rectangle())
            .padding(.horizontal, -side)
    }
}

/// The full subscription conditions, as tall as their text.
private struct SubscriptionDetailsSheet: View {
    let lines: [String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var height: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Subscription details")
                    .font(Theme.rounded(.headline, .bold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(Theme.rounded(.subheadline))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Done") { dismiss() }
                    .buttonStyle(QuietButtonStyle())
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Theme.ink)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.paper)
    }
}
