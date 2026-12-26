import Foundation

/// Posture classification at a moment in time.
enum PostureStatus: Equatable {
    case calibrating          // gathering a stable window for the baseline
    case good                 // within threshold of baseline
    case slouching            // beyond threshold, but not yet sustained long enough to alert
    case unavailable          // no motion source (AirPods removed / not worn)
}

/// Which way the head is slouching, so the UI/notification can name it.
enum SlouchSide: Equatable {
    case none, forward, left, right
}

/// What the engine wants the UI/coordinator to do after a tick.
struct PostureTick: Equatable {
    let status: PostureStatus
    /// Dominant deviation from baseline, in degrees (forward tilt or lateral lean magnitude).
    let forwardDeviation: Double
    /// Signed sideways deviation from the calibrated upright posture. Negative is left,
    /// positive is right. Kept separately so the session chart can show the real path,
    /// not merely the dominant slouch direction.
    let lateralDeviation: Double
    /// Direction of the current slouch (`.none` when posture is good).
    let side: SlouchSide
    /// True on the single tick where a sustained-slouch alert should fire.
    let shouldAlert: Bool

    /// `lateralDeviation` was added for the session chart. Keep the established test and
    /// call-site shape intact while old callers naturally describe a forward-only tick.
    init(status: PostureStatus, forwardDeviation: Double, lateralDeviation: Double = 0,
         side: SlouchSide, shouldAlert: Bool) {
        self.status = status
        self.forwardDeviation = forwardDeviation
        self.lateralDeviation = lateralDeviation
        self.side = side
        self.shouldAlert = shouldAlert
    }
}

/// Pure-ish posture state machine. Feed it samples + settings; it decides good vs.
/// slouching, owns the baseline (calibration + slow drift), and enforces the
/// threshold / sustained-duration / cooldown rules so alerts stay rare and earned.
final class PostureEngine {
    private(set) var baseline: Double?        // calibrated upright tilt (degrees)
    private(set) var baselineRoll: Double = 0 // calibrated upright lateral roll (degrees)
    private(set) var isCalibrated = false

    private var settings: PostureSettings

    /// Set while the app is off screen. An automatic baseline taken then is often a slumped
    /// one (the person is busy with something else), and every later slouch would be
    /// measured from it and read as upright.
    var isInBackground = false
    /// The baseline before the last `recalibrate()`, kept to judge a background capture.
    private var reference: (tilt: Double, roll: Double)?
    /// True while calibration is waiting for the app to be opened.
    private(set) var needsForegroundSetup = false
    /// True once a background capture was rejected in favour of the previous baseline.
    private(set) var keptPreviousBaseline = false
    /// Latched slouch state, so hovering at the threshold doesn't flip on every sample.
    private var isSlouching = false

    /// How far back inside the threshold a slouch must come before it counts as upright.
    static func releaseMargin(threshold: Double) -> Double { min(3, threshold * 0.2) }

    // Stable-window calibration.
    // We hold a rolling buffer slightly longer than the window so we can actually tell
    // when a full window of history exists (the old code trimmed first, so the span was
    // always a hair under the window and never qualified).
    private var stableWindow: [MotionSample] = []
    private let stableWindowSeconds: TimeInterval = 1.0   // settle quickly once still
    private let stableVarianceLimit: Double = 7.0         // realistic for real head micro-motion
    private let bufferKeepSeconds: TimeInterval = 3.0
    /// Hard backstop: calibrate from the calmest data we have after this long, so the
    /// app can never get stuck "calibrating" even if the head never goes perfectly still.
    private let maxCalibrationWait: TimeInterval = 4.0
    private var calibrationStartedAt: TimeInterval?

    // Sustained-slouch tracking
    private var slouchStartedAt: TimeInterval?
    private var lastAlertAt: TimeInterval?
    /// Reminders already sent during the current unbroken slouch.
    private var alertsThisSlouch = 0

    /// Longest gap between repeat reminders while someone stays slouched.
    static let maxRepeatInterval: TimeInterval = 300

    /// Wait before the next reminder in one unbroken slouch. The first repeat uses the
    /// person's own interval; each further one doubles it (capped at 5 min, or their own
    /// interval if that is longer), so a long slouch isn't a banner every few seconds.
    /// The base resets as soon as posture is good again.
    static func repeatInterval(base: TimeInterval, alertsSoFar: Int) -> TimeInterval {
        guard alertsSoFar > 1 else { return base }
        let doubled = base * pow(2, Double(min(alertsSoFar - 1, 16)))
        return min(doubled, max(base, maxRepeatInterval))
    }

    /// Timestamp of the previous ingested sample, so drift uses the *actual* elapsed time
    /// rather than assuming a fixed sample rate (real AirPods and the simulator differ).
    private var lastSampleTimestamp: TimeInterval?

    // Drift correction: nudges the baseline *very* slowly, and ONLY toward better
    // (more upright) posture, so a slump is never gradually accepted as upright.
    private let driftPerSecondTowardUpright: Double = 0.02   // deg/sec, intentionally tiny

    /// - Parameters:
    ///   - wearSettleSeconds: samples inside this window after calibration starts are
    ///     DISCARDED. Right after AirPods go in, the head is tilted and hands are still
    ///     seating the buds — without this, that fiddling becomes the "upright" baseline
    ///     and the user's actual upright pose reads as a slouch from second one.
    ///   - postCalibrationGraceSeconds: no alerts fire within this window after an
    ///     auto-captured baseline commits (status still reports honestly; only the nudge
    ///     is held back). Belt-and-braces against a still-imperfect fresh baseline.
    ///   Both default to 0 so the deterministic engine tests keep their exact timelines.
    init(settings: PostureSettings,
         wearSettleSeconds: TimeInterval = 0,
         postCalibrationGraceSeconds: TimeInterval = 0) {
        self.settings = settings
        self.wearSettleSeconds = wearSettleSeconds
        self.postCalibrationGraceSeconds = postCalibrationGraceSeconds
    }

    private let wearSettleSeconds: TimeInterval
    private let postCalibrationGraceSeconds: TimeInterval
    /// Timestamp of the last AUTO-committed baseline (nil after explicit user accept,
    /// which needs no grace — the user just told us this pose is upright).
    private var baselineCommittedAt: TimeInterval?

    func update(settings: PostureSettings) {
        self.settings = settings
    }

    /// Drop calibration so the next stable window re-establishes the baseline.
    func recalibrate() {
        if let baseline { reference = (baseline, baselineRoll) }
        needsForegroundSetup = false
        keptPreviousBaseline = false
        isSlouching = false
        baseline = nil
        isCalibrated = false
        stableWindow.removeAll()
        calibrationStartedAt = nil
        baselineCommittedAt = nil
        slouchStartedAt = nil
        // Clear the alert clock too. Otherwise a stale `lastAlertAt` from a previous
        // baseline (or a previous motion source, whose timeline is unrelated) can make the
        // cooldown comparison go negative and silently suppress the next nudge.
        lastAlertAt = nil
        alertsThisSlouch = 0
        lastSampleTimestamp = nil
    }

    /// Force the current pose to be the baseline immediately (used by one-tap recalibrate
    /// and by "Yes, this is upright" confirmation).
    func acceptCurrentAsBaseline(_ sample: MotionSample) {
        baseline = metric(sample)
        baselineRoll = sample.rollDegrees
        isCalibrated = true
        stableWindow.removeAll()
        slouchStartedAt = nil
        lastAlertAt = nil
        lastSampleTimestamp = sample.timestamp
        alertsThisSlouch = 0
        isSlouching = false
        needsForegroundSetup = false
        baselineCommittedAt = nil   // explicit user accept → no post-calibration grace
    }

    func handleUnavailable() -> PostureTick {
        isSlouching = false
        slouchStartedAt = nil
        alertsThisSlouch = 0
        return PostureTick(status: .unavailable, forwardDeviation: 0, lateralDeviation: 0, side: .none,
                           shouldAlert: false)
    }

    /// Clear transient slouch timing without touching the baseline. Called when tracking
    /// pauses: otherwise a `slouchStartedAt` from before the pause counts the paused
    /// minutes as "sustained slouching" and fires a bogus alert on the first over-threshold
    /// sample after resume. (`lastAlertAt` is kept — the cooldown surviving a pause only
    /// makes alerts rarer, never spurious.)
    func pauseTracking() {
        slouchStartedAt = nil
        alertsThisSlouch = 0
        lastSampleTimestamp = nil
    }

    /// Feed one sample. Returns the resulting tick.
    func ingest(_ sample: MotionSample) -> PostureTick {
        guard isCalibrated, let baseline else {
            return tryCalibrate(with: sample)
        }

        // Forward/overall deviation: how far the head has tilted away from the calibrated
        // upright, measured from gravity (sign-free: tilting forward/down ALWAYS increases
        // it). On a real device this also grows when the head tips sideways.
        let deviation = metric(sample) - baseline
        // Lateral lean: signed roll relative to the upright baseline. + = right, − = left.
        let lateral = sample.rollDegrees - baselineRoll

        // Real elapsed time since the previous sample, clamped so a long gap (app resumed,
        // source switched) can't apply a giant drift step. Falls back to a typical frame.
        let dt = lastSampleTimestamp.map { max(0, min(1.0, sample.timestamp - $0)) } ?? 0.1
        lastSampleTimestamp = sample.timestamp

        let threshold = isSlouching
            ? settings.thresholdDegrees - Self.releaseMargin(threshold: settings.thresholdDegrees)
            : settings.thresholdDegrees
        let overForward = deviation > threshold
        let overLateral = abs(lateral) > threshold

        isSlouching = overForward || overLateral
        if !isSlouching {
            // Good posture. Slowly correct drift toward this (better) pose, then clear slouch.
            applyDrift(toward: metric(sample), dt: dt)
            slouchStartedAt = nil
            alertsThisSlouch = 0
            return PostureTick(status: .good, forwardDeviation: max(0, deviation), lateralDeviation: lateral, side: .none,
                               shouldAlert: false)
        }

        // Classify the dominant direction: a sideways lean wins only when it clearly exceeds
        // the forward component, otherwise we call it forward.
        let side: SlouchSide
        if overLateral && abs(lateral) >= deviation {
            side = lateral > 0 ? .right : .left
        } else {
            side = .forward
        }
        let dominant = max(deviation, abs(lateral))

        // Beyond threshold → potential slouch. Apply the three combined conditions.
        if slouchStartedAt == nil { slouchStartedAt = sample.timestamp }
        let heldFor = sample.timestamp - (slouchStartedAt ?? sample.timestamp)

        // Grace after a fresh auto-baseline: report the slouch honestly (UI/avatar react)
        // but hold the nudge — the first thing the user hears after putting AirPods in
        // must never be an accusation built on a seconds-old baseline.
        let inGrace = baselineCommittedAt
            .map { sample.timestamp - $0 < postCalibrationGraceSeconds } ?? false

        var shouldAlert = false
        if heldFor >= settings.sustainedSeconds && !inGrace {
            let wait = Self.repeatInterval(base: settings.cooldownSeconds, alertsSoFar: alertsThisSlouch)
            let cooledDown = lastAlertAt.map { sample.timestamp - $0 >= wait } ?? true
            if cooledDown {
                shouldAlert = true
                lastAlertAt = sample.timestamp
                alertsThisSlouch += 1
            }
        }

        return PostureTick(status: .slouching, forwardDeviation: dominant, lateralDeviation: lateral, side: side,
                           shouldAlert: shouldAlert)
    }

    // MARK: - Calibration

    /// The single scalar the engine reasons about: tilt of the head away from upright,
    /// derived from gravity. Calibration-relative and direction-consistent.
    private func metric(_ sample: MotionSample) -> Double { sample.absoluteTiltDegrees }

    private func tryCalibrate(with sample: MotionSample) -> PostureTick {
        // Nothing to compare a background capture with: wait until the app is open.
        needsForegroundSetup = isInBackground && reference == nil
        if needsForegroundSetup {
            stableWindow.removeAll()
            calibrationStartedAt = nil
            return PostureTick(status: .calibrating, forwardDeviation: 0, lateralDeviation: 0, side: .none,
                               shouldAlert: false)
        }
        if calibrationStartedAt == nil { calibrationStartedAt = sample.timestamp }

        // Wear-settle: throw away everything from the first moments after the feed starts.
        // Those samples are the user physically seating the buds (head tipped, hands at
        // ears) — letting any of them into the buffer poisons the baseline.
        let sinceStart = sample.timestamp - (calibrationStartedAt ?? sample.timestamp)
        if sinceStart < wearSettleSeconds {
            return PostureTick(status: .calibrating, forwardDeviation: 0, lateralDeviation: 0, side: .none,
                               shouldAlert: false)
        }

        stableWindow.append(sample)
        // Keep a buffer LONGER than the window so we can detect full window coverage.
        let keepFrom = sample.timestamp - bufferKeepSeconds
        stableWindow.removeAll { $0.timestamp < keepFrom }

        let windowStart = sample.timestamp - stableWindowSeconds
        let window = stableWindow.filter { $0.timestamp >= windowStart }
        // We have a full window only once the buffer reaches back past windowStart.
        let haveFullWindow = (stableWindow.first?.timestamp ?? sample.timestamp) <= windowStart

        if haveFullWindow {
            let tilts = window.map(metric)
            let spread = (tilts.max() ?? 0) - (tilts.min() ?? 0)
            if spread <= stableVarianceLimit {
                return commitBaseline(from: window)   // head held still → lock it in
            }
        }

        // Backstop: never get stuck. After maxCalibrationWait (measured from the END of
        // the settle window, so the discard period doesn't eat the gathering time),
        // accept the calmest sub-window we can find so the user can start using the app.
        let elapsed = sinceStart - wearSettleSeconds
        if elapsed >= maxCalibrationWait, !stableWindow.isEmpty {
            return commitBaseline(from: calmestWindow())
        }

        return PostureTick(status: .calibrating, forwardDeviation: 0, lateralDeviation: 0, side: .none,
                           shouldAlert: false)
    }

    /// Adopt the median tilt of `samples` as the upright baseline. Median (not mean) so a
    /// stray jolt during the window can't skew it. Only asks the user to confirm if the
    /// captured pose is tilted so far from vertical it's almost certainly a slumped baseline.
    private func commitBaseline(from samples: [MotionSample]) -> PostureTick {
        let tilts = samples.map(metric).sorted()
        let median = tilts[tilts.count / 2]
        // Capture the upright lateral roll too, so left/right lean is measured relative to it.
        let rolls = samples.map(\.rollDegrees).sorted()
        baselineRoll = rolls[rolls.count / 2]

        baseline = median
        if isInBackground, let reference {
            let margin = settings.thresholdDegrees * 0.5
            if median > reference.tilt + margin || abs(baselineRoll - reference.roll) > margin {
                baseline = reference.tilt
                baselineRoll = reference.roll
                keptPreviousBaseline = true
            }
        }
        isCalibrated = true
        stableWindow.removeAll()
        calibrationStartedAt = nil
        baselineCommittedAt = samples.last?.timestamp   // starts the alert grace window

        return PostureTick(status: .good, forwardDeviation: 0, lateralDeviation: 0, side: .none,
                           shouldAlert: false)
    }

    /// The tightest `stableWindowSeconds`-span sub-window in the buffer (least spread).
    /// Used by the backstop so even a fidgety user gets a sensible baseline.
    private func calmestWindow() -> [MotionSample] {
        var best = stableWindow
        var bestSpread = Double.greatestFiniteMagnitude
        for s in stableWindow {
            let win = stableWindow.filter { $0.timestamp >= s.timestamp && $0.timestamp <= s.timestamp + stableWindowSeconds }
            // Only sub-windows that genuinely span (most of) the stable window compete.
            // Truncated slivers near the buffer's end (down to 2 samples ~0.1s apart)
            // otherwise always win on raw spread — and a sliver at a nod's turning point
            // is the most-slumped instant, the worst possible baseline.
            guard let first = win.first, let last = win.last,
                  last.timestamp - first.timestamp >= stableWindowSeconds * 0.75 else { continue }
            let p = win.map(metric)
            let spread = (p.max() ?? 0) - (p.min() ?? 0)
            if spread < bestSpread { bestSpread = spread; best = win }
        }
        return best
    }

    private func applyDrift(toward tilt: Double, dt: TimeInterval) {
        guard let baseline else { return }
        // Only drift toward a *more upright* baseline — i.e. a SMALLER tilt-from-vertical.
        // Never let the baseline chase a larger tilt, or a slump would slowly be accepted
        // as "upright."
        guard tilt < baseline else { return }

        // Scaled by the real elapsed time so the drift rate is honest regardless of the
        // source's sample cadence (AirPods ≈ 25–60 Hz, simulator = 10 Hz).
        let step = driftPerSecondTowardUpright * dt
        let delta = tilt - baseline
        self.baseline = baseline + max(-step, min(step, delta))
    }
}
