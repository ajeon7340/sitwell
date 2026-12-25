import StoreKit
import SwiftUI

/// The Premium page: the companions up top, both plans side by side, one button.
struct PremiumSheet: View {
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var webDestination: InAppWebDestination?
    @State private var choice: String?
    @State private var showsManagement = false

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
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        hero(height: isLarge ? 140 : min(max(geometry.size.height * 0.25, 132), 232))
                        VStack(spacing: 16) {
                            title
                            if premium.isPremiumActive {
                                activeCard
                            } else {
                                planPicker
                            }
                            // At accessibility sizes a pinned bar would cover the page.
                            if isLarge { actions }
                            benefits
                            finePrint
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    }
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                #if DEBUG
                // SC_SCROLL=bottom opens scrolled to the end, for screenshots.
                .defaultScrollAnchor(ProcessInfo.processInfo.environment["SC_SCROLL"] == "bottom" ? .bottom : .top)
                #endif
                if !isLarge {
                    actions
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                        .frame(maxWidth: .infinity)
                        .background(Theme.card.ignoresSafeArea(edges: .bottom))
                        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                }
            }
        }
        .overlay(alignment: .topTrailing) { closeButton }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .presentationDetents([.large])
        .task {
            if premium.products.isEmpty && !premium.isPremiumActive {
                await premium.refresh()
            }
        }
        .manageSubscriptionsSheet(isPresented: $showsManagement)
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

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 32, height: 32)
                .background(Theme.card, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(SitwellPress())
        .padding(.top, 8)
        .padding(.trailing, 10)
        .accessibilityLabel("Close")
    }

    // MARK: Header

    private func hero(height: CGFloat) -> some View {
        Meadow()
            .frame(height: height)
            .overlay(alignment: .bottom) {
                GeometryReader { geometry in
                    let side = min(geometry.size.width * 0.38, height * 0.78)
                    ZStack(alignment: .bottom) {
                        companion(.otter, side: side * 0.92).offset(x: -side * 0.82, y: -height * 0.03)
                        companion(.fox, side: side * 0.92).offset(x: side * 0.82, y: -height * 0.03)
                        companion(.turtle, side: side * 1.08).offset(y: height * 0.02)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 4)
                }
                .accessibilityHidden(true)
            }
            .clipped()
    }

    private func companion(_ species: Species, side: CGFloat) -> some View {
        Image(OtterSprite.name(Avatar(species: species), "Idle", 0))
            .resizable()
            .scaledToFit()
            .frame(width: side, height: side)
    }

    private var title: some View {
        VStack(spacing: 4) {
            Text("Sitwell Premium")
                .font(Theme.display(.title))
                .accessibilityAddTraits(.isHeader)
            Text("See your posture patterns and meet two more companions.")
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.subText)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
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
            let layout = isLarge
                ? AnyLayout(VStackLayout(spacing: 14))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                ForEach(plans) { planCard($0) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, saving == nil || isLarge ? 0 : 8)
        }
    }

    private func planCard(_ product: PremiumPlans.Offer) -> some View {
        let isSelected = product.id == selected?.id
        let isYearly = product.id == PremiumStore.yearlyID
        let period = product.period
        let badge = isYearly ? saving.map { "Save \($0)%" } : nil
        let perMonth = product.perMonth
        let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)

        return Button {
            withAnimation(reducedMotion ? nil : .easeOut(duration: 0.16)) { choice = product.id }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(isYearly ? "Yearly" : "Monthly")
                        .font(Theme.rounded(.subheadline, .bold))
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Theme.ink : Theme.subText)
                }
                // At accessibility sizes a badge on the border would cover the plan name.
                if isLarge, let badge { badgeLabel(badge) }
                Text(product.displayPrice)
                    .font(Theme.display(.title))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(period.perText)
                    .font(Theme.rounded(.footnote, .semibold))
                    .foregroundStyle(Theme.subText)
                if let perMonth {
                    Text("\(perMonth) a month")
                        .font(Theme.rounded(.caption))
                        .foregroundStyle(Theme.subText)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isSelected ? Theme.card : Theme.card.opacity(0.55), in: shape)
            .overlay(shape.strokeBorder(isSelected ? Theme.ink : Theme.ink.opacity(0.14),
                                        lineWidth: isSelected ? 2.5 : 1))
            .overlay(alignment: .top) {
                if !isLarge, let badge {
                    badgeLabel(badge)
                        .fixedSize()
                        .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(SitwellPress())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([isYearly ? "Yearly plan" : "Monthly plan",
                             "\(product.displayPrice) \(period.perText)",
                             perMonth.map { "\($0) a month" },
                             badge].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func badgeLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.rounded(.caption, .bold))
            .foregroundStyle(Theme.card)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Theme.leafInk, in: Capsule())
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

    private var actions: some View {
        VStack(spacing: 8) {
            if premium.isPremiumActive {
                primaryButton("Manage subscription") { showsManagement = true }
            } else if let product = selected {
                let trial = product.trial
                let period = product.period
                primaryButton(PremiumPlans.buttonTitle(trial: trial, price: product.displayPrice, period: period),
                              busy: premium.isBusy) {
                    Task { await premium.purchase(productID: product.id) }
                }
                Text(PremiumPlans.terms(trial: trial, price: product.displayPrice, period: period))
                    .font(Theme.rounded(.footnote, .medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { footerLinks }
                VStack(spacing: 0) { footerLinks }
            }
            .font(Theme.rounded(.footnote, .semibold))
            .foregroundStyle(Theme.subText)
        }
        .frame(maxWidth: .infinity)
    }

    private func primaryButton(_ title: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(Theme.card) }
                Text(title).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(ChunkyButtonStyle())
        .disabled(busy)
    }

    @ViewBuilder private var footerLinks: some View {
        if !premium.isPremiumActive {
            footerButton("Restore purchases") { Task { await premium.restore() } }
                .disabled(premium.isLoading)
        }
        footerButton("Terms") {
            webDestination = InAppWebDestination(title: "Terms of Use", url: AppLinks.terms)
        }
        footerButton("Privacy") {
            webDestination = InAppWebDestination(title: "Privacy Policy", url: AppLinks.privacy)
        }
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    // MARK: Benefits

    private var benefits: some View {
        VStack(spacing: 0) {
            benefit("chart.xyaxis.line", Theme.green, "Detailed analytics",
                    "When you tend to lean, and trends over longer periods.")
            divider
            benefit("waveform.path", Theme.friend, "Session graphs",
                    "Look back at head movement in each tracked session.")
            divider
            benefit("pawprint.fill", Theme.warn, "Otter and Fox",
                    "Two more companions to sit with you.")
            if SitwellAds.isBannerConfigured {
                divider
                benefit("rectangle.slash", Theme.coin, "No ads",
                        "Use Sitwell without banners or videos.")
            }
        }
        .cardStyle(4)
    }

    private var divider: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, isLarge ? 12 : 60)
    }

    private func benefit(_ symbol: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if !isLarge {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.rounded(.body, .bold))
                Text(detail)
                    .font(Theme.rounded(.footnote))
                    .foregroundStyle(Theme.subText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .accessibilityElement(children: .combine)
    }

    private var finePrint: some View {
        Text("Payment is charged to your Apple Account when you confirm, or when a free trial ends. The subscription renews at the same price unless you cancel at least 24 hours before the current period ends. Cancel in the Settings app: tap your name, then Subscriptions.")
            .font(Theme.rounded(.footnote))
            .foregroundStyle(Theme.subText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
