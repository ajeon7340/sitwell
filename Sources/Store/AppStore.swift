import Foundation
import Combine
import CoreMotion
import SwiftUI
import UIKit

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
    @Published private(set) var look = OtterLook()
    private var preferredLook = OtterLook()
    /// What friends call you. Set in onboarding.
    @Published var displayName = ""
    /// False until onboarding is done — RootView shows it until then.
    @Published var hasOnboarded = false
    @Published var settings = PostureSettings()
    /// Per-day posture totals for the calendar, keyed "yyyy-MM-dd".
    @Published var dailyLog: [String: DayRecord] = [:]
    // MARK: Social (kept locally while the Friends experience is paused)
    let social = SocialStore()
    let premium = PremiumStore()
    /// Optional ambient soundscape engine that enables background AirPods tracking.
    let focusSound = FocusSoundEngine()

    /// Which tab is showing (0 Today, 1 Calendar, 2 Analytics, 3 Settings).
    /// Dev affordance: launch on a tab
    /// via `SIMCTL_CHILD_SC_TAB=n xcrun simctl launch …`.
    @Published var selectedTab = 0

    /// Whether the system allows our notifications: true / false (denied) / nil (not asked
    /// yet, or not checked).
    /// Distinct from `settings.notificationsEnabled`: the user can deny the OS prompt and
    /// the in-app toggle would otherwise lie about nudges working.
    @Published var notificationsAuthorized: Bool?
    /// The person skipped notifications in onboarding: never prompt on our own
    /// after that (Today keeps a card to turn them on).
    var notificationsDeclined: Bool {
        get { UserDefaults.standard.bool(forKey: "sitwell.notifications.declined") }
        set { UserDefaults.standard.set(newValue, forKey: "sitwell.notifications.declined") }
    }

    /// Whether the app is currently outside the foreground.
    private var inBackground = false
    /// True from `.inactive` until active again: the sensor must be fully on by then.
    private var leavingForeground = false
    /// After coming back from a gap the old status is out of date until a sample arrives.
    @Published private(set) var awaitingFreshSample = false
    /// Today's one-off explanation after tracking stopped for lack of Focus Sound.
    @Published var showBackgroundHint = false
    private var leftWithoutBackgroundTracking: Date?
    /// Set while a session is open but nothing is measured: the app is off screen and no
    /// Focus Sound is playing. What is shown as paused is never counted.
    private(set) var awaySince: Date?
    // Route changes and Core Motion timeouts can precede a new sample by several seconds.
    private var missingSince: Date?
    /// Replaced in tests.
    var clock: () -> Date = Date.init

    /// The one rule for the display and the counting alike.
    private var canMeasure: Bool { !inBackground || isBackgroundTrackingActive }

    private func syncMeasuring() {
        if isTrackingSession && !canMeasure {
            guard awaySince == nil else { return }
            missingSince = nil
            awaySince = clock()
            TrackingLog.note("measuring paused \(soundState)")
            awaitingFreshSample = false
            finishAnalyticsRun()
            engine.pauseTracking()
            clearSlouchCoachingState()
            slouchRunSeconds = 0
            goodStreakSeconds = 0
            social.profileChanged()
        } else if let since = awaySince {
            awaySince = nil
            TrackingLog.note("measuring resumed after \(Int(clock().timeIntervalSince(since)))s \(soundState)")
            guard isTrackingSession else { return }
            awaitingFreshSample = true
            // Give the sensor the usual few seconds before reading silence as "removed".
            lastMotionSampleUptime = ProcessInfo.processInfo.systemUptime
            engine.pauseTracking()
            social.profileChanged()
        }
    }

    /// Get Focus Sound going before deciding that leaving means pausing. Never takes the
    /// audio back from a call or another app that interrupted it.
    private func startWantedSound() {
        guard isTrackingSession, settings.focusSoundEnabled, !focusSound.isInterrupted else { return }
        focusSound.resumeIfNeeded()
    }

    /// How long without a sample before the feed counts as gone.
    static func silenceLimit(inBackground: Bool) -> TimeInterval { inBackground ? 10 : 3 }

    /// At most three times ever, at least three days apart.
    static func shouldShowBackgroundHint(lastShown: Date?, timesShown: Int, now: Date) -> Bool {
        guard timesShown < 3 else { return false }
        return lastShown.map { now.timeIntervalSince($0) >= 3 * 86_400 } ?? true
    }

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
    @Published private(set) var motionAccessDeferred = false
    @Published private(set) var isBaselineCalibrated = false
    @Published private(set) var calibrationGeneration = 0
    @Published var shouldOpenInitialCalibration = false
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
    @Published private var avatarPostureFrame = 0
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
    /// Shown on Today and in onboarding when Focus Sound is off.
    static let openAppNotice = "Turn on Focus Sound to track in the background."
    // Each notice fits one line on the smallest iPhone, so Today doesn't move when it changes.
    static let backgroundActiveNotice = "Tracking continues when your screen locks."
    static let soundInterruptedNotice = "Focus Sound paused. Resumes after other audio."
    static let soundReadyNotice = "Start tracking to measure in the background."

    /// True when Focus Sound is actively playing during a tracking session so iOS keeps
    /// AirPods posture sensing alive in the background and when the screen locks.
    var isBackgroundTrackingActive: Bool {
        isTrackingSession && settings.focusSoundEnabled && focusSound.isPlaying
    }

    /// Honest status line reflecting whether background audio tracking is active.
    var trackingModeNotice: String {
        if settings.focusSoundEnabled {
            if isBackgroundTrackingActive {
                return Self.backgroundActiveNotice
            }
            if focusSound.isInterrupted {
                return Self.soundInterruptedNotice
            }
            return Self.soundReadyNotice
        }
        return Self.openAppNotice
    }

    /// Keep the screen awake only while a foreground-only session is measuring.
    /// When Focus Sound keeps tracking alive in the background, allow normal auto-lock.
    private func updateIdleTimer() {
        let keepAwake = isTrackingSession && !inBackground && !isBackgroundTrackingActive
        if UIApplication.shared.isIdleTimerDisabled != keepAwake {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    @Published var isTrackingSession = false {
        didSet {
            guard isTrackingSession != oldValue else { return }
            TrackingLog.note("session \(isTrackingSession ? "start" : "end") disconnect=\(endingSessionFromDisconnect)")
            syncFocusSound()
            postureStateChanged()
            if isTrackingSession {
                beginWakeTransitionIfNeeded()
                // A brief loss now keeps the session open. Reusing a card after a
                // confirmed end must not carry the previous summary into a new trace.
                sessionGoodSeconds = 0
                postureLiveActivity.start(
                    species: look.species,
                    initialPosture: currentLiveActivityPosture,
                    goodMinutes: Int(sessionGoodSeconds / 60)
                )
                beginHeadMotionSession()
                askForNotificationsIfNeeded()
                syncMeasuring()
            } else {
                missingSince = nil
                awaitingFreshSample = false
                if endingSessionFromDisconnect {
                    postureLiveActivity.beginDisconnectGrace(
                        goodMinutes: Int(sessionGoodSeconds / 60),
                        species: look.species
                    )
                } else {
                    postureLiveActivity.end()
                }
                // Drop transient slouch timing so a slouch that straddles the pause isn't
                // counted as "sustained" across the paused minutes (instant alert on resume).
                engine.pauseTracking()
                smoothedAvatarDeviation = 0
                beginSleepTransition(from: avatarPostureFrame)
                avatarPostureFrame = 0
                lastAvatarPosePublish = -Double.infinity
                resumeSensingIfPaused()   // never leave the source duty-paused while idle
                finishAnalyticsRun()
                finishHeadMotionSession()
                save()
                clearSlouchCoachingState()
                syncMeasuring()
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
    /// Distinguishes an unexpected AirPods/motion dropout (eligible for Live Activity
    /// disconnect grace) from an explicit pause/stop.
    private var endingSessionFromDisconnect = false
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
        applyPreferredCompanion()
        engine.update(settings: settings)   // sync engine to whatever load() restored
        social.nudgeCooldown = settings.nudgeCooldownMinutes * 60
        postureLiveActivity.endStale()

        // Tells Lock Screen time from Home Screen time in the diagnostic log (passcode phones).
        for (name, event) in [(UIApplication.protectedDataWillBecomeUnavailableNotification, "device locked"),
                              (UIApplication.protectedDataDidBecomeAvailableNotification, "device unlocked")] {
            NotificationCenter.default.publisher(for: name)
                .sink { _ in TrackingLog.note(event) }
                .store(in: &premiumCancellables)
        }

        // A person can unlock Premium after their AirPods session has already begun.
        // Start the compact trace at that moment rather than making them pause/reconnect
        // or leaving Analytics to incorrectly suggest that tracking is off.
        premium.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.applyPreferredCompanion()
                    if self.isTrackingSession && self.premium.isPremiumActive {
                        self.beginHeadMotionSession()
                    }
                }
            }
            .store(in: &premiumCancellables)

        focusSound.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.logSoundState()
                    self.updateIdleTimer()
                    // Sound that stops off screen means measuring stops too, and back.
                    if self.inBackground {
                        self.syncMeasuring()
                        self.updatePostureLiveActivity()
                    }
                }
            }
            .store(in: &premiumCancellables)

        focusSound.onOutputRouteDropped = { [weak self] in
            self?.updateIdleTimer()
        }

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
            if let goal = ProcessInfo.processInfo.environment["SC_GOAL"].flatMap(Double.init) {
                settings.dailyUprightGoalMinutes = DayRecord.clampedGoal(goal)
            }
            if ProcessInfo.processInfo.environment["SC_FOCUS_SOUND"] == "1" {
                settings.focusSoundEnabled = true
            }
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
        return avatarPostureFrame == 0
            ? .upright
            : .slouch(Double(avatarPostureFrame) / Double(OtterSprite.postureFrames - 1))
    }

    /// Walking is reserved for an explicit future room interaction.  A disconnected
    /// companion always rests, so its state communicates that tracking is paused.
    var companionIsWalking: Bool { false }

    /// What you're doing right now, for your own screens.
    var localStatus: LiveStatus {
        guard isTrackingSession, awaySince == nil, !awaitingFreshSample else { return .away }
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
        if previous != nil && status != .unavailable {
            updatePostureLiveActivity()
        }
    }

    private var currentLiveActivityPosture: PostureActivityAttributes.ContentState.Posture {
        // Never leave a posture colour on screen when nothing is going to update it.
        if inBackground && !isBackgroundTrackingActive { return .backgroundOff }
        if missingSince != nil { return .paused }
        if awaitingFreshSample { return .calibrating }
        if status == .calibrating && engine.needsForegroundSetup { return .needsSetup }
        return switch status {
        case .good: .upright
        case .slouching: .slouching
        case .calibrating, .unavailable: .calibrating
        }
    }

    var liveActivityState: PostureActivityAttributes.ContentState {
        PostureActivityAttributes.ContentState(
            posture: currentLiveActivityPosture,
            goodMinutes: Int(sessionGoodSeconds / 60),
            species: look.species.rawValue
        )
    }

    private func refreshPostureLiveActivity() {
        postureLiveActivity.refresh(liveActivityState)
    }

    private func updatePostureLiveActivity(ensureRunning: Bool = false) {
        guard isTrackingSession, !awaitingFreshSample else { return }
        let state = liveActivityState
        if ensureRunning { postureLiveActivity.ensureRunning(with: state) }
        postureLiveActivity.update(state)
    }

    /// Onboarding's last step. Names the turtle and starts everything `onAppActive` held back.
    func completeOnboarding(name: String, promptInitialCalibration: Bool = false) {
        displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        game.nameActiveTurtle(displayName)
        shouldOpenInitialCalibration = promptInitialCalibration
        hasOnboarded = true
        Haptics.success()
        save()
        onAppActive()
    }

    func selectCompanion(_ species: Species) {
        guard !species.requiresPremium || premium.isPremiumActive else { return }
        preferredLook = OtterLook(species: species)
        applyPreferredCompanion()
        save()
    }

    private func applyPreferredCompanion() {
        let accessible = !preferredLook.species.requiresPremium || premium.isPremiumActive
        let nextLook = accessible ? preferredLook : OtterLook()
        guard look != nextLook else { return }
        look = nextLook
        OtterSprite.warmActionFrames(for: nextLook.avatar, action: .wake)
        social.profileChanged()
        updatePostureLiveActivity(ensureRunning: true)
    }

    func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        displayName = trimmed
        game.nameActiveTurtle(trimmed)
        save()
        social.profileChanged()
    }

    /// A companion nickname is separate from the social profile.
    func renameCompanion(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        game.nameActiveTurtle(trimmed)
        save()
    }

    /// Continuous slouching this stretch, for the friends' heads-up.
    private var slouchRunSeconds: TimeInterval = 0
    private var profileRefreshCounter = 0

    // MARK: Diagnostics

    private var loggedSoundState = ""
    private var samplesSinceReport = 0
    private var ticksSinceReport = 0

    private var soundState: String {
        "sound=\(settings.focusSoundEnabled ? "on" : "off") playing=\(focusSound.isPlaying) "
            + "interrupted=\(focusSound.isInterrupted)"
    }

    private func logSoundState() {
        let state = soundState + (focusSound.lastError.map { " error=\($0)" } ?? "")
        guard state != loggedSoundState else { return }
        loggedSoundState = state
        TrackingLog.note("audio \(state)")
    }

    /// Off screen, a line every ten seconds: are samples arriving, is time being counted.
    private func reportBackgroundProgress() {
        guard inBackground, isTrackingSession else { ticksSinceReport = 0; samplesSinceReport = 0; return }
        ticksSinceReport += 1
        guard ticksSinceReport >= 10 else { return }
        let today = dailyLog[DayKey.key(for: Date())]
        let sampleAge = lastMotionSampleUptime > 0
            ? Int(ProcessInfo.processInfo.systemUptime - lastMotionSampleUptime) : -1
        TrackingLog.note("progress samples=\(samplesSinceReport) lastSample=\(sampleAge)s status=\(status) "
            + "sessionGood=\(Int(sessionGoodSeconds)) today=\(Int(today?.good ?? 0))/\(Int(today?.bad ?? 0)) \(soundState)")
        ticksSinceReport = 0
        samplesSinceReport = 0
    }

    // MARK: Lifecycle

    private var isRunning = false

    func onAppActive() {
        let returning = inBackground
        inBackground = false
        leavingForeground = false
        postureLiveActivity.enterForeground()
        engine.isInBackground = false
        activeSource.setBackground(false)
        if returning {
            TrackingLog.note("foreground")
            let silentFor = ProcessInfo.processInfo.systemUptime - lastMotionSampleUptime
            // `systemUptime` stands still while the phone sleeps, so also trust the
            // fact that nothing could have been measured.
            awaitingFreshSample = isTrackingSession && (awaitingFreshSample || silentFor > 3 || leftWithoutBackgroundTracking != nil)
            if awaitingFreshSample {
                lastMotionSampleUptime = ProcessInfo.processInfo.systemUptime
                if missingSince != nil { missingSince = clock() }
            }
            offerBackgroundHint(now: clock())
        }
        syncMeasuring()
        updateIdleTimer()
        NotificationManager.shared.cancelBackgroundLimitNotice()
        // The onboarding cards handle permission requests before tracking begins.
        guard hasOnboarded else { return }

        // Refresh existing notification access without triggering a prompt.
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
            // Starting Core Motion can prompt immediately. Respect "set up later"
            // across launches until the person opts in from Today or Settings.
            motionAccessDeferred = !usingSimulatedSource && CMHeadphoneMotionManager.authorizationStatus() == .notDetermined
            if !motionAccessDeferred { activeSource.start() }
            startHeartbeat()
        }
        if motionAvailable && !isTrackingSession {
            isTrackingSession = true
        }
        if isTrackingSession && settings.focusSoundEnabled {
            focusSound.resumeOnForeground()
            updateIdleTimer()
        }
        postureLiveActivity.tickDisconnectGrace()
        updatePostureLiveActivity(ensureRunning: true)
    }

    func requestDeferredMotionAccess() {
        guard motionAccessDeferred else { return }
        motionAccessDeferred = false
        activeSource.start()
    }

    func onAppInactive() {
        // Restart a duty-paused sensor while the app can still start things.
        leavingForeground = true
        TrackingLog.note("inactive")
        resumeSensingIfPaused()
        startWantedSound()
        // `.inactive` also comes on the way back from the background.
        if isTrackingSession && !inBackground && isBackgroundTrackingActive {
            postureLiveActivity.leaveForeground(liveActivityState)
        }
    }

    private func offerBackgroundHint(now: Date = Date()) {
        guard let left = leftWithoutBackgroundTracking else { return }
        leftWithoutBackgroundTracking = nil
        // A glance at a notification isn't worth a card.
        guard !settings.focusSoundEnabled, !settings.focusSoundManuallyDisabled, now.timeIntervalSince(left) >= 20 else { return }
        let defaults = UserDefaults.standard
        let times = defaults.integer(forKey: "sitwell.backgroundHint.count")
        guard Self.shouldShowBackgroundHint(
            lastShown: defaults.object(forKey: "sitwell.backgroundHint.last") as? Date,
            timesShown: times, now: now) else { return }
        defaults.set(times + 1, forKey: "sitwell.backgroundHint.count")
        defaults.set(now, forKey: "sitwell.backgroundHint.last")
        showBackgroundHint = true
    }

    func onAppBackground() {
        inBackground = true
        updateIdleTimer()
        // Never enter the background while the energy-saving duty cycle has deliberately
        // stopped Core Motion. A paused source freezes availability by design, so AirPods
        // removed during that pause could otherwise leave a stale session running.
        resumeSensingIfPaused()
        engine.isInBackground = true
        activeSource.setBackground(true)
        startWantedSound()
        TrackingLog.note("background tracking=\(isTrackingSession) \(soundState)")
        guard isTrackingSession else {
            save()
            return
        }
        leftWithoutBackgroundTracking = isBackgroundTrackingActive ? nil : clock()
        syncMeasuring()
        // Now, not on the next tick: iOS may suspend the app before there is one.
        refreshPostureLiveActivity()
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
        motionAccessDeferred = false
        engine.recalibrate()
        isBaselineCalibrated = false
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

    func handleAvailability(_ available: Bool) {
        let wasAvailable = motionAvailable
        if available != wasAvailable { TrackingLog.note("motion available=\(available)") }
        if inBackground { syncMeasuring() }
        if isTrackingSession, awaySince == nil {
            if !available {
                if missingSince == nil {
                    missingSince = clock()
                    awaitingFreshSample = true
                    engine.pauseTracking()
                    finishAnalyticsRun()
                    refreshPostureLiveActivity()
                }
                return
            }
            if missingSince != nil {
                motionAvailable = true
                return // only a real sample resumes counting
            }
        }
        motionAvailable = available

        // Paused off screen: nothing to end or announce. The return sorts it out.
        if awaySince != nil {
            if !available { unavailableSince = clock() }
            return
        }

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
                isBaselineCalibrated = false
                status = .calibrating
            } else {
                isBaselineCalibrated = engine.isCalibrated
            }
            unavailableSince = nil
            // Time-guarded so quick reconnect flaps (case open/close, brief BT drops)
            // don't spam session notices.
            if settings.sessionNotices && (!inBackground || settings.focusSoundEnabled) {
                let now = Date()
                if lastSessionStartNotice.map({ now.timeIntervalSince($0) > 120 }) ?? true {
                    lastSessionStartNotice = now
                    NotificationManager.shared.fireSessionStarted()
                }
            }
        } else if !available {
            finishDisconnect()
        }
    }

    private func finishDisconnect() {
        motionAvailable = false
        status = .unavailable
        unavailableSince = Date()   // for the quick-re-wear baseline decision above
        _ = engine.handleUnavailable()
        let wasTracking = isTrackingSession
        endingSessionFromDisconnect = true
        isTrackingSession = false
        endingSessionFromDisconnect = false
        NotificationManager.shared.cancelBackgroundLimitNotice()
        if wasTracking && settings.sessionNotices {
            NotificationManager.shared.fireSessionEnded(goodMinutes: Int(sessionGoodSeconds / 60))
        }
    }

    private func beginSleepTransition(from postureFrame: Int) {
        guard connectionSleepStart == nil else { return }
        dozing = true
        // Decode the shared wake/sleep sequence before its first changing frame.
        OtterSprite.warmActionFrames(for: look.avatar, action: .wake)
        let now = Date()
        let wakeFrame = connectionWakeStart.map { OtterAction.wake.frameIndex(at: now.timeIntervalSince($0)) }
            ?? OtterAction.wakeFrame(forPostureFrame: postureFrame)
        connectionWakeStart = nil
        let sleepElapsed = Double(OtterAction.sleep.frames - 1 - wakeFrame) * OtterAction.sleep.frameDuration
        let sleepStart = now.addingTimeInterval(-sleepElapsed)
        connectionSleepStart = sleepStart
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(OtterAction.sleep.duration - sleepElapsed))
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
        let startingFrame = interruptedSleepStart.map { OtterAction.sleep.frameIndex(at: now.timeIntervalSince($0)) } ?? 0
        if startingFrame >= OtterAction.wake.frames {
            avatarPostureFrame = OtterSprite.postureFrame(afterWakeFrame: startingFrame)
            return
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

    func handleSample(_ sample: MotionSample) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        // First sample after the app was suspended (or the feed stalled): nothing was
        // measured in between, so a slouch seen before the gap can't count as held
        // through it — otherwise this sample could fire an instant reminder.
        if lastMotionSampleUptime > 0,
           nowUptime - lastMotionSampleUptime > Self.silenceLimit(inBackground: inBackground) {
            TrackingLog.note("sample gap \(Int(nowUptime - lastMotionSampleUptime))s")
            engine.pauseTracking()
        }
        lastMotionSampleUptime = nowUptime
        samplesSinceReport += 1
        // Shown as paused, so not measured.
        guard awaySince == nil else { return }
        let resuming = awaitingFreshSample
        if resuming {
            missingSince = nil
            motionAvailable = true
            awaitingFreshSample = false
        }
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
        let wasCalibrated = engine.isCalibrated
        let tick = engine.ingest(sample)
        if isBaselineCalibrated != engine.isCalibrated {
            isBaselineCalibrated = engine.isCalibrated
        }
        if !wasCalibrated && engine.isCalibrated {
            calibrationGeneration += 1
            TrackingLog.note("baseline \(Int(engine.baseline ?? 0)) background=\(inBackground) keptPrevious=\(engine.keptPreviousBaseline)")
        }
        recordHeadMotionSample(sample, tick: tick)
        if previousStatus != .slouching, tick.status == .slouching {
            clearSlouchCoachingState()
        } else if previousStatus == .slouching, tick.status == .good {
            recordSlouchRecovery(at: sample.timestamp)
        } else if previousStatus == .slouching, tick.status != .slouching {
            clearSlouchCoachingState()
        }
        if status != tick.status {
            TrackingLog.note("status \(tick.status) deviation=\(Int(tick.forwardDeviation))")
            status = tick.status
        }
        if resuming { updatePostureLiveActivity(ensureRunning: true) }
        if slouchSide != tick.side { slouchSide = tick.side }
        publishRounded(tick.forwardDeviation, into: \.forwardDeviation)
        // The engine reports the dominant angle for nudges. Only forward tilt
        // belongs in the companion's forward-bending animation.
        let lateral = tick.side == .left || tick.side == .right
        publishAvatarDeviation(lateral ? 0 : tick.forwardDeviation, timestamp: sample.timestamp)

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

    /// Quantize the motion into a single displayed frame. The slouch reminder
    /// influences the target before filtering, so crossing the alert threshold
    /// never jumps directly to the reminder drawing.
    private func publishAvatarDeviation(_ value: Double, timestamp: TimeInterval) {
        let target = max(0, value)
        smoothedAvatarDeviation += (target - smoothedAvatarDeviation) * 0.25
        // The wake sequence ends on neutral. Start responding from that exact
        // frame once wake finishes, even if the user moved during the gesture.
        guard connectionWakeStart == nil, timestamp - lastAvatarPosePublish >= 1.0 / 45.0 else { return }
        lastAvatarPosePublish = timestamp

        let progress = min(1, max(0, smoothedAvatarDeviation / 16))
        let position = progress * Double(OtterSprite.postureFrames - 1)
        let delta = position - Double(avatarPostureFrame)
        // A small dead band keeps sensor noise from alternately drawing two poses.
        guard abs(delta) >= 0.7 else { return }
        let steps = abs(delta) > 10 ? 2 : 1
        avatarPostureFrame += delta > 0 ? steps : -steps
    }

    /// A sustained slouch delivers a gentle audio chime when Focus Sound is active,
    /// plus a real system notification (shown in foreground via NotificationManager's
    /// willPresent delegate and on Lock Screen / Apple Watch in the background).
    @discardableResult
    private func fireSlouchAlert(side: SlouchSide) -> Bool {
        var delivered = false
        if isBackgroundTrackingActive && settings.focusSoundPostureChime {
            if focusSound.playPostureChime() {
                delivered = true
            }
        }
        if settings.alertBanner, settings.notificationsEnabled {
            if settings.alertHaptics && UIApplication.shared.applicationState == .active {
                Haptics.gentleNudge()
            }
            NotificationManager.shared.fireSlouchNudge(withSound: settings.alertSound, side: side)
            delivered = true
        }
        return delivered
    }

    private func syncFocusSound() {
        if isTrackingSession && settings.focusSoundEnabled {
            if focusSound.isPlaying || focusSound.isInterrupted {
                focusSound.update(kind: settings.focusSoundKind,
                                  volume: settings.focusSoundVolume,
                                  mixWithOthers: settings.focusSoundMixWithOthers)
            } else {
                focusSound.start(kind: settings.focusSoundKind,
                                 volume: settings.focusSoundVolume,
                                 mixWithOthers: settings.focusSoundMixWithOthers)
            }
        } else {
            focusSound.stop()
        }
        updateIdleTimer()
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
        let cleaned = Self.closingAbandonedSessions(dailyLog)
        if cleaned.changed { dailyLog = cleaned.log }
        let startedAt = clock()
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
        let elapsed = max(0, clock().timeIntervalSince(active.startedAt))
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
        record.headMotionSessions[index].finish(at: clock())
        if !record.headMotionSessions[index].qualifiesForSavedSession {
            // A route callback can open and close before Core Motion has sent any reading,
            // and a short posture check has no useful trend. Neither becomes a session.
            record.headMotionSessions.remove(at: index)
        }
        dailyLog[active.dayKey] = record
        activeHeadMotionSession = nil
    }

    // MARK: Calibration controls

    /// Whether a live motion stream is actively being read into the posture engine.
    var canCaptureBaseline: Bool { motionAvailable && isTrackingSession }

    /// Starts a guided baseline capture only when tracking is active and AirPods are streaming.
    @discardableResult
    func startBaselineRecalibration() -> Bool {
        guard canCaptureBaseline else { return false }
        recalibrate()
        return true
    }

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
        avatarPostureFrame = 0
        lastAvatarPosePublish = -Double.infinity
        engine.recalibrate()
        isBaselineCalibrated = false
        if isTrackingSession && motionAvailable {
            status = .calibrating
        }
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

    /// Uptime of the previous heartbeat. A long gap means iOS suspended the app (there is
    /// no background mode), not that the AirPods went silent.
    private var lastHeartbeatUptime: TimeInterval = 0

    func tickGame(dt: TimeInterval) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        let resumedFromSuspension = lastHeartbeatUptime > 0 && nowUptime - lastHeartbeatUptime > 3.0
        if resumedFromSuspension { TrackingLog.note("heartbeat gap \(Int(nowUptime - lastHeartbeatUptime))s") }
        lastHeartbeatUptime = nowUptime
        if resumedFromSuspension && isTrackingSession && lastMotionSampleUptime > 0 {
            // The app just woke up. Give Core Motion the same few seconds to deliver again
            // instead of reading the suspended time as "AirPods removed" — that used to end
            // the session (with a "Posture session ended" banner) and restart it every time
            // the person came back to the app. A real removal still goes through the grace window.
            lastMotionSampleUptime = nowUptime
            // Nothing was measured while suspended, so a slouch can't have been "held".
            engine.pauseTracking()
        }
        if inBackground { syncMeasuring() }
        if let missingSince {
            if resumedFromSuspension {
                self.missingSince = clock()
            } else if clock().timeIntervalSince(missingSince) >= 10 {
                finishDisconnect()
            }
            return
        }
        // A second, coordinator-level watchdog protects against a missed Core Motion
        // disconnect callback. It is disabled only during our intentional foreground
        // duty-cycle pause and for the debug simulator.
        if isTrackingSession, awaySince == nil, !usingSimulatedSource, !sensingPaused,
           lastMotionSampleUptime > 0,
           ProcessInfo.processInfo.systemUptime - lastMotionSampleUptime > Self.silenceLimit(inBackground: inBackground) {
            handleAvailability(false)
            return
        }
        if awaySince != nil {
            updatePostureLiveActivity()   // resends "paused" if it didn't take
        } else if isTrackingSession {
            switch awaitingFreshSample ? .unavailable : status {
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
            updatePostureLiveActivity(ensureRunning: true)
        } else {
            finishAnalyticsRun()
            postureLiveActivity.tickDisconnectGrace()
        }

        updateDutyCycle(dt: dt)
        reportBackgroundProgress()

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

        guard !awaitingFreshSample, status == .good, !inBackground, !leavingForeground else {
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
        let now = Date()
        let key = DayKey.key(for: now)
        var rec = dailyLog[key] ?? DayRecord()
        rec.uprightGoalMinutes = settings.dailyUprightGoalMinutes
        let wasMet = rec.metDailyGoal
        rec.good += good
        rec.bad += bad
        dailyLog[key] = rec
        if !wasMet, rec.metDailyGoal { dailyGoalReached() }

    }

    // MARK: App Store review

    /// Set once, the first time someone reaches the daily upright goal — a good moment to
    /// ask. RootView turns it into the system review prompt (iOS decides whether to show it).
    @Published var shouldRequestReview = false
    private static let reviewRequestedKey = "sitwell.review.requested"

    private func dailyGoalReached() {
        guard !UserDefaults.standard.bool(forKey: Self.reviewRequestedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.reviewRequestedKey)
        shouldRequestReview = true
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
                                          uprightGoalMinutes: settings.dailyUprightGoalMinutes)
            case 1:
                dailyLog[key] = DayRecord(good: 300, bad: 1200,
                                          goodStreaks: [180, 240],
                                          slouchStreaks: [120, 90, 60], nudgeCount: 3,
                                          nudgeRecoverySeconds: [52, 88], selfCorrections: 0,
                                          uprightGoalMinutes: settings.dailyUprightGoalMinutes)
            default:
                dailyLog[key] = DayRecord(good: 2520, bad: 780,
                                          goodStreaks: [300, 180],
                                          slouchStreaks: [180, 240], nudgeCount: 2,
                                          nudgeRecoverySeconds: [35], selfCorrections: 1,
                                          uprightGoalMinutes: settings.dailyUprightGoalMinutes)
            }
        }
        save()
    }
    #endif

    /// A day's totals. Today always carries the current goal, even before anything was
    /// tracked; other days keep the goal saved with them.
    func record(for date: Date) -> DayRecord? {
        var record = dailyLog[DayKey.key(for: date)]
        if DayKey.key(for: date) == DayKey.key(for: Date()) {
            record?.uprightGoalMinutes = settings.dailyUprightGoalMinutes
        }
        return record
    }

    var todayRecord: DayRecord {
        record(for: Date()) ?? DayRecord(uprightGoalMinutes: settings.dailyUprightGoalMinutes)
    }

    var todayGoodSeconds: TimeInterval {
        dailyLog[DayKey.key(for: Date())]?.good ?? 0
    }

    func updateSettings(_ newValue: PostureSettings) {
        var normalized = newValue
        normalized.focusSoundVolume = PostureSettings.clampedFocusSoundVolume(normalized.focusSoundVolume)
        normalized.dailyUprightGoalMinutes = DayRecord.clampedGoal(normalized.dailyUprightGoalMinutes)
        // A new goal applies from today. Earlier days keep the goal saved with them.
        let todayKey = DayKey.key(for: Date())
        if normalized.dailyUprightGoalMinutes != settings.dailyUprightGoalMinutes, var today = dailyLog[todayKey] {
            today.uprightGoalMinutes = normalized.dailyUprightGoalMinutes
            dailyLog[todayKey] = today
        }
        if normalized.focusSoundEnabled != settings.focusSoundEnabled {
            normalized.focusSoundManuallyDisabled = !normalized.focusSoundEnabled
            showBackgroundHint = false
            leftWithoutBackgroundTracking = nil
        }
        settings = normalized
        engine.update(settings: normalized)
        social.nudgeCooldown = normalized.nudgeCooldownMinutes * 60
        syncFocusSound()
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
        var defaultsVersion: Int?
    }

    /// The save lives in a file, not UserDefaults. With Premium session traces the history
    /// grows by hundreds of KB a day, and the old path JSON-encoded all of it and pushed it
    /// through UserDefaults on the main thread every 10 seconds (a growing hitch and
    /// battery cost). Value types are copied here on main; encoding and the atomic write
    /// happen on a serial queue, so writes stay in order.
    nonisolated private static let saveURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sitwell-state-v1.json")
    }()
    nonisolated static let saveQueue = DispatchQueue(label: "sitwell.save", qos: .utility)

    func save() {
        let snap = Snapshot(game: game, look: preferredLook,
                            displayName: displayName, hasOnboarded: hasOnboarded,
                            ownedIDs: nil, settings: settings, dailyLog: dailyLog,
                            defaultsVersion: PostureSettings.currentDefaultsVersion)
        let legacyKey = persistenceKey
        Self.saveQueue.async {
            guard let data = try? JSONEncoder().encode(snap) else { return }
            do {
                try data.write(to: Self.saveURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                // Once the file holds the state, drop the old UserDefaults copy.
                if UserDefaults.standard.object(forKey: legacyKey) != nil {
                    UserDefaults.standard.removeObject(forKey: legacyKey)
                }
            } catch {
                // Disk full or similar: fall back to the old store so nothing is lost.
                UserDefaults.standard.set(data, forKey: legacyKey)
            }
        }
    }

    private func load() {
        // Prefer the newer of the two stores: the file, unless a failed file write left
        // a fresher copy in UserDefaults (or this is the first launch after the move).
        let fileData = try? Data(contentsOf: Self.saveURL)
        let legacyData = UserDefaults.standard.data(forKey: persistenceKey)
        guard let data = legacyData ?? fileData else { return }
        guard let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            // Never let an undecodable save be silently destroyed: the 10s autosave would
            // overwrite it with defaults, turning a recoverable schema hiccup into permanent
            // loss of all progress. Park the blob under a backup key so a fixed build (or
            // support) can restore it.
            UserDefaults.standard.set(data, forKey: persistenceKey + ".unreadable-backup")
            return
        }
        game = snap.game
        preferredLook = snap.look ?? OtterLook()
        displayName = snap.displayName
        hasOnboarded = snap.hasOnboarded
        // Wardrobe pieces and desk things were taken out of the shop (Oct 2026): give back
        // what they cost.
        let refund = Set(snap.ownedIDs ?? []).reduce(0) { $0 + (Self.retiredPrices[$1] ?? 0) }
        if refund > 0 { game.credits += refund }
        var restoredSettings = PostureSettings.migratingDefaults(snap.settings, from: snap.defaultsVersion)
        // These two never had a switch in the app; keep them on so none can be stuck off.
        restoredSettings.notificationsEnabled = true
        restoredSettings.alertSound = true
        settings = restoredSettings
        let cleaned = Self.closingAbandonedSessions(snap.dailyLog ?? [:])
        dailyLog = Self.compactingPastTraces(cleaned.log)

        // Persist one-time cleanup, refund and default changes.
        if refund > 0 || cleaned.changed
            || (snap.defaultsVersion ?? 0) < PostureSettings.currentDefaultsVersion { save() }
    }

    /// If the app was force-quit or terminated while tracking, the saved trace still has
    /// `endedAt == nil` and would otherwise remain "Tracking live" forever in Analytics
    /// and Recent Sessions. Close any unended traces at their last recorded sample and
    /// drop sub-minute or empty remnants using the same persistence rule as normal endings.
    nonisolated static func closingAbandonedSessions(
        _ log: [String: DayRecord]
    ) -> (log: [String: DayRecord], changed: Bool) {
        var result = log
        var changed = false
        for (key, record) in log {
            guard record.headMotionSessions.contains(where: { $0.endedAt == nil }) else { continue }
            changed = true
            var updated = record
            updated.headMotionSessions = record.headMotionSessions.compactMap { session in
                guard session.endedAt == nil else { return session }
                var closed = session
                let lastElapsed = max(0, session.points.last?.elapsed ?? 0)
                closed.finish(at: session.startedAt.addingTimeInterval(lastElapsed))
                return closed.qualifiesForSavedSession ? closed : nil
            }
            result[key] = updated
        }
        return (result, changed)
    }

    /// Sessions from earlier days are only ever drawn as a phone-width chart, so they don't
    /// need the live two-second resolution (up to 1,800 points each). Thinning them once a
    /// day is over keeps months of Premium history small without losing any session.
    nonisolated static func compactingPastTraces(_ log: [String: DayRecord], today: Date = Date()) -> [String: DayRecord] {
        let todayKey = DayKey.key(for: today)
        var result = log
        for (key, record) in log where key != todayKey {
            guard record.headMotionSessions.contains(where: { $0.points.count > HeadMotionSession.archivedPointLimit }) else { continue }
            var compacted = record
            compacted.headMotionSessions = record.headMotionSessions.map { $0.archived() }
            result[key] = compacted
        }
        return result
    }
}
