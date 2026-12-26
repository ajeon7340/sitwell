import StoreKit
import StoreKitTest
import XCTest
@testable import Sitwell

/// Drives the real PremiumStore against the local StoreKit files in /StoreKit.
@MainActor
final class PremiumStoreKitTests: XCTestCase {
    /// On the iOS 26.4 simulator, test sessions started from the command line can't save
    /// their configuration (Apple bug). Skip there instead of testing the wrong products.
    private func requireWorkingSessions() async throws {
        let probe = try session("Sitwell")
        defer { probe.clearTransactions() }
        do {
            _ = try await probe.buyProduct(identifier: PremiumStore.monthlyID)
        } catch {
            throw XCTSkip("StoreKit test sessions don't work on this simulator: \(error)")
        }
    }

    private func session(_ name: String) throws -> SKTestSession {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        return session
    }

    private func loadedStore(expecting count: Int) async throws -> PremiumStore {
        let store = PremiumStore()
        // storekitd can take a moment to pick up a new configuration.
        for _ in 0..<20 {
            await store.refresh()
            if store.products.count == count { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        return store
    }

    func testEligibleAccountSeesEachPlansOwnTrial() async throws {
        try await requireWorkingSessions()
        let session = try session("Sitwell")
        defer { session.clearTransactions() }
        let store = try await loadedStore(expecting: 2)

        XCTAssertEqual(store.products.map(\.id), [PremiumStore.monthlyID, PremiumStore.yearlyID])
        XCTAssertFalse(store.isPremiumActive)
        XCTAssertEqual(store.offers.map(\.id), [PremiumStore.yearlyID, PremiumStore.monthlyID])
        XCTAssertEqual(store.offers.map(\.trial),
                       [PremiumPlans.Length(.month, 1), PremiumPlans.Length(.week, 2)])
    }

    func testPurchaseActivatesRestoreKeepsItAndTrialIsUsedUpForTheGroup() async throws {
        try await requireWorkingSessions()
        let session = try session("Sitwell")
        defer { session.clearTransactions() }
        let store = try await loadedStore(expecting: 2)
        let yearly = try XCTUnwrap(store.products.first { $0.id == PremiumStore.yearlyID })

        await store.purchase(yearly)
        XCTAssertNil(store.message)
        XCTAssertTrue(store.isPremiumActive)
        XCTAssertEqual(store.activeProductID, PremiumStore.yearlyID)
        XCTAssertTrue(store.trialEligibleIDs.isEmpty, "One trial per subscription group")

        // A fresh store, as after a reinstall, gets access back through restore.
        let fresh = try await loadedStore(expecting: 2)
        await fresh.restore()
        XCTAssertTrue(fresh.isPremiumActive)
        XCTAssertNil(fresh.message)

        // Once it lapses the account is not offered a second trial.
        try session.expireSubscription(productIdentifier: PremiumStore.yearlyID)
        let lapsed = try await loadedStore(expecting: 2)
        XCTAssertFalse(lapsed.isPremiumActive)
        XCTAssertTrue(lapsed.trialEligibleIDs.isEmpty)
    }

    func testOnlyMonthlyInTheStore() async throws {
        try await requireWorkingSessions()
        let session = try session("MonthlyOnly")
        defer { session.clearTransactions() }
        let store = try await loadedStore(expecting: 1)
        XCTAssertEqual(store.products.map(\.id), [PremiumStore.monthlyID])
        XCTAssertNil(PremiumPlans.savingPercent(monthly: store.products.first?.price, yearly: nil))
    }

    func testNoProductsInTheStore() async throws {
        try await requireWorkingSessions()
        let session = try session("NoProducts")
        defer { session.clearTransactions() }
        let store = PremiumStore()
        await store.refresh()
        XCTAssertTrue(store.products.isEmpty)
        XCTAssertFalse(store.isLoading)
    }
}
