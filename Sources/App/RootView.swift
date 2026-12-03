import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tabItem { Label("Today", systemImage: "chair.lounge.fill") }
                .tag(0)
            TurtleGardenView()
                .tabItem { Label("Aquarium", systemImage: "fish.fill") }
                .tag(1)
            CalendarView()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(2)
            PremiumAnalyticsView()
                .tabItem { Label("Analytics", systemImage: "chart.xyaxis.line") }
                .tag(3)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(4)
        }
        .tint(Theme.accent)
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
