import Foundation
import Combine
import SwiftUI
import UIKit

/// A short-lived, on-device acknowledgement shown on Today when a measured one-hour
/// Turtle Time target turns into a care day.
struct TurtleCareCelebration: Equatable, Identifiable {
    let id = UUID()
    let message: String
}

/// Everything the UI binds to, and the wiring between sensing and the game systems.
///
/// Responsibilities:
///  - own the active `MotionSource` (real AirPods on device, simulated on Simulator)
///  - drive the `PostureEngine` from the sample stream (status + alerts)
///  - evolve the three game systems on a steady 1s heartbeat from the current status
///  - manage the per-session opt-out / calibration-confirm flow
///  - persist the small amount of durable state locally
///  - feed the social layer: live posture for friends, slouch alerts to friends
@MainActor
final class AppStore: ObservableObject {

    // MARK: Durable state
    @Published var game = GameState()
    /// Sitwell has one companion: the turtle. The stored shape remains for compatibility
    /// with earlier saves, but it is normalized to turtle on every launch.
    @Published var look = OtterLook()
    /// What friends call you. Set in onboarding.
    @Published var displayName = ""
    /// False until onboarding is done — RootView shows it until then.
    @Published var hasOnboarded = false
    @Published var settings = PostureSettings()
    /// Per-day posture totals for the calendar, keyed "yyyy-MM-dd".
    @Published var dailyLog: [String: DayRecord] = [:]
    /// Cleared by HomeView after its non-blocking celebration banner has been seen.
    @Published var turtleCareCelebration: TurtleCareCelebration?

    // MARK: Social (kept locally while the Friends experience is paused)
    let social = SocialStore()
    let premium = PremiumStore()

    /// Which tab is showing (0 Today, 1 Aquarium, 2 Calendar, 3 Analytics, 4 Settings).
    /// Dev affordance: launch on a tab
    /// via `SIMCTL_CHILD_SC_TAB=n xcrun simctl launch …`.
    @Published var selectedTab = 0

    /// Whether the system allows our notifications: true / false (denied) / nil (not asked
    /// yet, or not checked).
    /// Distinct from `settings.notificationsEnabled`: the user can deny the OS prompt and
    /// the in-app toggle would otherwise lie about nudges working.
    @Published var notificationsAuthorized: Bool?
    /// The person said "Not now" to notifications in onboarding: never prompt on our own
    /// after that (Today keeps a card to turn them on).
    var notificationsDeclined: Bool {
        get { UserDefaults.standard.bool(forKey: "sitwell.notifications.declined") }
        set { UserDefaults.standard.set(newValue, forKey: "sitwell.notifications.declined") }
    }

    /// Whether the app is currently outside the foreground.
    private var inBackground = false

    // MARK: Debug
    @Published private(set) var debugMode = false

    /// Why the real motion source has no feed — drives honest "paused" copy. AirPods
    /// connected for *audio* still show as unavailable here when motion access was denied,
    /// the model has no motion sensors (1st/2nd gen), or they're not in the user's ears.
    var motionBlockedReason: MotionBlockedReason {
        usingSimulatedSource ? .notStreaming : realSource.blockedReason
    }

    /// Health readout of the REAL AirPods source for the Settings debug section (always
    /// the real source, even when the sim source is active — that's the one to debug).
    var motionDiagnostics: String { realSource.diagnosticSummary }

    // MARK: Live session state
    @Published var motionAvailable = false
    @Published var status: PostureStatus = .unavailable {
        didSet { if status != oldValue { postureStateChanged(from: oldValue) } }
    }
    /// Reserved for a future optional celebration; recovery currently returns directly
    /// through the posture frames without a stretch.
    @Published private(set) var recoveryStretchStart: Date?
    /// Captured posture used to bridge smoothly into the recovery stretch.
    @Published private(set) var recoveryStartProgress: Double = 0
    @Published private(set) var connectionWakeStart: Date?
    /// The reverse wake sequence used to settle naturally into sleep when tracking ends.
    @Published private(set) var connectionSleepStart: Date?
    /// Direction of the current slouch (forward / left / right), for status copy.
    @Published var slouchSide: SlouchSide = .none
    /// A lightly filtered, non-rounded angle solely for the companion's motion.  The
    /// dashboard continues to use `forwardDeviation` rounded to whole degrees.
    @Published private(set) var avatarForwardDeviation: Double = 0
    @Published var forwardDeviation: Double = 0
    @Published var currentPitch: Double = 0
    @Published var currentAbsoluteTilt: Double = 0
    /// True once tracking has been off for `dozeAfter` seconds: the otter falls asleep.
    /// Cleared the moment tracking resumes.
    @Published private(set) var dozing = false
    private var untrackedSeconds: TimeInterval = 0
    static let dozeAfter: TimeInterval = 45
    private var smoothedAvatarDeviation: Double = 0
    private var lastAvatarPosePublish: TimeInterval = -Double.infinity
    /// The drawing currently on screen.  Sensor readings may jump several degrees between
    /// samples, but the companion must always travel through every hand-drawn pose.
    private var displayedAvatarFrame = 0
    /// Frame zero is shared with idle.  Hold it for two display beats when entering or
    /// leaving a slouch so a sensor jump cannot cut from idle straight to Posture1.
    private var postureZeroBridgeActive = false
    private var postureZeroBridgeTicksRemaining = 0

    @Published var isTrackingSession = false {
        didSet {
            guard isTrackingSession != oldValue else { return }
            postureStateChanged()
            if isTrackingSession {
                beginWakeTransitionIfNeeded()
                sessionGoodSeconds = 0   // fresh tally for this session's summary
                beginHeadMotionSession()
                askForNotificationsIfNeeded()
            } else {
                // Drop transient slouch timing so a slouch that straddles the pause isn't
                // counted as "sustained" across the paused minutes (instant alert on resume).
                engine.pauseTracking()
                smoothedAvatarDeviation = 0
                avatarForwardDeviation = 0
                lastAvatarPosePublish = -Double.infinity
                displayedAvatarFrame = 0
                postureZeroBridgeActive = false
                postureZeroBridgeTicksRemaining = 0
                resumeSensingIfPaused()   // never leave the source duty-paused while idle
                finishAnalyticsRun()
                finishHeadMotionSession()
                clearSlouchCoachingState()
                beginSleepTransition()
            }
        }
    }

    /// Good-posture seconds accrued in the *current* session, for the "session ended" summary.
    private var sessionGoodSeconds: TimeInterval = 0
    /// The compact chart trace currently receiving AirPods samples. The record itself
    /// lives in `dailyLog`, so it survives relaunches; this just locates the active value.
    private var activeHeadMotionSession: (dayKey: String, id: UUID, startedAt: Date)?

    private enum AnalyticsPosture { case good, slouching }
    private var analyticsPosture: AnalyticsPosture?
    private var analyticsRunSeconds: TimeInterval = 0
    private var currentSlouchHadNudge = false
    private var currentNudgeTimestamp: TimeInterval?

    /// When the last "session started" notice fired, so reconnect flaps don't spam it.
    private var lastSessionStartNotice: Date?

    /// When the motion source last dropped — a quick re-wear keeps the old baseline.
    private var unavailableSince: Date?
    /// Independent coordinator watchdog. If an iOS route/delegate callback is missed,
    /// silence from the real motion stream still terminates the session.
    private var lastMotionSampleUptime: TimeInterval = 0
    // MARK: Debug
    @Published var usingSimulatedSource: Bool
    let simulatedSource = SimulatedMotionSource()

    private let realSource = HeadphoneMotionSource()
    private var activeSource: MotionSource { usingSimulatedSource ? simulatedSource : realSource }

    private let engine: PostureEngine
    private let postureLiveActivity = PostureLiveActivity()
    private var cancellables = Set<AnyCancellable>()
    /// Kept separate from motion-source subscriptions: switching between real and
    /// simulated motion deliberately clears those, but must not stop listening for a
    /// Premium entitlement that arrives while a session is already running.
    private var premiumCancellables = Set<AnyCancellable>()
    // A GCD timer keeps game state updates consistent while the app is active.
    private var heartbeat: DispatchSourceTimer?
    private var saveTickCounter = 0

    private let persistenceKey = "sitwell.state.v1"

    init() {
        #if targetEnvironment(simulator)
        usingSimulatedSource = true
        #else
        usingSimulatedSource = false
        #endif
        // Settle: discard the first seconds after wear (seating the buds poisons the
        // baseline). No post-calibration grace: the hold time ("Hold for") already keeps a
        // fresh baseline from triggering an instant reminder.
        engine = PostureEngine(settings: PostureSettings(),
                               wearSettleSeconds: 2,
                               postCalibrationGraceSeconds: 0)
        load()
        look = OtterLook(species: .turtle)
        engine.update(settings: settings)   // sync engine to whatever load() restored
        social.nudgeCooldown = settings.nudgeCooldownMinutes * 60
        postureLiveActivity.endStale()

        // A person can unlock Premium after their AirPods session has already begun.
        // Start the compact trace at that moment rather than making them pause/reconnect
        // or leaving Analytics to incorrectly suggest that tracking is off.
        premium.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isTrackingSession, self.premium.isPremiumActive else { return }
                    self.beginHeadMotionSession()
                }
            }
            .store(in: &premiumCancellables)

        social.currentProfile = { [weak self] in
            self?.myProfile ?? FriendProfile(id: "", name: "", look: OtterLook(), status: .away,
                                             statusAt: Date(), goodMinutesToday: 0, streak: 0,
                                             sharesSlouchAlerts: false)
        }
        NotificationManager.shared.onNudgeBack = { [weak self] code in
            await self?.social.nudge(code: code)
        }
        NotificationManager.shared.onFriendNudge = { [weak self] code, name, kind in
            self?.social.recordIncomingNudge(from: code, fromName: name, kind: kind)
        }
        #if DEBUG
        // Dev affordance: `SIMCTL_CHILD_SC_SEED=1 xcrun simctl launch …` skips onboarding
        // with a sample companion and the demo friends, for screenshots and UI checks.
        if ProcessInfo.processInfo.environment["SC_SEED"] == "1", !hasOnboarded {
            displayName = "Alex"
            hasOnboarded = true
            game.credits = 240
            settings.notificationsEnabled = false   // no system alert over screenshots
            settings.alertBanner = false
            settings.sessionNotices = false
            seedDebugCalendar()
            game.nameActiveTurtle("Moss")
        }
        #endif
        NotificationManager.shared.onOpenFriends = { }
    }

    // MARK: Otter + friends

    /// How your otter stands right now, mirroring you.
    var otterPose: OtterPose {
        // No connected AirPods means there is no posture session to mirror.  Go directly
        // to the sleeping pose instead of briefly strolling around as if still on duty.
        guard isTrackingSession else { return .resting }
        // Every direction uses the same forward-slouch drawings. A lateral lean gets
        // progressively more pronounced with the measured angle, but never mirrors or
        // rotates the turtle.
        let threshold = settings.thresholdDegrees
        let visualStart = max(1.5, threshold * 0.25)
        let fullTextNeck = threshold + 20
        let measuredAmount = min(1, max(0, (avatarForwardDeviation - visualStart)
                                         / (fullTextNeck - visualStart)))
        // The engine has already classified this as a forward slouch. Keep a small
        // visible reminder even while the smoothed avatar deviation is catching up.
        let forwardReminder = status == .slouching && slouchSide == .forward ? 0.28 : 0
        let amount = max(measuredAmount, forwardReminder)
        return amount > 0.001 ? .slouch(amount) : .upright
    }

    /// Walking is reserved for an explicit future room interaction.  A disconnected
    /// companion always rests, so its state communicates that tracking is paused.
    var companionIsWalking: Bool { false }

    /// What you're doing right now, for your own screens.
    var localStatus: LiveStatus {
        guard isTrackingSession else { return .away }
        switch status {
        case .good: return .good
        case .slouching: return .slouching
        default: return .away
        }
    }

    /// What friends see: your status, or always "away" when you've turned sharing off.
    var liveStatus: LiveStatus {
        settings.shareLiveStatus ? localStatus : .away
    }

    /// What friends see about me.
    var myProfile: FriendProfile {
        FriendProfile(id: social.myCode,
                      name: displayName.isEmpty ? "Friend" : displayName,
                      look: look,
                      status: liveStatus, statusAt: Date(),
                      goodMinutesToday: Int(todayGoodSeconds / 60),
                      streak: PostureStats.currentStreak(in: dailyLog),
                      sharesSlouchAlerts: settings.shareSlouchAlerts)
    }

    private func postureStateChanged(from previous: PostureStatus? = nil) {
        if status != .slouching { slouchRunSeconds = 0 }
        // Recovery is intentionally gesture-free: the same posture sequence simply
        // walks back to neutral.  Cancel any stale one-shot event from an older build.
        recoveryStretchStart = nil
        recoveryStartProgress = 0
        social.profileChanged()
    }

    /// Onboarding's last step. Names the turtle and starts everything `onAppActive` held back.
    func completeOnboarding(name: String) {
        self.look = OtterLook(species: .turtle)
        displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        game.nameActiveTurtle(displayName)
        hasOnboarded = true
        Haptics.success()
        save()
        onAppActive()
    }

    func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        displayName = trimmed
        game.nameActiveTurtle(trimmed)
        save()
        social.profileChanged()
    }

    /// A graduation starts a fresh companion cycle. This intentionally changes only the
    /// turtle's name, not the person's social profile name.
    func nameNextTurtle(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        game.nameActiveTurtle(trimmed)
        save()
    }

    func renameGraduatedTurtle(id: UUID, to name: String) {
        game.renameGrownTurtle(id: id, to: name)
        save()
    }

    /// Continuous slouching this stretch, for the friends' heads-up.
    private var slouchRunSeconds: TimeInterval = 0
    private var profileRefreshCounter = 0

    // MARK: Lifecycle

    private var isRunning = false

    func onAppActive() {
        inBackground = false
        NotificationManager.shared.cancelBackgroundLimitNotice()
        // Nothing asks for a permission, starts the AirPods feed, or publishes to friends
        // until onboarding is done — its last step explains each
        // first, then `completeOnboarding` comes back through here.
        guard hasOnboarded else { return }

        // Never prompt from here: permission is asked only when the person says yes
        // (onboarding's "Turn on nudges", or "Allow notifications" in Settings). Just read
        // the current state — a denial shows a fix-it hint in Settings — and register for
        // CloudKit pushes once allowed.
        Task { await refreshNotificationState() }

        // "Start Posture Session" intent (Siri / AirPods-connect automation): consume the
        // flag so it can't go stale. Tracking auto-starts as soon as a motion source is
        // available, so arming is only needed when motion is already live but paused.
        if SessionAutoStart.consume(), motionAvailable {
            isTrackingSession = true
        }
        if !observingAutoStart {
            observingAutoStart = true
            // The intent can also run while we're already in front (Siri, a Shortcut tile):
            // no scene change follows, so react to its notification directly.
            NotificationCenter.default.addObserver(forName: SessionAutoStart.requested, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, SessionAutoStart.consume(), self.motionAvailable else { return }
                    self.isTrackingSession = true
                }
            }
        }

        // Subscribe/start exactly once — onAppActive is called both by .onAppear and by
        // the scenePhase change, so guard against stacking duplicate subscriptions.
        if !isRunning {
            isRunning = true
            subscribe()
            activeSource.start()
            startHeartbeat()
        }
        if motionAvailable && !isTrackingSession {
            isTrackingSession = true
        }
    }

    func onAppInactive() { }

    func onAppBackground() {
        inBackground = true
        // Never enter the background while the energy-saving duty cycle has deliberately
        // stopped Core Motion. A paused source freezes availability by design, so AirPods
        // removed during that pause could otherwise leave a stale session running.
        resumeSensingIfPaused()
        guard isTrackingSession else {
            save()
            return
        }
        // There is no subscription-based background time cap. The OS may still suspend
        // us, so totals only include samples that were actually processed.
        NotificationManager.shared.cancelBackgroundLimitNotice()
        goodStreakSeconds = 0
        save()
    }

    /// Switch between real AirPods and the simulator at runtime (debug control).
    func setUsingSimulatedSource(_ useSim: Bool) {
        guard useSim != usingSimulatedSource else { return }
        activeSource.stop()
        // Coordinator-side duty-cycle state must reset with the source (stop() already
        // cleared the source-side pause; a stale `sensingPaused` here would immediately
        // "resume" the NEW source out from under its own lifecycle).
        sensingPaused = false
        dutyPhaseRemaining = 0
        goodStreakSeconds = 0
        cancellables.removeAll()
        usingSimulatedSource = useSim
        engine.recalibrate()
        isTrackingSession = false
        subscribe()
        activeSource.start()
    }

    /// Leaving Debug must restore the real hardware path. Previously this only hid the
    /// Debug card, so a previously enabled simulated motion feed kept the session alive
    /// and looked exactly like connected AirPods on a physical iPhone.
    func setDebugMode(_ enabled: Bool) {
        debugMode = enabled
        guard !enabled else { return }
        #if DEBUG
        premium.debugPremiumOverride = false
        social.setDemo(false)
        #endif
        if usingSimulatedSource { setUsingSimulatedSource(false) }
    }

    private func subscribe() {
        // DispatchQueue.main, NOT RunLoop.main: the RunLoop scheduler only delivers in the
        // default run-loop mode, so during touch tracking/scrolling every sample (and any
        // availability drop) queues up — posture status freezes and alerts fire late. The
        // sources deliberately use .common-mode timers to keep ticking through scrolls;
        // delivery has to match.
        activeSource.isAvailable
            .removeDuplicates()   // only react to real transitions, never repeated values
            .receive(on: DispatchQueue.main)
            .sink { [weak self] available in self?.handleAvailability(available) }
            .store(in: &cancellables)

        activeSource.samples
            .receive(on: DispatchQueue.main)
            .sink { [weak self] sample in self?.handleSample(sample) }
            .store(in: &cancellables)
    }

    // MARK: Session / wear handling

    private func handleAvailability(_ available: Bool) {
        let wasAvailable = motionAvailable
        motionAvailable = available

        if available && !wasAvailable {
            // Tracking is ALWAYS on while the app is running — begin the moment a motion
            // source becomes available. No per-session prompt or AirPods-connect opt-in.
            // Every connection begins from the visible resting pose, including first
            // launch and a quick re-wear. Always travel through the authored shell-to-idle
            // sequence instead of cutting directly to the upright sprite.
            beginWakeTransitionIfNeeded(force: true)
            isTrackingSession = true

            // Quick re-wear (buds out and back in within a few minutes): KEEP the old
            // baseline. Recalibrating here silently adopted whatever pose the user
            // happened to be in — usually hunched over the phone mid-use — as "upright",
            // after which real slouches measured from a slouched baseline and no nudge
            // could ever fire. The in-ear fit barely changes on a quick re-insert, so the
            // old baseline is still right; a long gap means a fresh session → recalibrate
            // (and the fresh 30s alert grace that comes with it). One-tap Recalibrate
            // still covers a bad fit after any re-wear.
            let quickRewear = unavailableSince.map { Date().timeIntervalSince($0) < 300 } ?? false
            if !(quickRewear && engine.isCalibrated) {
                engine.recalibrate()
            }
            unavailableSince = nil
            // Time-guarded so quick reconnect flaps (case open/close, brief BT drops)
            // don't spam session notices.
            if settings.sessionNotices {
                let now = Date()
                if lastSessionStartNotice.map({ now.timeIntervalSince($0) > 120 }) ?? true {
                    lastSessionStartNotice = now
                    NotificationManager.shared.fireSessionStarted()
                }
            }
        } else if !available {
            // A missing motion stream ends the session immediately. The user should never
            // see an active posture session after the AirPods have been taken away or
            // routed to another device.
            status = .unavailable
            unavailableSince = Date()   // for the quick-re-wear baseline decision above
            _ = engine.handleUnavailable()
            let wasTracking = isTrackingSession
            isTrackingSession = false
            NotificationManager.shared.cancelBackgroundLimitNotice()
            if wasTracking && settings.sessionNotices {
                NotificationManager.shared.fireSessionEnded(goodMinutes: Int(sessionGoodSeconds / 60))
            }
        }
    }

    private func beginSleepTransition() {
        guard connectionSleepStart == nil else { return }
        dozing = true
        // Decode the shared wake/sleep sequence before its first changing frame.
        OtterSprite.warmActionFrames(for: look.avatar, action: .wake)
        let sleepStart = Date()
        connectionSleepStart = sleepStart
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(OtterAction.sleep.duration))
            guard self?.connectionSleepStart == sleepStart else { return }
            self?.connectionSleepStart = nil
        }
    }

    private func beginWakeTransitionIfNeeded(force: Bool = false) {
        let interruptedSleepStart = connectionSleepStart
        let shouldWake = force || dozing || interruptedSleepStart != nil
        connectionSleepStart = nil
        dozing = false
        guard shouldWake, connectionWakeStart == nil else { return }

        OtterSprite.warmActionFrames(for: look.avatar, action: .wake)
        let now = Date()
        // If Play/reconnect interrupts the reverse sleep sequence, begin Wake on the
        // exact frame currently visible. This avoids jumping all the way into the shell
        // before standing back up.
        let startingFrame: Int
        if let sleepStart = interruptedSleepStart {
            let elapsed = max(0, now.timeIntervalSince(sleepStart))
            let reverseProgress = min(OtterAction.sleep.frames - 1,
                                      Int(elapsed / OtterAction.sleep.frameDuration))
            startingFrame = OtterAction.sleep.frames - 1 - reverseProgress
        } else {
            startingFrame = 0
        }
        let wakeStart = now.addingTimeInterval(-Double(startingFrame) * OtterAction.wake.frameDuration)
        let remaining = max(OtterAction.wake.frameDuration,
                            OtterAction.wake.duration - Double(startingFrame) * OtterAction.wake.frameDuration)
        connectionWakeStart = wakeStart
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard self?.connectionWakeStart == wakeStart else { return }
            self?.connectionWakeStart = nil
        }
    }

    func setTracking(_ on: Bool) {
        isTrackingSession = on
    }

    // MARK: Sample → posture

    private func handleSample(_ sample: MotionSample) {
        lastMotionSampleUptime = ProcessInfo.processInfo.systemUptime
        // Samples arrive at 25–60 Hz, and EVERY @Published assignment fires
        // objectWillChange — re-rendering every view observing this store, whether or not
        // the value changed. Publishing raw doubles per sample redrew the whole app up to
        // 60×/sec continuously (the main source of device heat). The engine still ingests
        // every sample below; only the UI mirrors are quantized to whole degrees and
        // published on actual change (whole degrees are all the UI ever displays).
        publishRounded(sample.pitchDegrees, into: \.currentPitch)
        publishRounded(sample.absoluteTiltDegrees, into: \.currentAbsoluteTilt)

        guard isTrackingSession else {
            // Not tracking: don't report good/slouching. Reflect availability only.
            if !motionAvailable && status != .unavailable { status = .unavailable }
            return
        }

        let previousStatus = status
        let tick = engine.ingest(sample)
        recordHeadMotionSample(sample, tick: tick)
        if previousStatus != .slouching, tick.status == .slouching {
            clearSlouchCoachingState()
        } else if previousStatus == .slouching, tick.status == .good {
            recordSlouchRecovery(at: sample.timestamp)
        } else if previousStatus == .slouching, tick.status != .slouching {
            clearSlouchCoachingState()
        }
        if status != tick.status { status = tick.status }
        if slouchSide != tick.side { slouchSide = tick.side }
        publishRounded(tick.forwardDeviation, into: \.forwardDeviation)
        publishAvatarDeviation(tick.forwardDeviation, timestamp: sample.timestamp)

        if tick.shouldAlert, fireSlouchAlert(side: tick.side), !currentSlouchHadNudge {
            currentSlouchHadNudge = true
            currentNudgeTimestamp = sample.timestamp
            let key = DayKey.key(for: Date())
            var record = dailyLog[key] ?? DayRecord()
            record.nudgeCount += 1
            dailyLog[key] = record
        }
    }

    /// Assign a UI-facing @Published double only when its whole-degree value changes,
    /// so the 25–60 Hz sample stream can't re-render the app at sensor rate.
    /// Deliberately a key path and NOT `inout`: inout write-back always invokes the
    /// setter on return (even when unchanged), which fires objectWillChange per sample —
    /// exactly the 60 Hz re-render storm this exists to prevent.
    private func publishRounded(_ value: Double, into keyPath: ReferenceWritableKeyPath<AppStore, Double>) {
        let rounded = value.rounded()
        if self[keyPath: keyPath] != rounded { self[keyPath: keyPath] = rounded }
    }

    /// Convert the high-frequency sensor stream into the exact discrete pose the sprite
    /// renderer can show. Publishing every sub-degree sample was invalidating the whole
    /// SwiftUI tree ~30 times/second even while the displayed frame had not changed.
    /// A filtered, snapped value gives one stable update per new drawing instead.
    private func publishAvatarDeviation(_ value: Double, timestamp: TimeInterval) {
        let target = max(0, value)
        smoothedAvatarDeviation += (target - smoothedAvatarDeviation) * 0.30
        // Publishing only when a drawing changes keeps the rest of SwiftUI inexpensive;
        // 45 Hz makes the 48-frame pose sequence feel continuous on a quick movement.
        guard timestamp - lastAvatarPosePublish >= 1.0 / 45.0 else { return }
        lastAvatarPosePublish = timestamp

        let visualStart = max(1.5, settings.thresholdDegrees * 0.25)
        let fullTextNeck = settings.thresholdDegrees + 20
        let progress = min(1, max(0, (smoothedAvatarDeviation - visualStart)
                                  / (fullTextNeck - visualStart)))
        let frameCount = 47 // 48 drawings, including the upright endpoint.
        let targetFrame = min(frameCount, max(0, Int((progress * Double(frameCount)).rounded())))
        // This is visually Posture0 (the exact Idle0 raster) while still selecting the
        // posture renderer rather than the independently ticking idle loop.
        let postureZeroDeviation = visualStart + (fullTextNeck - visualStart) * 0.0001

        if targetFrame > 0, displayedAvatarFrame == 0, !postureZeroBridgeActive {
            postureZeroBridgeActive = true
            postureZeroBridgeTicksRemaining = 1
            avatarForwardDeviation = postureZeroDeviation
            return
        }
        if postureZeroBridgeActive {
            if postureZeroBridgeTicksRemaining > 0 {
                postureZeroBridgeTicksRemaining -= 1
                avatarForwardDeviation = postureZeroDeviation
                return
            }
            // If the wearer settled back before Frame 1, quietly return to idle.
            if targetFrame == 0, displayedAvatarFrame == 0 {
                postureZeroBridgeActive = false
                avatarForwardDeviation = 0
                return
            }
            postureZeroBridgeActive = false
        }
        // Never skip a drawing.  This is especially important at 11°–15°, where a normal
        // sensor update can cross more than one visual threshold in a single sample.
        let nextFrame: Int
        if targetFrame > displayedAvatarFrame {
            nextFrame = displayedAvatarFrame + 1
        } else if targetFrame < displayedAvatarFrame {
            nextFrame = displayedAvatarFrame - 1
        } else {
            return
        }
        displayedAvatarFrame = nextFrame
        if nextFrame == 0, targetFrame == 0 {
            // The reverse trip also ends on the common neutral frame before idle resumes.
            postureZeroBridgeActive = true
            postureZeroBridgeTicksRemaining = 1
            avatarForwardDeviation = postureZeroDeviation
            return
        }
        let snappedProgress = Double(nextFrame) / Double(frameCount)
        let snappedDeviation = snappedProgress == 0
            ? 0
            : visualStart + snappedProgress * (fullTextNeck - visualStart)
        if abs(avatarForwardDeviation - snappedDeviation) > 0.0001 {
            avatarForwardDeviation = snappedDeviation
        }
    }

    /// A sustained slouch always becomes a real system notification. NotificationManager's
    /// willPresent delegate keeps the banner visible even while Sitwell is in the foreground.
    @discardableResult
    private func fireSlouchAlert(side: SlouchSide) -> Bool {
        guard settings.alertBanner else { return false }
        if settings.alertHaptics && UIApplication.shared.applicationState == .active {
            Haptics.gentleNudge()
        }
        NotificationManager.shared.fireSlouchNudge(withSound: true, side: side)
        return true
    }

    private func recordSlouchRecovery(at timestamp: TimeInterval) {
        let key = DayKey.key(for: Date())
        var record = dailyLog[key] ?? DayRecord()
        if currentSlouchHadNudge, let nudgeAt = currentNudgeTimestamp {
            record.nudgeRecoverySeconds.append(max(0, timestamp - nudgeAt))
        } else {
            record.selfCorrections += 1
        }
        dailyLog[key] = record
        clearSlouchCoachingState()
    }

    private func clearSlouchCoachingState() {
        currentSlouchHadNudge = false
        currentNudgeTimestamp = nil
    }

    // MARK: Per-session head motion history

    private func beginHeadMotionSession() {
        // Capture one compact trace for every real tracking session. Premium controls
        // whether the graph is revealed, not whether a session can start recording:
        // otherwise someone who unlocks Premium during an ongoing session loses all
        // of the time they had already tracked. Traces remain on-device and are still
        // discarded when they finish before the one-minute minimum.
        // Route/reconnect callbacks can request a start twice. Preserve the original
        // session instead of presenting two nearly identical charts.
        guard activeHeadMotionSession == nil else { return }
        let startedAt = Date()
        let id = UUID()
        let dayKey = DayKey.key(for: startedAt)
        var record = dailyLog[dayKey] ?? DayRecord()
        record.headMotionSessions.append(HeadMotionSession(id: id, startedAt: startedAt))
        // Drop any sub-minute traces created by an older build before reserving space
        // for this new session. A day with dozens of reconnects stays useful and light.
        record.headMotionSessions.removeAll {
            $0.endedAt != nil && !$0.qualifiesForSavedSession
        }
        if record.headMotionSessions.count > 30 {
            record.headMotionSessions.removeFirst(record.headMotionSessions.count - 30)
        }
        dailyLog[dayKey] = record
        activeHeadMotionSession = (dayKey, id, startedAt)
    }

    private func recordHeadMotionSample(_ sample: MotionSample, tick: PostureTick) {
        guard let active = activeHeadMotionSession,
              tick.status != .unavailable,
              var record = dailyLog[active.dayKey],
              let index = record.headMotionSessions.firstIndex(where: { $0.id == active.id }) else { return }
        let elapsed = max(0, Date().timeIntervalSince(active.startedAt))
        // Headphones deliver 25–60 samples a second. A chart stores one point every two
        // seconds, so publishing the day record for the discarded samples would still
        // invalidate every dashboard view at sensor rate and cause visible battery/scroll
        // pressure. Only publish when the compact trace actually changed.
        guard record.headMotionSessions[index].append(elapsed: elapsed,
                                                      forwardDegrees: max(0, tick.forwardDeviation),
                                                      lateralDegrees: tick.lateralDeviation) else { return }
        dailyLog[active.dayKey] = record
    }

    private func finishHeadMotionSession() {
        guard let active = activeHeadMotionSession,
              var record = dailyLog[active.dayKey],
              let index = record.headMotionSessions.firstIndex(where: { $0.id == active.id }) else {
            activeHeadMotionSession = nil
            return
        }
        record.headMotionSessions[index].finish()
        if !record.headMotionSessions[index].qualifiesForSavedSession {
            // A route callback can open and close before Core Motion has sent any reading,
            // and a short posture check has no useful trend. Neither becomes a session.
            record.headMotionSessions.remove(at: index)
        }
        dailyLog[active.dayKey] = record
        activeHeadMotionSession = nil
    }

    // MARK: Calibration controls

    /// One-tap recalibration available anywhere — drops the baseline so the next stable
    /// window re-captures it. Cheap to fix a bad baseline without reading a notification.
    func recalibrate() {
        // If the duty cycle has sensing paused, calibration would sit sample-starved for
        // up to the whole off-window — resume first so recapture starts immediately.
        resumeSensingIfPaused()
        goodStreakSeconds = 0
        // A debug slider is a test input, not a saved posture. Reset it with the
        // calibration action so a previous −30° lateral test cannot look like a bad
        // baseline after the user has asked to start over.
        if usingSimulatedSource {
            simulatedSource.setPitch(0)
            simulatedSource.setRoll(0)
        }
        forwardDeviation = 0
        slouchSide = .none
        smoothedAvatarDeviation = 0
        avatarForwardDeviation = 0
        displayedAvatarFrame = 0
        postureZeroBridgeActive = false
        postureZeroBridgeTicksRemaining = 0
        engine.recalibrate()
        Haptics.tap()
    }

    // MARK: Game heartbeat (the three systems evolve here, once per second)

    private func startHeartbeat() {
        heartbeat?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1.0, repeating: 1.0)
        t.setEventHandler { [weak self] in self?.tickGame(dt: 1.0) }
        t.resume()
        heartbeat = t
    }

    private func tickGame(dt: TimeInterval) {
        // A second, coordinator-level watchdog protects against a missed Core Motion
        // disconnect callback. It is disabled only during our intentional foreground
        // duty-cycle pause and for the debug simulator.
        if isTrackingSession, !usingSimulatedSource, !sensingPaused,
           lastMotionSampleUptime > 0,
           ProcessInfo.processInfo.systemUptime - lastMotionSampleUptime > 3.0 {
            handleAvailability(false)
            save()
            return
        }
        if isTrackingSession {
            switch status {
            case .good:
                updateAnalytics(.good, dt: dt)
                game.tickGoodPosture(dt: dt); logDay(good: dt)
                sessionGoodSeconds += dt
            case .slouching:
                updateAnalytics(.slouching, dt: dt)
                logDay(bad: dt)   // record it, but no penalty
                slouchRunSeconds += dt
                if settings.shareSlouchAlerts,
                   slouchRunSeconds >= settings.friendAlertMinutes * 60 {
                    social.sendSlouchAlert()   // rate-limited inside
                    slouchRunSeconds = 0
                }
            case .calibrating, .unavailable:
                finishAnalyticsRun()                         // don't reward/penalize
            }
        } else {
            finishAnalyticsRun()
        }

        updateDutyCycle(dt: dt)

        if isTrackingSession {
            untrackedSeconds = 0
            if dozing { dozing = false }
        } else {
            untrackedSeconds += dt
            if !dozing && untrackedSeconds >= Self.dozeAfter { dozing = true }
        }


        // Keep friends' view fresh. A one-minute heartbeat plus the two-minute stale
        // cutoff makes an inactive friend reliably become Away.
        profileRefreshCounter += 1
        if profileRefreshCounter >= 60 {
            profileRefreshCounter = 0
            if isTrackingSession { social.profileChanged() }
        }

        saveTickCounter += 1
        if saveTickCounter >= 10 { save(); saveTickCounter = 0 }
    }

    // MARK: Sensing duty cycle (heat / battery)

    /// Streaming head motion 25–60 Hz over Bluetooth nonstop is the dominant power cost
    /// of a tracking session — and most of that time the user is sitting fine. Once
    /// posture has been continuously good for `dutyCycleAfterGoodSeconds`, the source is
    /// duty-cycled: `dutyCycleOffSeconds` paused, `dutyCycleOnSeconds` listening — ~75%
    /// less sensor duty while posture stays good. Anything notable (slouch reading,
    /// calibration, session end) snaps back to full-rate instantly.
    ///
    /// Known tradeoffs, deliberately accepted:
    ///  - a slouch that begins mid-pause is noticed up to `dutyCycleOffSeconds` late
    ///    (on top of the user's sustained-slouch setting) — posture nudging tolerates it;
    ///  - AirPods removed mid-pause are noticed on resume (pause ≤15s + ~2s timeout);
    ///  - the paused gap keeps accruing "good" XP, which is fair: pausing only ever
    ///    happens after a long verified-good streak.
    private let dutyCycleAfterGoodSeconds: TimeInterval = 90
    private let dutyCycleOffSeconds: TimeInterval = 15
    private let dutyCycleOnSeconds: TimeInterval = 5

    private var goodStreakSeconds: TimeInterval = 0
    private var sensingPaused = false
    private var dutyPhaseRemaining: TimeInterval = 0

    private func updateDutyCycle(dt: TimeInterval) {
        guard isTrackingSession else {
            resumeSensingIfPaused()
            goodStreakSeconds = 0
            return
        }

        if sensingPaused {
            dutyPhaseRemaining -= dt
            if dutyPhaseRemaining <= 0 {
                resumeSensingIfPaused()
                // Re-arm: the next pause needs only the short listening window of
                // continued good posture, not the full initial streak.
                goodStreakSeconds = dutyCycleAfterGoodSeconds - dutyCycleOnSeconds
            }
            return
        }

        guard status == .good, !inBackground else {
            goodStreakSeconds = 0
            return
        }
        goodStreakSeconds += dt

        if goodStreakSeconds >= dutyCycleAfterGoodSeconds {
            sensingPaused = true
            dutyPhaseRemaining = dutyCycleOffSeconds
            activeSource.pause()
        }
    }

    private func resumeSensingIfPaused() {
        guard sensingPaused else { return }
        sensingPaused = false
        dutyPhaseRemaining = 0
        activeSource.resume()
    }

    /// Accumulate today's good/bad posture seconds for the calendar.
    private func logDay(good: TimeInterval = 0, bad: TimeInterval = 0) {
        let key = DayKey.key(for: Date())
        var rec = dailyLog[key] ?? DayRecord()
        rec.good += good
        rec.bad += bad
        dailyLog[key] = rec

        // Turtle Time is intentionally awarded from measured upright seconds, not an
        // editable goal or a tap. It is one pledge per local calendar day, so a long work
        // session cannot manufacture multiple claims in a single day.
        if good > 0,
           !game.activeTurtleName.isEmpty,
           game.earnTurtleCarePledgeIfEligible(dayKey: key, goodSeconds: rec.good) {
            let grown = game.applyCarePledgeToActiveTurtle(dayKey: key)
            if let grown {
                turtleCareCelebration = TurtleCareCelebration(
                    message: "\(grown.name) graduated in \(grown.daysToGrow) \(grown.daysToGrow == 1 ? "day" : "days") and joined your Aquarium.")
            }
            Haptics.success()
            // The ten-second autosave is normally enough for posture totals, but a newly
            // earned pledge should survive an immediate app close.
            save()
        }
    }

    private func updateAnalytics(_ posture: AnalyticsPosture, dt: TimeInterval) {
        if analyticsPosture != nil && analyticsPosture != posture { finishAnalyticsRun() }
        analyticsPosture = posture
        analyticsRunSeconds += dt
    }

    private func finishAnalyticsRun() {
        guard let posture = analyticsPosture, analyticsRunSeconds >= 2 else {
            analyticsPosture = nil
            analyticsRunSeconds = 0
            return
        }
        let key = DayKey.key(for: Date())
        var rec = dailyLog[key] ?? DayRecord()
        switch posture {
        case .good: rec.goodStreaks.append(analyticsRunSeconds)
        case .slouching: rec.slouchStreaks.append(analyticsRunSeconds)
        }
        dailyLog[key] = rec
        analyticsPosture = nil
        analyticsRunSeconds = 0
    }

    // MARK: Notifications

    private var observingAutoStart = false

    func refreshNotificationState() async {
        let state = await NotificationManager.shared.authorization()
        notificationsAuthorized = state
        if state == true { UIApplication.shared.registerForRemoteNotifications() }
    }

    /// Ask for notification permission — only ever in answer to the person tapping yes.
    func requestNotifications() async {
        notificationsDeclined = false
        _ = await NotificationManager.shared.requestAuthorization()
        await refreshNotificationState()
    }

    /// The first time tracking actually starts, ask for notifications if nobody has yet.
    /// Skipped
    /// if the person said "Not now" in onboarding.
    private func askForNotificationsIfNeeded() {
        #if DEBUG
        // Keeps simulator App Store captures focused on the app rather than a system prompt.
        guard ProcessInfo.processInfo.environment["SC_SUPPRESS_NOTIFICATIONS"] != "1" else { return }
        #endif
        guard hasOnboarded, !notificationsDeclined,
              settings.alertBanner || settings.sessionNotices else { return }
        Task {
            guard await NotificationManager.shared.authorization() == nil else { return }
            await requestNotifications()
        }
    }

    // MARK: Debug helpers (developer builds only)

    #if DEBUG
    func addDebugCredits(_ amount: Int) {
        game.credits += amount
        save()
    }

    /// Exercises the same completion path as the measured one-hour target without
    /// changing a person's real posture totals. Intended only for visual QA of the
    /// graduation banner and Aquarium card.
    func debugGraduateTurtle() {
        if game.activeTurtleName.isEmpty {
            game.nameActiveTurtle("Moss")
        }
        guard let grown = game.applyCarePledgeToActiveTurtle(dayKey: DayKey.key(for: Date())) else { return }
        turtleCareCelebration = TurtleCareCelebration(
            message: "\(grown.name) graduated in \(grown.daysToGrow) \(grown.daysToGrow == 1 ? "day" : "days") and joined your Aquarium.")
        Haptics.success()
        save()
    }

    /// Paint a few sample days into the calendar so the colors can be seen without waiting.
    func seedDebugCalendar() {
        let cal = Calendar.current
        for offset in 0..<14 {
            guard let day = cal.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let key = DayKey.key(for: day)
            // Alternate good / bad / neutral-ish for a visible spread.
            switch offset % 3 {
            case 0:
                dailyLog[key] = DayRecord(good: 1800, bad: 200,
                                          goodStreaks: [420, 640, 300],
                                          slouchStreaks: [40, 75], nudgeCount: 2,
                                          nudgeRecoverySeconds: [18, 24], selfCorrections: 1,
                                          uprightGoalMinutes: 20)
            case 1:
                dailyLog[key] = DayRecord(good: 300, bad: 1200,
                                          goodStreaks: [180, 240],
                                          slouchStreaks: [120, 90, 60], nudgeCount: 3,
                                          nudgeRecoverySeconds: [52, 88], selfCorrections: 0,
                                          uprightGoalMinutes: 20)
            default:
                dailyLog[key] = DayRecord(good: 900, bad: 600,
                                          goodStreaks: [300, 180],
                                          slouchStreaks: [180, 240], nudgeCount: 2,
                                          nudgeRecoverySeconds: [35], selfCorrections: 1,
                                          uprightGoalMinutes: 20)
            }
        }
        save()
    }
    #endif

    var todayGoodSeconds: TimeInterval {
        dailyLog[DayKey.key(for: Date())]?.good ?? 0
    }

    func updateSettings(_ newValue: PostureSettings) {
        settings = newValue
        engine.update(settings: newValue)
        social.nudgeCooldown = newValue.nudgeCooldownMinutes * 60
        save()
    }

    /// Removes only on-device posture history: daily totals, trend inputs, and compact
    /// head-motion traces. Settings, companion progress, purchases, and Friends stay intact.
    func resetAnalytics() {
        dailyLog = [:]
        analyticsPosture = nil
        analyticsRunSeconds = 0
        activeHeadMotionSession = nil
        sessionGoodSeconds = 0
        saveTickCounter = 0

        // A reset can happen mid-session. Start a fresh trace instead of appending to
        // the now-deleted session record when the next sensor sample arrives.
        if isTrackingSession { beginHeadMotionSession() }
        save()
    }

    // MARK: Persistence (tiny, local, no PII)

    /// What each retired piece cost (wardrobe, then the desk and everything on it), for
    /// the refund on load. The starter desk, laptop and mug were free.
    static let retiredPrices: [String: Int] = [
        "WearHeadphones": 90, "WearBucketHat": 80, "WearSageVest": 100, "WearPeachRaincoat": 120,
        "WearSoftScarf": 60, "HoldShell": 40, "HoldCracker": 30,
        "DeskCompact": 80, "DeskStanding": 150, "Chair": 90, "Footrest": 60, "Books": 40,
        "Calendar": 40, "FocusTimer": 60, "PhoneStand": 50, "DeskLamp": 70, "PencilCup": 30,
        "AromaDiffuser": 60, "MiniFan": 50, "FlowerVase": 50, "WaterBottle": 30,
    ]

    private struct Snapshot: Codable {
        var game: GameState
        /// Optional for saves from before companion selection.
        var look: OtterLook?
        var displayName: String
        var hasOnboarded: Bool
        var ownedIDs: [String]?
        var settings: PostureSettings
        var dailyLog: [String: DayRecord]?
    }

    func save() {
        let snap = Snapshot(game: game, look: look,
                            displayName: displayName, hasOnboarded: hasOnboarded,
                            ownedIDs: nil, settings: settings, dailyLog: dailyLog)
        if let data = try? JSONEncoder().encode(snap) {
            UserDefaults.standard.set(data, forKey: persistenceKey)
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: persistenceKey) else { return }
        guard let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            // Never let an undecodable save be silently destroyed: the 10s autosave would
            // overwrite it with defaults, turning a recoverable schema hiccup into permanent
            // loss of all progress. Park the blob under a backup key so a fixed build (or
            // support) can restore it.
            UserDefaults.standard.set(data, forKey: persistenceKey + ".unreadable-backup")
            return
        }
        game = snap.game
        // Earlier versions stored Otter and Fox selections. Sitwell is now intentionally
        // turtle-only, so those saves always migrate to the same turtle experience.
        look = OtterLook(species: .turtle)
        displayName = snap.displayName
        hasOnboarded = snap.hasOnboarded
        // Wardrobe pieces and desk things were taken out of the shop (Oct 2026): give back
        // what they cost.
        let refund = Set(snap.ownedIDs ?? []).reduce(0) { $0 + (Self.retiredPrices[$1] ?? 0) }
        if refund > 0 { game.credits += refund }
        var restoredSettings = snap.settings
        // Migrate the previous shipped defaults to the new centered 5-second defaults.
        // Deliberate user choices are preserved.
        if restoredSettings.sustainedSeconds == 20 && restoredSettings.cooldownSeconds == 30 {
            restoredSettings.sustainedSeconds = 5
            restoredSettings.cooldownSeconds = 5
        }
        settings = restoredSettings
        dailyLog = snap.dailyLog ?? [:]

        if refund > 0 { save() }   // the refunded pieces are gone from the save: once only
    }
}
