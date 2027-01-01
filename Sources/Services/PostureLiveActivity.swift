import ActivityKit
import Combine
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
    /// `timestamp` orders this update against pushes (iOS 17.2 and later).
    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>, timestamp: Date) async
    /// Reports the activity's push token, now and whenever it rotates, as lowercase hex.
    func observePushToken(_ onToken: @escaping @MainActor (String) -> Void)
    func end(dismissalPolicy: ActivityUIDismissalPolicy) async
}

@MainActor
protocol PostureActivityDriver {
    var isForegroundActive: Bool { get }
    var areActivitiesEnabled: Bool { get }
    func existingActivities() -> [any PostureActivityHandle]
    func request(
        attributes: PostureActivityAttributes,
        content: ActivityContent<PostureActivityAttributes.ContentState>,
        wantsPushToken: Bool
    ) throws -> any PostureActivityHandle
    /// Ends every card and returns only once that is done, for when the app is about to exit.
    func endAllBeforeExit()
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

    private var tokenTask: Task<Void, Never>?

    func observePushToken(_ onToken: @escaping @MainActor (String) -> Void) {
        tokenTask?.cancel()
        tokenTask = Task { [activity] in
            for await data in activity.pushTokenUpdates {
                TrackingLog.note("push token received")
                onToken(data.map { String(format: "%02x", $0) }.joined())
            }
        }
    }

    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>, timestamp: Date) async {
        // The last update before a suspension ("paused") has to get through.
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "posture-live-activity") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        if #available(iOS 17.2, *) {
            await activity.update(content, alertConfiguration: nil, timestamp: timestamp)
        } else {
            await activity.update(content)
        }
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
        tokenTask?.cancel()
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
        content: ActivityContent<PostureActivityAttributes.ContentState>,
        wantsPushToken: Bool
    ) throws -> any PostureActivityHandle {
        if wantsPushToken {
            do {
                return ActivityKitHandle(activity: try Activity.request(
                    attributes: attributes, content: content, pushType: .token))
            } catch {
                // A card without pushes is still better than none.
                TrackingLog.note("push activity request failed \((error as NSError).code)")
            }
        }
        let activity = try Activity.request(attributes: attributes, content: content)
        return ActivityKitHandle(activity: activity)
    }

    func endAllBeforeExit() {
        // The main thread waits here, so the work must not need it. The process is gone
        // as soon as `willTerminate` returns.
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for activity in Activity<PostureActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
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
/// - Off screen, sends changes to the push relay too (`LiveActivityPushSender`), since
///   iOS may refuse local updates from an app that only plays audio. Without a working
///   push route the card says "Tracking in background" instead of keeping a colour.
@MainActor
final class PostureLiveActivity {
    typealias Attributes = PostureActivityAttributes
    typealias State = Attributes.ContentState

    struct Configuration {
        /// How long to keep the Live Activity alive in `.paused` ("Waiting for AirPods")
        /// state after an unexpected disconnect before ending it.
        var disconnectGraceSeconds: TimeInterval = 30
        // Use the same window across scene transitions. A missed heartbeat
        // still leaves time for the next update before the card expires.
        var staleInterval: TimeInterval = 60
        var keepAliveInterval: TimeInterval = 20
        /// Deadline off screen with a push route. See `LiveActivityPushSender.Limits.deadline`.
        var backgroundStaleInterval: TimeInterval = 600
        /// Deadline of the "Tracking in background" card, and the limit of its timer. iOS
        /// refuses updates once the app only plays audio, so the one sent while leaving has
        /// to last the session. It is also the longest the card can still claim tracking
        /// if the app dies unnoticed.
        var neutralStaleInterval: TimeInterval = 2 * 3_600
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

    private var terminationObserver: AnyCancellable?
    private var attributes: Attributes?
    private var activity: (any PostureActivityHandle)?
    private var lastSentState: State?
    private var lastSentAt = Date.distantPast
    private var nextRefresh = Date.distantPast
    private var nextRequestAttempt = Date.distantPast
    private var pendingPostureCandidate: (posture: State.Posture, since: Date, revertedAt: Date?)?
    private var confirmAt: Date?
    /// Only the newest content waits for ActivityKit; older ones are never replayed.
    private var unsentContent: (content: ActivityContent<State>, timestamp: Date)?
    private var disconnectGraceDeadline: Date?
    private var loggedActivitiesDisabled = false
    private var pendingUpdate: Task<Void, Never>?
    private let timeline: LiveActivityTimeline
    private let pusher: any LiveActivityPushing
    /// Set from the moment the app starts to leave, before iOS reports it as inactive.
    private var isLeaving = false
    /// What the last local update put on the card.
    private var lastLocal: (posture: State.Posture, pushed: Bool)?

    /// Most recent `Activity.request` failure or authorization issue, for diagnostics.
    private(set) var lastError: String?

    var isInDisconnectGrace: Bool { disconnectGraceDeadline != nil }
    var hasLiveActivity: Bool { isActivityAlive }

    init(
        driver: (any PostureActivityDriver)? = nil,
        now: @escaping () -> Date = Date.init,
        configuration: Configuration = Configuration(),
        pusher: (any LiveActivityPushing)? = nil
    ) {
        let timeline = LiveActivityTimeline(now: now)
        self.timeline = timeline
        self.pusher = pusher ?? LiveActivityPushSender(
            // Test doubles of the driver never talk to a real relay.
            endpoint: driver == nil ? .fromBundle() : nil,
            timeline: timeline,
            frequentPushesEnabled: { ActivityAuthorizationInfo().frequentPushesEnabled })
        self.driver = driver ?? ActivityKitDriver()
        self.now = now
        self.config = configuration
        terminationObserver = NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in
                self?.end()
                self?.driver.endAllBeforeExit()
            }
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
            pusher.setToken(nil)
        }

        guard let attributes, activity == nil else { return }
        guard driver.isForegroundActive else { return }

        guard driver.areActivitiesEnabled else {
            if !loggedActivitiesDisabled {
                loggedActivitiesDisabled = true
                lastError = "Live Activities are disabled in iOS Settings."
                TrackingLog.note("activity not requested: Live Activities are off in Settings")
                Self.logger.notice("Skipping Live Activity request: Live Activities are disabled by user/system.")
            }
            return
        }
        loggedActivitiesDisabled = false

        let currentNow = now()
        guard currentNow >= nextRequestAttempt else { return }

        do {
            let shown = localState(state)
            pusher.setToken(nil)
            let created = try driver.request(attributes: attributes, content: content(shown, at: currentNow),
                                             wantsPushToken: pusher.isConfigured)
            activity = created
            lastLocal = (shown.posture, false)
            if pusher.isConfigured {
                created.observePushToken { [weak self, weak created] token in
                    guard let self, let created, self.activity === created,
                          let state = self.lastSentState else { return }
                    // Tried at once, even in the foreground, so the route is proven
                    // before the app has to rely on it.
                    self.pusher.setToken(token)
                    self.pusher.offer(state, leaving: true)
                }
            }
            TrackingLog.note("activity requested \(shown.posture.rawValue)")
            lastSentState = state
            lastSentAt = currentNow
            nextRefresh = currentNow.addingTimeInterval(config.keepAliveInterval)
            pendingPostureCandidate = nil
            lastError = nil
            nextRequestAttempt = .distantPast
        } catch {
            lastError = error.localizedDescription
            TrackingLog.note("activity request failed \((error as NSError).domain) \((error as NSError).code)")
            nextRequestAttempt = currentNow.addingTimeInterval(config.retryBackoffSeconds)
            Self.logger.error("Failed to request posture Live Activity: \(error.localizedDescription, privacy: .public)")
        }
    }

    private var isForeground: Bool { !isLeaving && driver.isForegroundActive }

    /// Off screen with no working push route, a posture shown now could never be
    /// corrected, so the card only says that tracking goes on.
    private func localState(_ state: State) -> State {
        guard !isForeground, !pusher.isAvailable else { return state }
        switch state.posture {
        case .calibrating, .upright, .slouching:
            var neutral = state
            neutral.posture = .inBackground
            return neutral
        case .paused, .backgroundOff, .needsSetup, .inBackground:
            return state
        }
    }

    /// The app is leaving the screen: the last moment a local update is sure to land.
    func leaveForeground(_ state: State) {
        isLeaving = true
        refresh(state)
    }

    func enterForeground() {
        isLeaving = false
    }

    func update(_ state: State) {
        let currentNow = now()
        defer { pusher.tick() }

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

        // The route came or went, or the app is back: what the card should hold changed
        // although the posture did not.
        let cardOutdated = lastLocal.map {
            $0.posture != localState(state).posture || ($0.pushed && isForeground)
        } == true

        let confirmDue = !driver.isForegroundActive && confirmAt.map { currentNow >= $0 } == true
        let displayBehind = !driver.isForegroundActive
            && activity.displayedState.map { $0.posture != lastLocal?.posture } == true
            && currentNow.timeIntervalSince(lastSentAt) >= config.confirmAfterSeconds

        if state.goodMinutes != previous.goodMinutes || currentNow >= nextRefresh
            || confirmDue || displayBehind || cardOutdated {
            sendImmediate(state, to: activity, at: currentNow)
        }
    }

    /// Send now even if nothing changed: leaving the screen is the last moment an update
    /// is sure to land, and it has to renew the timer deadline.
    func refresh(_ state: State) {
        guard let activity, isActivityAlive else { return update(state) }
        sendPosture(state, to: activity, at: now(), leaving: true)
    }

    private func sendPosture(_ state: State, to activity: any PostureActivityHandle, at currentNow: Date,
                             leaving: Bool = false) {
        sendImmediate(state, to: activity, at: currentNow, leaving: leaving)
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
        } else {
            pusher.tick()
        }
    }

    func end() {
        // The local end below may be refused off screen, like any update.
        if activity != nil, !isForeground, var final = lastSentState {
            final.posture = .paused
            pusher.end(final)
        } else {
            pusher.setToken(nil)
        }
        lastLocal = nil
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
        await pusher.flush()
    }

    private func sendImmediate(_ state: State, to activity: any PostureActivityHandle, at currentNow: Date,
                               leaving: Bool = false) {
        lastSentState = state
        lastSentAt = currentNow
        nextRefresh = currentNow.addingTimeInterval(config.keepAliveInterval)
        pendingPostureCandidate = nil
        confirmAt = nil
        let shown = localState(state)
        let pushed = !isForeground && pusher.isAvailable
        lastLocal = (shown.posture, pushed)
        TrackingLog.note("live activity send \(state.posture.rawValue) local=\(shown.posture.rawValue) push=\(pushed)")
        let alreadyQueued = unsentContent != nil
        unsentContent = (content(shown, at: currentNow), timeline.localStamp())
        if isForeground {
            pusher.shownLocally(state)
        } else {
            pusher.offer(state, leaving: leaving)
        }
        guard !alreadyQueued else { return }
        enqueue { [weak self] in
            guard let next = self?.unsentContent else { return }
            self?.unsentContent = nil
            await activity.update(next.content, timestamp: next.timestamp)
        }
    }

    private func content(_ state: State, at currentNow: Date) -> ActivityContent<State> {
        // Well past the keep-alive, so a healthy session never goes stale. Apple's
        // update budget is for push notifications, not updates sent by the app.
        // Off screen the app cannot count on renewing the card every 20 s. With pushes it
        // lasts until well after the next heartbeat; the neutral card may never be renewed.
        let lifetime: TimeInterval
        if isForeground {
            lifetime = config.staleInterval
        } else if state.posture == .inBackground {
            lifetime = config.neutralStaleInterval
        } else {
            lifetime = pusher.isAvailable ? config.backgroundStaleInterval : config.staleInterval
        }
        var snapshot = state
        snapshot.updatedAt = currentNow
        snapshot.validUntil = currentNow.addingTimeInterval(lifetime)
        return ActivityContent(state: snapshot, staleDate: snapshot.validUntil)
    }

    private func enqueue(_ operation: @escaping () async -> Void) {
        let previous = pendingUpdate
        // Asked for now: a session that stops off screen has just stopped its audio, and
        // without this the app could be suspended before the card hears about it.
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "posture-live-activity-queue") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        pendingUpdate = Task {
            await previous?.value
            await operation()
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }
}
