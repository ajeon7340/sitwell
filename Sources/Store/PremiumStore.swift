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
    @Published var message: String?

    #if DEBUG
    /// Lets a developer exercise the complete Premium UI without buying a product.
    @Published var debugPremiumOverride = false
    #endif

    /// The access state the UI should use. In debug builds this can be enabled from
    /// Settings so the real Premium analytics are testable without StoreKit.
    var isPremiumActive: Bool {
        #if DEBUG
        return hasPremiumAccess || debugPremiumOverride
        #else
        return hasPremiumAccess
        #endif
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
    }

    private func verified<T>(_ result: VerificationResult<T>) -> T? {
        guard case .verified(let value) = result else { return nil }
        return value
    }
}
