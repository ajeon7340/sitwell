import Foundation
import Combine

/// A stand-in for AirPods on the Simulator (and for unit-style manual testing).
/// A UI slider drives `setPitch(_:)`; this re-emits at a steady cadence so the
/// posture engine sees a realistic stream. Lets the full loop — calibration,
/// slouch detection, notifications, avatar/stars — be exercised without hardware.
final class SimulatedMotionSource: MotionSource {
    private let availabilitySubject = CurrentValueSubject<Bool, Never>(true)
    private let sampleSubject = PassthroughSubject<MotionSample, Never>()
    // A GCD timer keeps simulator samples deterministic while the app is active and
    // delivers them on the main queue so all state stays single-threaded.
    private var timer: DispatchSourceTimer?
    private var currentPitch: Double = 0
    private var currentRoll: Double = 0
    private var clock: TimeInterval = 0

    var isAvailable: AnyPublisher<Bool, Never> { availabilitySubject.eraseToAnyPublisher() }
    var samples: AnyPublisher<MotionSample, Never> { sampleSubject.eraseToAnyPublisher() }

    /// Current simulated values, readable so debug UI (re)appearing can sync its sliders
    /// to what the source is actually emitting instead of silently resetting to 0.
    var pitch: Double { currentPitch }
    var roll: Double { currentRoll }

    /// Drive the simulated forward head tilt, in degrees (0 = upright baseline pose).
    func setPitch(_ degrees: Double) {
        currentPitch = degrees
    }

    /// Drive the simulated lateral head tilt (roll), in degrees. + = right, − = left.
    func setRoll(_ degrees: Double) {
        currentRoll = degrees
    }

    /// Dev affordance: `SIMCTL_CHILD_SC_SIM_SLOUCH_AFTER=n simctl launch …` makes the
    /// simulated head slouch 30° forward n seconds in — lets the full slouch flow
    /// (status flip, Dynamic Island color, nudge) be exercised headlessly, after the
    /// engine has calibrated on the upright pose.
    private let autoSlouchAfter: TimeInterval? =
        ProcessInfo.processInfo.environment["SC_SIM_SLOUCH_AFTER"].flatMap(TimeInterval.init)

    func setBackground(_ background: Bool) {}

    #if DEBUG
    /// `SC_SIM_CYCLE=n`: after `SC_SIM_SLOUCH_AFTER` (or n) seconds, alternate between a
    /// 30° slouch and upright every n seconds, to watch the display follow both ways.
    private let cycleSeconds: TimeInterval? =
        ProcessInfo.processInfo.environment["SC_SIM_CYCLE"].flatMap(TimeInterval.init)
    #endif

    #if DEBUG
    private let dropAfter: TimeInterval? =
        ProcessInfo.processInfo.environment["SC_SIM_DROP_AFTER"].flatMap(TimeInterval.init)
    #endif

    func start() {
        timer?.cancel()   // never stack two timers if start() is called twice
        #if DEBUG
        // `SC_NO_AIRPODS=1` shows the not-connected screens (screenshots, layout checks).
        if ProcessInfo.processInfo.environment["SC_NO_AIRPODS"] == "1" {
            availabilitySubject.send(false)
            return
        }
        #endif
        availabilitySubject.send(true)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.clock += 0.1
            #if DEBUG
            // `SC_SIM_DROP_AFTER=n`: the AirPods go away n seconds in.
            if let drop = self.dropAfter, self.clock >= drop {
                self.availabilitySubject.send(false)
                self.timer?.cancel()
                return
            }
            #endif
            var cycling = false
            #if DEBUG
            if let cycle = self.cycleSeconds, cycle > 0 {
                cycling = true
                let since = self.clock - (self.autoSlouchAfter ?? cycle)
                if since >= 0 { self.currentPitch = Int(since / cycle) % 2 == 0 ? 30 : 0 }
            }
            #endif
            if !cycling, let after = self.autoSlouchAfter, self.clock >= after, self.currentPitch < 30 {
                self.currentPitch += 30
            }
            // Treat the simulated pitch as both raw pitch and (since there's no real
            // gravity) the absolute tilt magnitude, so sanity checks still exercise.
            // absoluteTilt combines forward + lateral so the gravity-based path also reacts.
            let sample = MotionSample(
                pitchDegrees: self.currentPitch,
                rollDegrees: self.currentRoll,
                absoluteTiltDegrees: hypot(self.currentPitch, self.currentRoll),
                timestamp: self.clock
            )
            self.sampleSubject.send(sample)
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        isPaused = false
    }

    // MARK: Duty-cycle pause (mirrors the real source so the cycle is testable in Sim)

    private var isPaused = false

    func pause() {
        guard timer != nil, !isPaused else { return }
        isPaused = true
        timer?.cancel()
        timer = nil
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        start()   // clock continues from where it left off; availability was never dropped
    }
}
