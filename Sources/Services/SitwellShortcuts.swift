import AppIntents
import Foundation

/// iOS will not cold-launch a third-party app just because AirPods connect — there is no
/// public API for that. The supported path is a **Shortcuts personal automation**:
/// "When AirPods connect → Run Sitwell → Start Posture Session". Shipping this App Intent
/// (and App Shortcut) is what makes that automation one tap to set up. When the automation
/// runs it, the app opens and `AppStore.onAppActive` consumes this flag: if motion is
/// already live it resumes tracking immediately; otherwise tracking starts on its own the
/// moment the AirPods' motion feed becomes available.
enum SessionAutoStart {
    static let pendingKey = "sitwell.pendingAutoStart"

    /// Posted when the intent runs, so an app that's already in front starts right away.
    static let requested = Notification.Name("sitwell.sessionAutoStartRequested")

    static func request() {
        UserDefaults.standard.set(true, forKey: pendingKey)
        NotificationCenter.default.post(name: requested, object: nil)
    }

    /// Consume the flag — returns true exactly once per request.
    static func consume() -> Bool {
        guard UserDefaults.standard.bool(forKey: pendingKey) else { return false }
        UserDefaults.standard.set(false, forKey: pendingKey)
        return true
    }
}

/// "Start Posture Session" — opens Sitwell and begins a tracking session. Usable from the
/// Shortcuts app, Siri, and AirPods-connect automations.
struct StartPostureSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Posture Session"
    static var description = IntentDescription(
        "Open Sitwell and start watching your posture for this session.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SessionAutoStart.request()
        return .result()
    }
}

/// Registers the App Shortcut so it appears in the Shortcuts app and Siri without any setup.
struct SitwellShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartPostureSessionIntent(),
            phrases: [
                "Start a posture session in \(.applicationName)",
                "Start \(.applicationName)",
                "Watch my posture with \(.applicationName)"
            ],
            shortTitle: "Start Posture Session",
            systemImageName: "figure.seated.side.air.distribution.middle"
        )
    }
}
