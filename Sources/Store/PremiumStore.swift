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
        // The on-device Premium preview deliberately has no StoreKit transaction. Keep
        // the configured monthly price visible so the active-state UI is testable and
        // never looks like it lost the subscription amount.
        if debugPremiumOverride { return "$4.99 / month" }
        #endif
        // Product metadata can arrive a beat after an entitlement refresh. The current
        // released offering is the monthly $4.99 plan, so retain a truthful active label
        // until StoreKit fills in the localized product display price.
        if activeProductID == Self.monthlyID { return "$4.99 / month" }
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
        do {
            products = try await Product.products(for: Self.productIDs)
                .sorted { $0.price < $1.price }
        } catch {
            message = "Premium plans are temporarily unavailable. Please try again later."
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
        // A restore can only reconcile products Apple already knows about. If the
        // subscription metadata has not been created in App Store Connect yet, explain
        // that directly instead of surfacing StoreKit's generic restore failure.
        if products.isEmpty {
            do {
                products = try await Product.products(for: Self.productIDs)
                    .sorted { $0.price < $1.price }
            } catch {
                message = "Sitwell Premium hasn't been configured in App Store Connect yet."
                return
            }
        }
        guard !products.isEmpty else {
            message = "Sitwell Premium hasn't been configured in App Store Connect yet."
            return
        }
        do {
            try await StoreKit.AppStore.sync()
            await updateEntitlement()
        } catch {
            message = "We couldn't reach your App Store purchase history. Check your Sandbox Apple Account and try again."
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
    }

    private func verified<T>(_ result: VerificationResult<T>) -> T? {
        guard case .verified(let value) = result else { return nil }
        return value
    }
}
