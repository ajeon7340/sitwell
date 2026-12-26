import Foundation
import StoreKit

/// StoreKit 2 entitlement for Sitwell Premium.
/// Create matching auto-renewable subscriptions in App Store Connect:
/// ee.diem.sitwell.premium.monthly and ee.diem.sitwell.premium.yearly.
@MainActor
final class PremiumStore: ObservableObject {
    static let monthlyID = "ee.diem.sitwell.premium.monthly"
    static let yearlyID = "ee.diem.sitwell.premium.yearly"
    static let productIDs: Set<String> = [monthlyID, yearlyID]

    @Published private(set) var products: [Product] = []
    @Published private(set) var hasPremiumAccess = false
    @Published private(set) var didCheckEntitlements = false
    var allowsAds: Bool { didCheckEntitlements && !isPremiumActive }
    /// The StoreKit product that granted the active entitlement. Keeping the ID lets the
    /// settings screen name the plan and its localized price after purchase.
    @Published private(set) var activeProductID: String?
    @Published private(set) var isLoading = false
    /// Products whose free trial this Apple Account can still start.
    @Published private(set) var trialEligibleIDs: Set<String> = []
    @Published var message: String?

    #if DEBUG
    /// Lets a developer exercise the complete Premium UI without buying a product.
    @Published var debugPremiumOverride = false
    #endif

    /// The access state the UI should use. In debug builds this can be enabled from
    /// Settings so the real Premium analytics are testable without StoreKit.
    var isPremiumActive: Bool {
        #if DEBUG
        return hasPremiumAccess || debugPremiumOverride || Self.debugState == "active"
        #else
        return hasPremiumAccess
        #endif
    }

    /// The plans to show, yearly first.
    var offers: [PremiumPlans.Offer] {
        #if DEBUG
        if let fixture = debugOffers { return fixture }
        #endif
        return [Self.yearlyID, Self.monthlyID].compactMap { id in
            guard let product = products.first(where: { $0.id == id }) else { return nil }
            let isYearly = id == Self.yearlyID
            let period = product.subscription.map { PremiumPlans.Length($0.subscriptionPeriod) }
                ?? PremiumPlans.Length(isYearly ? .year : .month, 1)
            var trial: PremiumPlans.Length?
            if trialEligibleIDs.contains(id), let offer = product.subscription?.introductoryOffer,
               offer.paymentMode == .freeTrial {
                trial = PremiumPlans.Length(offer.period, times: offer.periodCount)
            }
            return PremiumPlans.Offer(
                id: id, price: product.price, displayPrice: product.displayPrice,
                perMonth: isYearly ? (product.price / 12).formatted(product.priceFormatStyle) : nil,
                period: period, trial: trial)
        }
    }

    #if DEBUG
    /// SC_STORE=trial|notrial|monthly|none|loading|active shows that state of the Premium page
    /// in the simulator, where local StoreKit files only load when run from Xcode.
    static let debugState = ProcessInfo.processInfo.environment["SC_STORE"]

    private var debugOffers: [PremiumPlans.Offer]? {
        guard let state = Self.debugState else { return nil }
        let offersTrial = state != "notrial"
        let yearlyTrial: PremiumPlans.Length? = offersTrial ? .init(.month, 1) : nil
        let monthlyTrial: PremiumPlans.Length? = offersTrial ? .init(.week, 2) : nil
        let yearly = PremiumPlans.Offer(id: Self.yearlyID, price: 20, displayPrice: "$20.00",
                                        perMonth: "$1.67", period: .init(.year, 1), trial: yearlyTrial)
        let monthly = PremiumPlans.Offer(id: Self.monthlyID, price: Decimal(199) / 100, displayPrice: "$1.99",
                                         perMonth: nil, period: .init(.month, 1), trial: monthlyTrial)
        switch state {
        case "none", "loading": return []
        case "monthly": return [monthly]
        default: return [yearly, monthly]
        }
    }
    #endif

    /// True while the plan list is being fetched or a purchase is running.
    var isBusy: Bool {
        #if DEBUG
        if Self.debugState == "loading" { return true }
        #endif
        return isLoading
    }

    var activeProduct: Product? {
        guard let activeProductID else { return nil }
        return products.first { $0.id == activeProductID }
    }

    var activePlanPrice: String? {
        if let product = activeProduct {
            let period = product.id == Self.yearlyID ? "year" : "month"
            return "\(product.displayPrice) / \(period)"
        }
        #if DEBUG
        if debugPremiumOverride { return "$1.99 / month" }
        #endif
        // Wait for StoreKit to provide the current price in the user's currency.
        return nil
    }

    private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = Task { [weak self] in
            await self?.observeTransactions()
        }
        Task { [weak self] in
            await self?.refresh()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        // Entitlement verification must not depend on the storefront being reachable.
        // A subscribed user keeps access if product metadata is temporarily unavailable.
        async let entitlementRefresh: Void = updateEntitlement()
        // No alert here: refresh also runs silently in the background (Settings, Analytics),
        // and a failure would pop up later over an unrelated screen. The plan sheet shows
        // "Subscription unavailable" with Retry while `products` is empty.
        if let loaded = try? await Product.products(for: Self.productIDs) {
            trialEligibleIDs = await Self.trialEligible(loaded)
            products = loaded.sorted { $0.price < $1.price }
        }
        await entitlementRefresh
    }

    func purchase(_ product: Product) async {
        isLoading = true
        defer { isLoading = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard let transaction = verified(verification) else {
                    message = "We couldn't verify this purchase."
                    return
                }
                await transaction.finish()
                await updateEntitlement()
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            message = "Purchase couldn't be completed. Please try again."
        }
    }

    func purchase(productID: String) async {
        guard let product = products.first(where: { $0.id == productID }) else { return }
        await purchase(product)
    }

    func restore() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await StoreKit.AppStore.sync()
            await updateEntitlement()
            if !hasPremiumAccess {
                message = "No active Sitwell Premium subscription was found for this Apple Account."
            }
        } catch StoreKitError.userCancelled {
            // The person dismissed the Apple Account sign-in; nothing to report.
        } catch {
            message = "We couldn't reach the App Store. Check your connection and try again."
        }
    }

    private func observeTransactions() async {
        for await update in Transaction.updates {
            guard let transaction = verified(update) else { continue }
            await transaction.finish()
            await updateEntitlement()
        }
    }

    private func updateEntitlement() async {
        var activeProductID: String?
        for await result in Transaction.currentEntitlements {
            guard let transaction = verified(result),
                  Self.productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }
            activeProductID = transaction.productID
            break
        }
        self.activeProductID = activeProductID
        hasPremiumAccess = activeProductID != nil
        didCheckEntitlements = true
        // Buying either plan uses up the trial for the whole subscription group.
        if !products.isEmpty { trialEligibleIDs = await Self.trialEligible(products) }
    }

    private static func trialEligible(_ products: [Product]) async -> Set<String> {
        var eligible: Set<String> = []
        for product in products {
            guard let subscription = product.subscription,
                  subscription.introductoryOffer?.paymentMode == .freeTrial,
                  await subscription.isEligibleForIntroOffer else { continue }
            eligible.insert(product.id)
        }
        return eligible
    }

    private func verified<T>(_ result: VerificationResult<T>) -> T? {
        guard case .verified(let value) = result else { return nil }
        return value
    }
}

extension PremiumPlans.Length {
    init(_ period: Product.SubscriptionPeriod, times: Int = 1) {
        let count = period.value * times
        switch period.unit {
        case .day: self.init(.day, count)
        case .week: self.init(.week, count)
        case .month: self.init(.month, count)
        case .year: self.init(.year, count)
        @unknown default: self.init(.month, count)
        }
    }
}
