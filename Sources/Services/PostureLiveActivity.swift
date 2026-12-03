import ActivityKit
import Foundation

/// Owns the posture-session Live Activity (Dynamic Island + Lock Screen). One activity
/// per tracking session: started when tracking begins, updated on slouch/minute changes,
/// ended with the session. Every method is a cheap no-op when Live Activities are
/// disabled in Settings or unsupported on the device.
@MainActor
final class PostureLiveActivity {
    private var activity: Activity<PostureActivityAttributes>?
    /// When the current session's activity was first requested. Kept so a re-created
    /// activity (see `ensureRunning`) keeps the original session timer instead of
    /// restarting from zero.
    private var sessionStart = Date()
    private var species = Species.turtle.rawValue

    /// Whether the island can actually receive updates. iOS can end or dismiss the
    /// activity out from under us (8-hour cap, user swipes it off the Lock Screen);
    /// the stale reference then swallows every update silently.
    private var activityIsLive: Bool {
        guard let activity else { return false }
        return activity.activityState == .active
    }

    /// Tail of the in-flight ActivityKit call chain. Every request/update/end awaits the
    /// previous one, guaranteeing delivery ORDER. Fire-and-forget `Task {}`s are unordered:
    /// a "good" (green) update could land after the "slouching" (orange) one that followed
    /// it, leaving the island stuck on a stale color until the next state change.
    private var chain: Task<Void, Never>?

    private func enqueue(_ op: @escaping () async -> Void) {
        let previous = chain
        chain = Task {
            await previous?.value
            await op()
        }
    }

    /// End activities left over from a previous process (force-quit, crash). Called once
    /// at startup, when no session can be running yet — anything alive is stale, and iOS
    /// would otherwise show a dead "session" in the island for hours.
    ///
    /// The activity list is snapshotted SYNCHRONOUSLY here, not inside the Task: this runs
    /// during init, but the Task body may not execute until after a session has already
    /// started (motion available at launch → start() creates a fresh activity). Enumerating
    /// inside the Task would then include — and immediately end — the LIVE session's
    /// activity, silently killing the island for the whole session. Capturing now means the
    /// snapshot can only contain genuinely-stale activities from before this launch.
    func endStale() {
        let stale = Activity<PostureActivityAttributes>.activities
        guard !stale.isEmpty else { return }
        Task {
            for activity in stale {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    func start(isSlouching: Bool, goodMinutes: Int, species: Species = .turtle) {
        self.species = species.rawValue
        guard activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        sessionStart = Date()
        let state = PostureActivityAttributes.ContentState(
            isSlouching: isSlouching, goodMinutes: goodMinutes)
        activity = try? Activity.request(
            attributes: PostureActivityAttributes(sessionStart: sessionStart, species: self.species),
            content: .init(state: state, staleDate: nil))
    }

    /// Re-create the activity if it died while the session is still running (8-hour cap
    /// reached, or the user dismissed it). FOREGROUND ONLY — iOS refuses
    /// `Activity.request` from the background, so this is called when the app becomes
    /// active. Keeps the original `sessionStart` so the island's timer stays honest.
    func ensureRunning(isSlouching: Bool, goodMinutes: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !activityIsLive else { return }
        activity = nil
        let state = PostureActivityAttributes.ContentState(
            isSlouching: isSlouching, goodMinutes: goodMinutes)
        activity = try? Activity.request(
            attributes: PostureActivityAttributes(sessionStart: sessionStart, species: self.species),
            content: .init(state: state, staleDate: nil))
    }

    func update(isSlouching: Bool, goodMinutes: Int, walkFrame: Int) {
        guard let activity else { return }
        let state = PostureActivityAttributes.ContentState(
            isSlouching: isSlouching, goodMinutes: goodMinutes, walkFrame: walkFrame)
        enqueue { await activity.update(.init(state: state, staleDate: nil)) }
    }

    func end(goodMinutes: Int) {
        guard let activity else { return }
        self.activity = nil
        let state = PostureActivityAttributes.ContentState(
            isSlouching: false, goodMinutes: goodMinutes)
        enqueue { await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate) }
    }
}
