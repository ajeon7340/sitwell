import Foundation
import Combine
import CoreMotion
import AVFAudio

/// Why head-motion samples aren't flowing, in order of how actionable they are. The
/// motion callback swallows errors by design (a nil-motion tick is normal while AirPods
/// are out), so without checking these states explicitly, "permission denied", "AirPods
/// 1st/2nd gen have no motion sensors", and "not in your ears" all look identical to the
/// user — an eternal "paused" with misleading connect-your-headphones copy.
enum MotionBlockedReason {
    /// Motion & Fitness access denied/restricted — fixable only in the Settings app.
    case permissionDenied
    /// This device/platform can't deliver headphone motion at all (e.g. the Simulator).
    case unsupported
    /// Nothing structurally wrong: AirPods not connected, not in-ear, or a model without
    /// motion sensors (AirPods 1st/2nd gen, most non-Apple headphones).
    case notStreaming
}

/// Real AirPods head-motion via `CMHeadphoneMotionManager`.
///
/// Only delivers data on a physical device with supported AirPods worn
/// (AirPods 3rd gen+, AirPods Pro all gens, AirPods Max, Beats Fit Pro).
/// On Simulator `isDeviceMotionAvailable` is false, so this stays silent and
/// the app falls back to the debug source.
final class HeadphoneMotionSource: NSObject, MotionSource, CMHeadphoneMotionManagerDelegate {
    private let manager = CMHeadphoneMotionManager()
    private let availabilitySubject = CurrentValueSubject<Bool, Never>(false)
    private let sampleSubject = PassthroughSubject<MotionSample, Never>()

    /// True between `start()` and `stop()`: the app *wants* a feed.
    private var wantRunning = false
    /// True while `startDeviceMotionUpdates` is active, so we never double-start.
    private var isUpdating = false
    /// Monotonic time of the last real sample, used to tell "still streaming" from "gone".
    private var lastSampleAt: TimeInterval = 0
    /// Polls hardware availability so we never depend on the (flaky) connect delegate.
    /// A GCD timer, NOT a RunLoop `Timer`: run-loop timers stop firing when the app is
    /// backgrounded, which would freeze availability reconciliation (and the whole feed)
    /// the moment the app leaves the foreground. A dispatch timer on main keeps ticking.
    private var pollTimer: DispatchSourceTimer?
    /// Audio-route loss is a fast path for earbuds being put away or taken by another
    /// device. Core Motion's disconnect delegate is not guaranteed to arrive promptly.
    private var routeChangeObserver: NSObjectProtocol?
    /// CoreMotion delivers samples here. A dedicated background queue rather than
    /// `OperationQueue.main`: main-queue operation delivery is gated on the main run loop,
    /// which iOS stops servicing in the background — so relying on it would stop the
    /// AirPods feed exactly when the app is backgrounded and the Live Activity needs it.
    /// The handler hops to main for all state mutation, keeping this class single-threaded.
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "sitwell.headphone-motion"
        q.maxConcurrentOperationCount = 1
        return q
    }()

    var isAvailable: AnyPublisher<Bool, Never> { availabilitySubject.eraseToAnyPublisher() }
    var samples: AnyPublisher<MotionSample, Never> { sampleSubject.eraseToAnyPublisher() }

    override init() {
        super.init()
        manager.delegate = self
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleAudioRouteChange(note)
        }
    }

    deinit {
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
    }

    /// Best-effort diagnosis of why no samples are arriving (see `MotionBlockedReason`).
    var blockedReason: MotionBlockedReason {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted: return .permissionDenied
        default: break
        }
        guard manager.isDeviceMotionAvailable else { return .unsupported }
        return .notStreaming
    }

    /// Last error CoreMotion handed the sample callback (cleared by the next good sample).
    /// Without recording it, permission and hardware failures are indistinguishable
    /// from "AirPods in the case" — this is the string that finally names the problem.
    private(set) var lastMotionError: String?

    /// One-line health readout for the Settings debug section, so "it says paused" on a
    /// real device can be diagnosed without a debugger attached.
    var diagnosticSummary: String {
        let auth: String
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized:    auth = "authorized"
        case .denied:        auth = "DENIED — enable in Settings → Privacy → Motion & Fitness"
        case .restricted:    auth = "restricted (Screen Time / profile)"
        case .notDetermined: auth = "not asked yet"
        @unknown default:    auth = "unknown"
        }
        let streaming = (ProcessInfo.processInfo.systemUptime - lastSampleAt) < sampleTimeout
        var parts = [
            "Permission: \(auth)",
            "Head-motion capable: \(manager.isDeviceMotionAvailable ? "yes" : "no")",
            "Streaming now: \(streaming ? "yes" : "no")",
        ]
        if let lastMotionError { parts.append("Last error: \(lastMotionError)") }
        return parts.joined(separator: "\n")
    }

    func start() {
        wantRunning = true
        beginUpdates()      // arm the feed (also covers AirPods connected before launch)
        startPolling()      // and continuously reconcile availability with the hardware
        refreshAvailability()
    }

    func stop() {
        wantRunning = false
        isPaused = false
        manager.stopDeviceMotionUpdates()
        isUpdating = false
        lastSampleAt = 0   // else a start() within sampleTimeout reports "available" with no feed
        pollTimer?.cancel()
        pollTimer = nil
        lastPollAt = 0
        availabilitySubject.send(false)
    }

    // MARK: Duty-cycle pause

    /// True while intentionally not streaming (duty cycle). Distinct from stopped:
    /// availability is frozen at its current value instead of decaying via the sample
    /// timeout, so a pause can never masquerade as "AirPods removed".
    private var isPaused = false

    func pause() {
        guard wantRunning, !isPaused else { return }
        isPaused = true
        manager.stopDeviceMotionUpdates()
        isUpdating = false
    }

    func resume() {
        guard wantRunning, isPaused else { return }
        isPaused = false
        // Grace-stamp the clock: the feed needs a beat to spin back up, and a stale
        // lastSampleAt from before the pause would otherwise read as "gone" and flap
        // availability (ending the session) before the first fresh sample lands.
        lastSampleAt = ProcessInfo.processInfo.systemUptime
        beginUpdates()
    }

    /// Arm motion updates — unconditionally, even before any AirPods connect — and keep them
    /// armed so a later connect resumes delivery on its own.
    private func beginUpdates() {
        guard wantRunning, !isUpdating, !isPaused else { return }
        isUpdating = true
        manager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self else { return }
            // Delivery is on `motionQueue` (background) so it survives backgrounding;
            // hop to main for all state mutation to keep the class single-threaded.
            DispatchQueue.main.async {
                if let error { self.lastMotionError = error.localizedDescription }
                guard let motion, error == nil else { return }
                self.lastMotionError = nil
                self.lastSampleAt = ProcessInfo.processInfo.systemUptime
                if self.availabilitySubject.value == false { self.availabilitySubject.send(true) }
                self.sampleSubject.send(Self.normalize(motion))
            }
        }
    }

    /// Reconcile availability with the ground truth — *are samples actually arriving* — on a
    /// short clock, so we don't depend on the unreliable connect/disconnect delegate (which
    /// may never fire) NOR on `isDeviceMotionAvailable` (which can stay `true` after the
    /// AirPods are removed, leaving the app "measuring" forever — exactly that bug).
    private func startPolling() {
        pollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.refreshAvailability() }
        timer.resume()
        pollTimer = timer
    }

    /// Head motion is available iff a real sample arrived within the last `sampleTimeout`.
    /// Worn AirPods stream at 25–60 Hz, so a gap this long means they were removed or are no
    /// longer being worn → stop measuring. Only emits on a real change (no flapping).
    /// Uptime of the previous poll, to tell an app suspension from a silent feed.
    private var lastPollAt: TimeInterval = 0

    private func refreshAvailability() {
        guard wantRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // iOS suspends the app in the background, so neither polls nor samples run. On
        // wake the last sample looks old only because we were asleep: grace-stamp it so
        // the feed has a moment to resume. A disconnect zeroes lastSampleAt and stays stale.
        if lastPollAt > 0, now - lastPollAt > sampleTimeout, lastSampleAt > 0 {
            lastSampleAt = now
        }
        lastPollAt = now
        // Duty-cycle pause: no samples BY DESIGN, so the staleness check would read the
        // silence as "AirPods removed" and end the session. Freeze availability as-is;
        // a real removal during a pause is caught within ~sampleTimeout of the resume.
        guard !isPaused else { return }
        beginUpdates()   // keep the feed armed (covers a late connect)
        let available = (ProcessInfo.processInfo.systemUptime - lastSampleAt) < sampleTimeout
        if availabilitySubject.value != available { availabilitySubject.send(available) }
    }

    /// Max gap between samples before we call the feed gone. Comfortably above the real frame
    /// interval, low enough that removing the AirPods pauses tracking within ~1–2s.
    private var sampleTimeout: TimeInterval = HeadphoneMotionSource.foregroundTimeout
    static let foregroundTimeout: TimeInterval = 2.0
    /// A real removal in the background is still caught at once by the route change.
    static let backgroundTimeout: TimeInterval = 8.0

    func setBackground(_ background: Bool) {
        sampleTimeout = background ? Self.backgroundTimeout : Self.foregroundTimeout
        // Coming back, don't read a gap that was fine a moment ago as "removed".
        if !background, availabilitySubject.value {
            lastSampleAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// AirPods moving to a Mac or leaving the ears commonly removes the old iPhone audio
    /// route before Core Motion calls its own delegate. End availability immediately;
    /// a later real motion sample is the only thing allowed to make it available again.
    private func handleAudioRouteChange(_ notification: Notification) {
        guard wantRunning,
              let rawReason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
              reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory else { return }
        lastSampleAt = 0
        if availabilitySubject.value { availabilitySubject.send(false) }
    }

    // MARK: CMHeadphoneMotionManagerDelegate
    // Only a fast-path nudge; the streaming check above is the real source of truth.
    // These callbacks are NOT guaranteed to arrive on the main thread (only the motion
    // handler is pinned via `startDeviceMotionUpdates(to: .main)`), and everything else in
    // this class — the poll timer, the sample handler, the Combine subjects — runs on main.
    // Hop over so `isUpdating`/`lastSampleAt`/subject sends are never raced from two threads.

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in
            self?.beginUpdates()   // availability flips true on the first sample that actually flows
        }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lastSampleAt = 0   // force "stale" so we pause immediately, not after the timeout
            self.refreshAvailability()
        }
    }

    // MARK: Normalization

    /// Convert a `CMDeviceMotion` into our normalized sample.
    ///
    /// `attitude.pitch` is the raw, baseline-relative pitch (radians) — we just convert
    /// to degrees. The *gravity vector* gives a calibration-free absolute tilt: when the
    /// head is upright the gravity vector points straight down through the AirPods' Y
    /// axis, so the deviation of gravity from straight-down approximates head tilt from
    /// upright. Sign conventions vary by fit/device, so absolute tilt is intentionally a
    /// magnitude (>= 0) used only for sanity checks, never for the slouch threshold.
    static func normalize(_ motion: CMDeviceMotion) -> MotionSample {
        let pitchDeg = motion.attitude.pitch * 180.0 / .pi
        // Roll = lateral head tilt (ear toward shoulder). Sign is anchored by the baseline
        // captured at calibration, so it's only ever used relative to that baseline.
        let rollDeg = motion.attitude.roll * 180.0 / .pi

        let g = motion.gravity
        // Angle between the gravity vector and "straight down" in the device frame.
        // For headphones the up axis is roughly +Y, so straight-down gravity ~ (0,-1,0).
        // Tilt = angle of g away from that axis.
        let downComponent = -g.y                     // 1.0 when perfectly upright
        let clamped = max(-1.0, min(1.0, downComponent))
        let absoluteTiltDeg = acos(clamped) * 180.0 / .pi

        return MotionSample(
            pitchDegrees: pitchDeg,
            rollDegrees: rollDeg,
            absoluteTiltDegrees: absoluteTiltDeg,
            timestamp: motion.timestamp
        )
    }
}
