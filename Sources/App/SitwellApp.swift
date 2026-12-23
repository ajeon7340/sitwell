import SwiftUI
import UIKit

@main
struct SitwellApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(store.social)
                .environmentObject(store.premium)
                .onAppear { store.onAppActive() }
                // sitwell://join/CODE — confirm, then join (see RootView).
                .onOpenURL { store.social.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: store.onAppActive()
            case .inactive: store.onAppInactive()
            case .background: store.onAppBackground()
            default: break
            }
        }
    }
}

/// Registers the notification-center delegate at launch so notifications (and their
/// action buttons) reliably open and route into the app — including on a cold start
/// triggered by tapping a notification while the app wasn't running.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = NotificationManager.shared   // instantiating sets the UNUserNotificationCenter delegate
        // Push registration (for friends' nudges) waits until onboarding is done — see
        // AppStore.onAppActive — so nothing permission-shaped happens before the primer.
        return true
    }
}
