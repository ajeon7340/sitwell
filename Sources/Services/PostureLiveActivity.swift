import ActivityKit
import Foundation
import os
import UIKit

enum LiveActivityLifecycleState: Equatable {
    case active
    case stale
    case ended
    case dismissed
}

@MainActor
protocol PostureActivityHandle: AnyObject {
    var lifecycleState: LiveActivityLifecycleState { get }
    /// What ActivityKit currently holds, to notice an update that never took.
    var displayedState: PostureActivityAttributes.ContentState? { get }
    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>) async
    func end(dismissalPolicy: ActivityUIDismissalPolicy) async
}

@MainActor
protocol PostureActivityDriver {
    var isForegroundActive: Bool { get }
    var areActivitiesEnabled: Bool { get }
    func existingActivities() -> [any PostureActivityHandle]
    func request(
        attributes: PostureActivityAttributes,
        content: ActivityContent<PostureActivityAttributes.ContentState>
    ) throws -> any PostureActivityHandle
}

@MainActor
private final class ActivityKitHandle: PostureActivityHandle {
    private let activity: Activity<PostureActivityAttributes>

    init(activity: Activity<PostureActivityAttributes>) {
        self.activity = activity
    }

    var lifecycleState: LiveActivityLifecycleState {
        switch activity.activityState {
        case .active, .pending: return .active
        case .stale: return .stale
        case .ended: return .ended
        case .dismissed: return .dismissed
        @unknown default: return .ended
        }
    }

    var displayedState: PostureActivityAttributes.ContentState? { activity.content.state }

    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>) async {
        // The last update before a suspension ("paused") has to get through.
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "posture-live-activity") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        await activity.update(content)
        logResult(of: content.state, hadTask: task != .invalid)
        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
    }

    private var newestSent: PostureActivityAttributes.ContentState?

    /// ActivityKit reports no error, so read back what it holds, at once and a second
    /// later. An update iOS refuses (it can, for an app that is only playing audio) shows
    /// up as `applied=false` in the diagnostic log.
    private func logResult(of sent: PostureActivityAttributes.ContentState, hadTask: Bool) {
        newestSent = sent
        let app = UIApplication.shared.applicationState
        let remaining = UIApplication.shared.backgroundTimeRemaining
        TrackingLog.note("activity update \(sent.posture.rawValue) app=\(app.logName) "
            + "activity=\(activity.activityState) task=\(hadTask) "
            + "bgTime=\(Int(min(remaining, 999))) applied=\(activity.content.state == sent)")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.newestSent == sent else { return }
            let held = self.activity.content.state
            TrackingLog.note("activity shows \(held.posture.rawValue) wanted \(sent.posture.rawValue) "
                + "applied=\(held == sent)")
        }
    }

    func end(dismissalPolicy: ActivityUIDismissalPolicy) async {
        TrackingLog.note("activity end state=\(activity.activityState)")
        await activity.end(nil, dismissalPolicy: dismissalPolicy)
    }
}

@MainActor
private struct ActivityKitDriver: PostureActivityDriver {
    var isForegroundActive: Bool {
        UIApplication.shared.applicationState == .active
    }

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func existingActivities() -> [any PostureActivityHandle] {
        Activity<PostureActivityAttributes>.activities.map(ActivityKitHandle.init)
    }

    func request(
        attributes: PostureActivityAttributes,
        content: ActivityContent<PostureActivityAttributes.ContentState>
    ) throws -> any PostureActivityHandle {
        let activity = try Activity.request(attributes: attributes, content: content)
        return ActivityKitHandle(activity: activity)
    }
}

/// Mirrors one tracking session on the Lock Screen and in the Dynamic Island.
///
/// Key reliability guarantees:
/// - Automatically recovers if the user dismisses the Live Activity or iOS ends it,
///   and retries deferred creation once the app reaches `.active` (e.g. after `.inactive`
///   launch/permission dialogs or a background AirPods reconnect).
/// - Holds a disconnect grace window (default 30s) in `.paused` state when AirPods drop
///   briefly so a short Bluetooth/motion hiccup in the background never destroys the
///   Live Activity (since iOS blocks `Activity.request` from the background).
/// - Debounces rapid posture boundary flips and stretches keep-alive refreshes to stay
///   safely within ActivityKit's background update budget.
@MainActor
final class PostureLiveActivity {
    typealias Attributes = PostureActivityAttributes
    typealias State = Attributes.ContentState

    struct Configuration {
        /// How long to keep the Live Activity alive in `.paused` ("Waiting for AirPods")
        /// state after an unexpected disconnect before ending it.
        var disconnectGraceSeconds: TimeInterval = 30
        /// How far ahead `staleDate` is set on every content update.
        var staleInterval: TimeInterval = 300
        /// Minimum interval between keep-alive refreshes when state hasn't changed.
        var keepAliveInterval: TimeInterval = 120
        /// Off screen both are short: if iOS stops taking our updates, the card turns
        /// grey ("Open Sitwell") soon instead of keeping a posture colour that may be wrong.
        var backgroundStaleInterval: TimeInterval = 90
        var backgroundKeepAliveInterval: TimeInterval = 30
        /// How long a posture flip must remain stable before pushing to ActivityKit,
        /// preventing 15° threshold jitter from burning the update budget.
        var postureDebounceSeconds: TimeInterval = 1.5
        /// Minimum gap between consecutive posture-only pushes.
        var minPostureUpdateGap: TimeInterval = 2.0
        /// Backoff after a failed `Activity.request` before retrying on the next tick.
        var retryBackoffSeconds: TimeInterval = 5.0
        /// A posture change seen again for less than this long doesn't restart the debounce.
        var flickerToleranceSeconds: TimeInterval = 0.5
        /// Off screen, a posture change is sent once more after this long, and a display
        /// that still differs from the real state is resent.
        var confirmAfterSeconds: TimeInterval = 5.0
    }

    private static let logger = Logger(subsystem: "ee.diem.sitwell", category: "LiveActivity")

    private let driver: any PostureActivityDriver
    private let now: () -> Date
    private let config: Configuration

    private var attributes: Attributes?
    private var activity: (any PostureActivityHandle)?
    private var lastSentState: State?
    private var lastSentAt = Date.distantPast
    private var nextRefresh = Date.distantPast
    private var nextRequestAttempt = Date.distantPast
    private var pendingPostureCandidate: (posture: State.Posture, since: Date, revertedAt: Date?)?
    private var confirmAt: Date?
    /// Only the newest content waits for ActivityKit; older ones are never replayed.
    private var unsentContent: ActivityContent<State>?
    private var disconnectGraceDeadline: Date?
    private var loggedActivitiesDisabled = false
    private var pendingUpdate: Task<Void, Never>?

    /// Most recent `Activity.request` failure or authorization issue, for diagnostics.
    private(set) var lastError: String?

    var isInDisconnectGrace: Bool { disconnectGraceDeadline != nil }
    var hasLiveActivity: Bool { isActivityAlive }

    init(
        driver: (any PostureActivityDriver)? = nil,
        now: @escaping () -> Date = Date.init,
        configuration: Configuration = Configuration()
    ) {
        self.driver = driver ?? ActivityKitDriver()
        self.now = now
        self.config = configuration
    }

    private var isActivityAlive: Bool {
        guard let activity else { return false }
        return activity.lifecycleState == .active || activity.lifecycleState == .stale
    }

    /// Remove activities left behind if the previous process was terminated.
    func endStale() {
        let stale = driver.existingActivities()
        guard !stale.isEmpty else { return }
        Task {
            for activity in stale {
                await activity.end(dismissalPolicy: .immediate)
            }
        }
    }

    func start(
        species: Species,
        initialPosture: State.Posture = .calibrating,
        goodMinutes: Int = 0
    ) {
        let initialState = State(
            posture: initialPosture,
            goodMinutes: goodMinutes,
            species: species.rawValue
        )
        disconnectGraceDeadline = nil
        pendingPostureCandidate = nil
        loggedActivitiesDisabled = false

        // If we are reconnecting within the disconnect grace window while the existing
        // Live Activity is still alive, reuse it in place — this keeps the Lock Screen
        // and Dynamic Island running even when reconnecting in the background.
        if isActivityAlive, let activity {
            sendImmediate(initialState, to: activity, at: now())
            return
        }

        attributes = Attributes(sessionStart: now(), species: species.rawValue)
        activity = nil
        lastSentState = nil
        nextRequestAttempt = .distantPast
        ensureRunning(with: initialState)
    }

    /// ActivityKit requires a foreground `.active` request. Also clears references to
    /// activities that were dismissed by the user or ended by iOS so they are recreated
    /// on the next foreground opportunity.
    func ensureRunning(with state: State) {
        if let existing = activity, !isActivityAlive {
            Self.logger.info("Clearing inactive posture Live Activity (state: \(String(describing: existing.lifecycleState), privacy: .public))")
            self.activity = nil
            self.lastSentState = nil
        }

        guard let attributes, activity == nil else { return }
        guard driver.isForegroundActive else { return }

        guard driver.areActivitiesEnabled else {
            if !loggedActivitiesDisabled {
                loggedActivitiesDisabled = true
                lastError = "Live Activities are disabled in iOS Settings."
                Self.logger.notice("Skipping Live Activity request: Live Activities are disabled by user/system.")
            }
            return
        }
        loggedActivitiesDisabled = false

        let currentNow = now()
        guard currentNow >= nextRequestAttempt else { return }

        do {
            let created = try driver.request(attributes: attributes, content: content(state, at: currentNow))
            activity = created
            lastSentState = state
            lastSentAt = currentNow
            nextRefresh = currentNow.addingTimeInterval(keepAliveInterval)
            pendingPostureCandidate = nil
            lastError = nil
            nextRequestAttempt = .distantPast
        } catch {
            lastError = error.localizedDescription
            nextRequestAttempt = currentNow.addingTimeInterval(config.retryBackoffSeconds)
            Self.logger.error("Failed to request posture Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    func update(_ state: State) {
        let currentNow = now()

        if attributes != nil, !isActivityAlive {
            ensureRunning(with: state)
            if isActivityAlive { return }
        }

        guard let activity, isActivityAlive else { return }

        if state.posture != .paused {
            disconnectGraceDeadline = nil
        }

        guard let previous = lastSentState else {
            sendImmediate(state, to: activity, at: currentNow)
            return
        }

        let speciesChanged = state.species != previous.species
        // Into or out of "not measuring": these are facts, not posture jitter.
        let notMeasuring: Set<State.Posture> = [.paused, .backgroundOff, .needsSetup]
        let pausedTransition = state.posture != previous.posture
            && (notMeasuring.contains(state.posture) || notMeasuring.contains(previous.posture))

        // Companion swaps and pause/resume transitions should reflect immediately.
        if speciesChanged || pausedTransition {
            sendPosture(state, to: activity, at: currentNow)
            return
        }

        if state.posture != previous.posture {
            if config.postureDebounceSeconds <= 0 {
                if currentNow.timeIntervalSince(lastSentAt) >= config.minPostureUpdateGap {
                    sendPosture(state, to: activity, at: currentNow)
                }
                return
            }

            guard var candidate = pendingPostureCandidate, candidate.posture == state.posture else {
                pendingPostureCandidate = (state.posture, currentNow, nil)
                return
            }
            if let revertedAt = candidate.revertedAt {
                if currentNow.timeIntervalSince(revertedAt) >= config.flickerToleranceSeconds {
                    candidate.since = currentNow
                }
                candidate.revertedAt = nil
                pendingPostureCandidate = candidate
            }

            let heldLongEnough = currentNow.timeIntervalSince(candidate.since) >= config.postureDebounceSeconds
            let gapElapsed = currentNow.timeIntervalSince(lastSentAt) >= config.minPostureUpdateGap
            if heldLongEnough && gapElapsed {
                sendPosture(state, to: activity, at: currentNow)
            }
            return
        }

        // Back to what is on screen. A very short return keeps the candidate alive, so
        // noise can't postpone a real change for ever.
        if var candidate = pendingPostureCandidate {
            if let revertedAt = candidate.revertedAt {
                if currentNow.timeIntervalSince(revertedAt) >= config.flickerToleranceSeconds {
                    pendingPostureCandidate = nil
                }
            } else {
                candidate.revertedAt = currentNow
                pendingPostureCandidate = candidate
            }
        }

        let confirmDue = !driver.isForegroundActive && confirmAt.map { currentNow >= $0 } == true
        let displayBehind = !driver.isForegroundActive
            && activity.displayedState.map { $0.posture != previous.posture } == true
            && currentNow.timeIntervalSince(lastSentAt) >= config.confirmAfterSeconds

        if state.goodMinutes != previous.goodMinutes || currentNow >= nextRefresh
            || confirmDue || displayBehind {
            sendImmediate(state, to: activity, at: currentNow)
        }
    }

    /// Send now even if nothing changed: leaving the screen is the last moment an update
    /// is sure to land, and it has to carry the short background stale date.
    func refresh(_ state: State) {
        guard let activity, isActivityAlive else { return update(state) }
        sendPosture(state, to: activity, at: now())
    }

    private var keepAliveInterval: TimeInterval {
        driver.isForegroundActive ? config.keepAliveInterval : config.backgroundKeepAliveInterval
    }

    private func sendPosture(_ state: State, to activity: any PostureActivityHandle, at currentNow: Date) {
        sendImmediate(state, to: activity, at: currentNow)
        confirmAt = currentNow.addingTimeInterval(config.confirmAfterSeconds)
    }

    /// Keeps the Live Activity alive in `.paused` ("Waiting for AirPods") state for a short
    /// grace period when AirPods disconnect unexpectedly, so brief dropouts in the background
    /// don't permanently kill the Live Activity.
    func beginDisconnectGrace(goodMinutes: Int, species: Species) {
        guard isActivityAlive, let activity else {
            end()
            return
        }
        let currentNow = now()
        disconnectGraceDeadline = currentNow.addingTimeInterval(config.disconnectGraceSeconds)
        pendingPostureCandidate = nil
        let pausedState = State(
            posture: .paused,
            goodMinutes: goodMinutes,
            species: species.rawValue
        )
        sendImmediate(pausedState, to: activity, at: currentNow)
    }

    /// Ends the Live Activity once the disconnect grace window expires without reconnection.
    func tickDisconnectGrace() {
        guard let deadline = disconnectGraceDeadline else { return }
        if !isActivityAlive {
            end()
            return
        }
        if now() >= deadline {
            end()
        }
    }

    func end() {
        attributes = nil
        lastSentState = nil
        pendingPostureCandidate = nil
        disconnectGraceDeadline = nil
        nextRequestAttempt = .distantPast
        confirmAt = nil
        unsentContent = nil
        guard let activity else { return }
        self.activity = nil
        enqueue { await activity.end(dismissalPolicy: .immediate) }
    }

    /// Wait for any queued async ActivityKit operations to settle (used by tests).
    func flushPendingOperations() async {
        await pendingUpdate?.value
    }

    private func sendImmediate(_ state: State, to activity: any PostureActivityHandle, at currentNow: Date) {
        lastSentState = state
        lastSentAt = currentNow
        nextRefresh = currentNow.addingTimeInterval(keepAliveInterval)
        pendingPostureCandidate = nil
        confirmAt = nil
        TrackingLog.note("live activity send \(state.posture.rawValue)")
        let alreadyQueued = unsentContent != nil
        unsentContent = content(state, at: currentNow)
        guard !alreadyQueued else { return }
        enqueue { [weak self] in
            guard let next = self?.unsentContent else { return }
            self?.unsentContent = nil
            await activity.update(next)
        }
    }

    private func content(_ state: State, at currentNow: Date) -> ActivityContent<State> {
        // Well past the keep-alive, so a healthy session never goes stale. Apple's
        // update budget is for push notifications, not updates sent by the app.
        let interval = driver.isForegroundActive ? config.staleInterval : config.backgroundStaleInterval
        return ActivityContent(state: state, staleDate: currentNow.addingTimeInterval(interval))
    }

    private func enqueue(_ operation: @escaping () async -> Void) {
        let previous = pendingUpdate
        pendingUpdate = Task {
            await previous?.value
            await operation()
        }
    }
}
