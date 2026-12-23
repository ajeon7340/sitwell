import StoreKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var premium: PremiumStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var ads = SitwellAds()
    @Environment(\.requestReview) private var requestReview

    private var showsAds: Bool { store.hasOnboarded && premium.allowsAds }

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tabItem { Label("Today", systemImage: "chair.lounge.fill") }
                .tag(0)
            CalendarView()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(1)
            PremiumAnalyticsView()
                .tabItem { Label("Analytics", systemImage: "chart.xyaxis.line") }
                .tag(2)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(3)
        }
        .tint(Theme.companionAccent(store.look.species))
        .environment(\.companionTint, Theme.companionAccent(store.look.species))
        .environmentObject(ads)
        .task(id: showsAds) {
            if showsAds { await ads.prepareIfNeeded() }
        }
        .task(id: ads.expiresAt) {
            guard let expiry = ads.expiresAt else { return }
            try? await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))
            if !Task.isCancelled { ads.expirePassIfNeeded() }
        }
        .onChange(of: store.shouldRequestReview) { _, ask in
            guard ask else { return }
            store.shouldRequestReview = false
            Task {
                // Let the goal celebration land before the system sheet appears.
                try? await Task.sleep(for: .seconds(2))
                if scenePhase == .active { requestReview() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ads.expirePassIfNeeded()
                if showsAds && !ads.canShowAds && !ads.isPreparing {
                    Task { await ads.prepareIfNeeded() }
                }
            }
        }
        .alert("Ads", isPresented: Binding(
            get: { ads.message != nil },
            set: { if !$0 { ads.message = nil } }
        )) {
            Button("OK", role: .cancel) { ads.message = nil }
        } message: {
            Text(ads.message ?? "")
        }
        // The design is built on light paper; lock light mode so ink text never turns
        // white on the white cards.
        .preferredColorScheme(.light)
        .fullScreenCover(isPresented: Binding(
            get: { !store.hasOnboarded },
            set: { _ in }
        )) {
            OnboardingView()
                .environmentObject(store)
        }
        #if DEBUG
        // SC_TAB=n: the tab bar resets its selection on first layout, so apply it after.
        .task {
            if let tab = ProcessInfo.processInfo.environment["SC_TAB"].flatMap(Int.init) {
                try? await Task.sleep(for: .milliseconds(400))
                store.selectedTab = tab
            }
        }
        #endif
    }
}
