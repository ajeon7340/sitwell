import ActivityKit
import Foundation
import UIKit

/// Mirrors one tracking session on the Lock Screen and in the Dynamic Island.
@MainActor
final class PostureLiveActivity {
    private typealias Attributes = PostureActivityAttributes
    private typealias State = Attributes.ContentState

    private var attributes: Attributes?
    private var activity: Activity<Attributes>?
    private var lastState: State?
    private var nextRefresh = Date.distantPast
    private var pendingUpdate: Task<Void, Never>?

    /// Remove activities left behind if the previous process was terminated.
    func endStale() {
        let stale = Activity<Attributes>.activities
        guard !stale.isEmpty else { return }
        Task {
            for activity in stale {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    func start(species: Species) {
        attributes = Attributes(sessionStart: Date(), species: species.rawValue)
        ensureRunning(with: .init(posture: .calibrating, goodMinutes: 0))
    }

    /// ActivityKit requires a foreground request. Keep the original session start
    /// if AirPods reconnect while the phone is locked and defer to the next foreground.
    func ensureRunning(with state: PostureActivityAttributes.ContentState) {
        guard let attributes, activity == nil,
              UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date()
        activity = try? Activity.request(attributes: attributes, content: content(state, at: now))
        lastState = state
        nextRefresh = now.addingTimeInterval(30)
    }

    func update(_ state: PostureActivityAttributes.ContentState) {
        guard let activity,
              activity.activityState == .active || activity.activityState == .stale else { return }
        let now = Date()
        guard state != lastState || now >= nextRefresh else { return }
        lastState = state
        nextRefresh = now.addingTimeInterval(30)
        let content = content(state, at: now)
        enqueue { await activity.update(content) }
    }

    func end() {
        attributes = nil
        guard let activity else { return }
        self.activity = nil
        enqueue { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func content(_ state: State, at now: Date) -> ActivityContent<State> {
        // If iOS suspends the app and updates stop arriving, the widget marks
        // the information stale instead of continuing to imply active tracking.
        ActivityContent(state: state, staleDate: now.addingTimeInterval(60))
    }

    private func enqueue(_ operation: @escaping () async -> Void) {
        let previous = pendingUpdate
        pendingUpdate = Task {
            await previous?.value
            await operation()
        }
    }
}
