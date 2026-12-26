import Foundation
import UIKit
import UserNotifications
import CloudKit

/// Local posture nudges plus routing for friend pushes (delivered by CloudKit query
/// subscriptions). Also the notification-center delegate, so banners show while the app
/// is in front and friend notifications can open the Friends tab or nudge back.
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    /// Category for "Friend nudged you" / "Friend joined" pushes.
    static let friendCategory = "SITWELL_FRIEND"
    /// Category for "Friend has been slouching" pushes — carries a Nudge action.
    static let slouchAlertCategory = "SITWELL_SLOUCH"
    private static let nudgeBackAction = "SITWELL_NUDGE_BACK"

    /// Called with a friend's code when the user taps "Send a nudge" on a slouch alert.
    /// Awaited: the action runs in the background, so the send must finish first.
    var onNudgeBack: ((String) async -> Void)?
    /// Called when the user opens a friend notification.
    var onOpenFriends: (() -> Void)?
    /// Called when a friend nudge push is delivered, so Friends can show the event even if
    /// the user does not tap the banner.
    var onFriendNudge: ((String, String, Nudge.Kind) -> Void)?

    /// A CloudKit notification can call both `willPresent` and `didReceive` (for example,
    /// when a banner is shown in the foreground and then tapped). Keep the activity feed
    /// at one row per delivered push.
    private var recordedNudgeNotificationIDs = Set<String>()

    /// Shown when a sustained slouch is detected — each clearly asks the user to sit up.
    private static let messages = [
        "You've been leaning forward a while. Sit up tall when you can.",
        "Lift your head and lengthen your back. Your buddy is copying you.",
        "Time to uncurl: chin up, shoulders back.",
    ]
    private static var messageIndex = 0

    /// Nudge copy for a slouch (rotates through the forward messages).
    static func slouchBody(side: SlouchSide) -> String {
        switch side {
        case .left: return "Leaning to the left. Even out and sit tall."
        case .right: return "Leaning to the right. Even out and sit tall."
        default:
            defer { messageIndex += 1 }
            return messages[messageIndex % messages.count]
        }
    }

    override private init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let nudge = UNNotificationAction(identifier: Self.nudgeBackAction, title: "Send a nudge", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.friendCategory, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.slouchAlertCategory, actions: [nudge], intentIdentifiers: []),
        ])
        removeLegacyMascotAttachments()
    }

    /// Old development builds attached a mascot image to local posture notifications.
    /// iOS retains that attachment in Notification Center even after the app's icon and
    /// notification code change, making a current build look like it still ships the old
    /// otter. New notifications deliberately use the native app icon (the turtle); clear
    /// only delivered notifications carrying one of those obsolete attachments. The three
    /// stable posture banners are also safe to discard at launch: they describe a past
    /// session and clearing them gives iOS a clean chance to render the current turtle
    /// app icon on the next delivery.
    private func removeLegacyMascotAttachments() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [
            "session-started", "session-ended", "free-background-limit",
        ])
        center.getDeliveredNotifications { notifications in
            let legacyIDs = notifications
                .filter { !$0.request.content.attachments.isEmpty }
                .map(\.request.identifier)
            guard !legacyIDs.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: legacyIDs)
        }
    }

    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    /// Whether the system will actually deliver our notifications right now. Checked (not
    /// assumed) so the app can tell the user when a past denial is silently eating nudges.
    func isAuthorized() async -> Bool {
        await authorization() == true
    }

    /// true allowed · false denied · nil not asked yet.
    func authorization() async -> Bool? {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return nil
        default: return false
        }
    }

    // NOTE: these use the completion-handler delegate variants (NOT the `async` ones).
    // The async variants were crashing when the user interacted with a notification; the
    // completion-handler form is the canonical, widely-compatible API. Both ALWAYS call
    // their completion handler exactly once, and we hop to the main thread before touching
    // any app/UI state.

    /// Show banners even when the app is open and in front. Play a sound only if the
    /// notification itself carries one.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        recordFriendNudgeIfNeeded(notification)
        var options: UNNotificationPresentationOptions = [.banner, .list]
        if notification.request.content.sound != nil { options.insert(.sound) }
        completionHandler(options)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let category = content.categoryIdentifier
        let senderCode = Self.senderCode(from: content.userInfo)
        let action = response.actionIdentifier
        recordFriendNudgeIfNeeded(response.notification)
        DispatchQueue.main.async {
            if action == Self.nudgeBackAction, let code = senderCode, let send = self.onNudgeBack {
                // Background action: keep the process alive until CloudKit has the nudge,
                // then tell iOS we're done.
                let task = UIApplication.shared.beginBackgroundTask(withName: "nudge-back")
                Task { @MainActor in
                    await send(code)
                    completionHandler()
                    if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
                }
                return
            }
            if category == Self.friendCategory || category == Self.slouchAlertCategory {
                self.onOpenFriends?()
            }
            completionHandler()
        }
    }

    private func recordFriendNudgeIfNeeded(_ notification: UNNotification) {
        guard let details = Self.nudgeDetails(from: notification.request.content.userInfo) else { return }
        let id = notification.request.identifier
        guard recordedNudgeNotificationIDs.insert(id).inserted else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onFriendNudge?(details.from, details.fromName, details.kind)
        }
    }

    /// The friend's invite code from a CloudKit push (`from` is a desired key on every
    /// friend subscription).
    static func senderCode(from userInfo: [AnyHashable: Any]) -> String? {
        nudgeDetails(from: userInfo)?.from
    }

    static func nudgeDetails(from userInfo: [AnyHashable: Any]) ->
        (from: String, fromName: String, kind: Nudge.Kind)? {
        guard let note = CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification,
              let fields = note.recordFields,
              let from = fields["from"] as? String,
              let fromName = fields["fromName"] as? String,
              let rawKind = fields["kind"] as? String,
              let kind = Nudge.Kind(rawValue: rawKind) else { return nil }
        return (from, fromName, kind)
    }

    func fireSlouchNudge(withSound: Bool, side: SlouchSide = .forward) {
        let content = UNMutableNotificationContent()
        content.title = "Posture check"
        content.body = Self.slouchBody(side: side)
        // A sound on the notification also gives the system's own delivery haptic, so the
        // nudge is felt as well as seen even when the app is backgrounded.
        if withSound { content.sound = .default }

        // One stable identifier: each reminder replaces the previous one instead of
        // stacking a pile of identical "Posture check" banners in Notification Center.
        deliverReplacingOldBanner(UNNotificationRequest(
            identifier: Self.slouchNudgeID, content: content, trigger: nil))
    }

    static let slouchNudgeID = "slouch-nudge"

    #if DEBUG
    /// Local-only notification used to verify the incoming-friend flow on a simulator or
    /// development phone. Production friend pushes still come from CloudKit subscriptions.
    func fireDebugFriendNudge(fromName: String) {
        let content = UNMutableNotificationContent()
        content.title = "\(fromName) says sit up tall"
        content.body = "You're sitting with a forward neck. Lift your head and sit up tall."
        content.categoryIdentifier = Self.friendCategory
        content.sound = .default
        let request = UNNotificationRequest(identifier: "debug-friend-nudge-\(UUID().uuidString)",
                                             content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
    #endif

    /// Fired when a tracking session begins (AirPods in, feed live).
    func fireSessionStarted() {
        let content = UNMutableNotificationContent()
        content.title = "Posture session started"
        content.body = "Sit how you'd like to sit. Capturing your upright baseline now."
        deliverReplacingOldBanner(UNNotificationRequest(
            identifier: "session-started", content: content, trigger: nil))
    }

    /// Fired when AirPods disconnect during an active session — a gentle wrap-up summary.
    func fireSessionEnded(goodMinutes: Int) {
        TrackingLog.note("notification session-ended goodMinutes=\(goodMinutes)")
        let content = UNMutableNotificationContent()
        content.title = "Posture session ended"
        content.body = Self.sessionEndedBody(goodMinutes: goodMinutes)
        deliverReplacingOldBanner(UNNotificationRequest(
            identifier: "session-ended", content: content, trigger: nil))
    }

    /// Remove an old delivered banner before presenting the replacement. This makes iOS
    /// rebuild the banner from the current app bundle instead of retaining a prior build's
    /// cached icon for our stable session notification identifiers.
    private func deliverReplacingOldBanner(_ request: UNNotificationRequest) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
        center.removeDeliveredNotifications(withIdentifiers: [request.identifier])
        center.add(request)
    }

    /// Free background tracking is intentionally limited to 15 minutes. Scheduling the
    /// notice lets the lock screen stay honest even if iOS suspends the app before its
    /// in-process timer reaches the cutoff.
    func scheduleBackgroundLimitNotice(after seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = "15 minutes recorded"
        content.body = "Open Sitwell to start a new posture session."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
        let request = UNNotificationRequest(identifier: "free-background-limit",
                                            content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    func cancelBackgroundLimitNotice() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["free-background-limit"])
    }

    /// Body copy for the session-ended notification (pure, so it's unit-testable).
    static func sessionEndedBody(goodMinutes: Int) -> String {
        if goodMinutes >= 1 {
            return "You sat tall for \(goodMinutes) min. Pop your AirPods back in anytime."
        }
        return "Tracking paused because your AirPods disconnected. Pop them back in to keep going."
    }
}
