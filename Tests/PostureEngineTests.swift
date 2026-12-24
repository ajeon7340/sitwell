import AVFAudio
import CoreMotion
import XCTest
@testable import Sitwell

/// Deterministic tests for the posture state machine. Every test fabricates samples with
/// explicit timestamps, so calibration / sustained / cooldown timing is exercised exactly
/// without any real clock.
final class PostureEngineTests: XCTestCase {

    /// Settings tuned for fast tests: 15° threshold, 1s sustained, 2s cooldown.
    private func fastSettings() -> PostureSettings {
        var s = PostureSettings()
        s.thresholdDegrees = 15
        s.sustainedSeconds = 1
        s.cooldownSeconds = 2
        return s
    }

    private func sample(_ tilt: Double, at t: TimeInterval, roll: Double = 0) -> MotionSample {
        MotionSample(pitchDegrees: tilt, rollDegrees: roll, absoluteTiltDegrees: tilt, timestamp: t)
    }

    /// Feed a constant tilt at 10 Hz over `seconds`, returning the final tick.
    @discardableResult
    private func feedConstant(_ engine: PostureEngine, tilt: Double,
                              seconds: Double, from start: Double) -> PostureTick {
        var tick = PostureTick(status: .calibrating, forwardDeviation: 0, side: .none,
                               shouldAlert: false)
        var t = start
        let end = start + seconds
        while t <= end + 1e-9 {
            tick = engine.ingest(sample(tilt, at: t))
            t += 0.1
        }
        return tick
    }

    func testCalibratesFromStableWindow() {
        let engine = PostureEngine(settings: fastSettings())
        let tick = feedConstant(engine, tilt: 10, seconds: 2.5, from: 0)
        XCTAssertTrue(engine.isCalibrated)
        XCTAssertEqual(engine.baseline ?? -1, 10, accuracy: 0.001)
        XCTAssertEqual(tick.status, .good)
    }

    func testGoodPostureWithinThreshold() {
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 10, seconds: 2.5, from: 0)   // baseline = 10
        let tick = engine.ingest(sample(20, at: 3.0))           // deviation 10 < 15
        XCTAssertEqual(tick.status, .good)
        XCTAssertEqual(tick.forwardDeviation, 10, accuracy: 0.001)
        XCTAssertFalse(tick.shouldAlert)
    }

    func testSlouchDetectedBeyondThreshold() {
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 0, seconds: 2.5, from: 0)    // baseline = 0
        let tick = engine.ingest(sample(20, at: 3.0))           // deviation 20 > 15
        XCTAssertEqual(tick.status, .slouching)
        XCTAssertFalse(tick.shouldAlert, "Should not alert before the sustained window elapses")
    }

    func testAlertFiresOnlyAfterSustainedAndRespectsCooldown() {
        let engine = PostureEngine(settings: fastSettings())   // sustained 1s, cooldown 2s
        feedConstant(engine, tilt: 0, seconds: 2.5, from: 0)   // baseline 0

        // Slouch starts at t=3.0; sustained = 1s.
        _ = engine.ingest(sample(20, at: 3.0))
        let beforeSustain = engine.ingest(sample(20, at: 3.5)) // held 0.5s
        XCTAssertFalse(beforeSustain.shouldAlert)

        let firstAlert = engine.ingest(sample(20, at: 4.0))    // held 1.0s
        XCTAssertTrue(firstAlert.shouldAlert, "First alert should fire once sustained")

        let withinCooldown = engine.ingest(sample(20, at: 5.0)) // 1s after alert < 2s cooldown
        XCTAssertFalse(withinCooldown.shouldAlert, "Cooldown must suppress a second alert")

        let afterCooldown = engine.ingest(sample(20, at: 6.1))  // 2.1s after alert
        XCTAssertTrue(afterCooldown.shouldAlert, "Alert should fire again after cooldown")
    }

    func testRepeatRemindersBackOffDuringOneLongSlouch() {
        XCTAssertEqual(PostureEngine.repeatInterval(base: 5, alertsSoFar: 1), 5)
        XCTAssertEqual(PostureEngine.repeatInterval(base: 5, alertsSoFar: 2), 10)
        XCTAssertEqual(PostureEngine.repeatInterval(base: 5, alertsSoFar: 3), 20)
        XCTAssertEqual(PostureEngine.repeatInterval(base: 5, alertsSoFar: 20), 300)
        // A chosen interval above the cap is kept as is.
        XCTAssertEqual(PostureEngine.repeatInterval(base: 600, alertsSoFar: 5), 600)

        // Engine (sustained 1 s, interval 2 s): within one slouch the gaps grow 2 s, 4 s;
        // sitting up resets them to the person's 2 s.
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 0, seconds: 2.5, from: 0)
        func alertTimes(tilt: Double, from: Int, to: Int) -> [Double] {
            (from...to).compactMap { i in
                let t = Double(i) / 10
                return engine.ingest(sample(tilt, at: t)).shouldAlert ? t : nil
            }
        }
        let first = alertTimes(tilt: 20, from: 30, to: 120)
        XCTAssertEqual(first.count, 3)
        if first.count == 3 {
            XCTAssertEqual(first[1] - first[0], 2, accuracy: 0.15)
            XCTAssertEqual(first[2] - first[1], 4, accuracy: 0.15)
        }
        XCTAssertEqual(engine.ingest(sample(0, at: 12.1)).status, .good)
        let second = alertTimes(tilt: 20, from: 122, to: 170)
        XCTAssertEqual(second.count, 2)
        if second.count == 2 { XCTAssertEqual(second[1] - second[0], 2, accuracy: 0.15) }
    }

    func testRecoveringToGoodClearsSlouchTimer() {
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 0, seconds: 2.5, from: 0)
        _ = engine.ingest(sample(20, at: 3.0))      // start slouch
        _ = engine.ingest(sample(0, at: 3.5))       // recover before sustained
        // Slouch again; the timer must have reset, so 0.5s more is still not enough.
        _ = engine.ingest(sample(20, at: 4.0))
        let tick = engine.ingest(sample(20, at: 4.5))
        XCTAssertFalse(tick.shouldAlert, "Recovering should reset the sustained-slouch timer")
    }

    func testRecalibrateDropsBaseline() {
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 10, seconds: 2.5, from: 0)
        XCTAssertTrue(engine.isCalibrated)
        engine.recalibrate()
        XCTAssertFalse(engine.isCalibrated)
        XCTAssertNil(engine.baseline)
    }

    func testBackstopCalibratesEvenWhenNeverPerfectlyStill() {
        let engine = PostureEngine(settings: fastSettings())
        // Alternating tilt keeps the spread above the variance limit, so the normal
        // stable-window path never fires — the 8s backstop must still calibrate.
        var t = 0.0
        var tick = PostureTick(status: .calibrating, forwardDeviation: 0, side: .none,
                               shouldAlert: false)
        while t <= 8.2 {
            let tilt: Double = (Int(t * 10) % 2 == 0) ? 0 : 20
            tick = engine.ingest(sample(tilt, at: t))
            t += 0.1
        }
        XCTAssertTrue(engine.isCalibrated, "Backstop must calibrate within maxCalibrationWait")
        XCTAssertNotEqual(tick.status, .calibrating)
    }

    func testDriftOnlyMovesTowardMoreUpright() {
        let engine = PostureEngine(settings: fastSettings())
        feedConstant(engine, tilt: 10, seconds: 2.5, from: 0)   // baseline 10
        let baselineAfterCal = engine.baseline ?? 0

        // Sitting at a *larger* tilt (still within threshold) must NOT raise the baseline.
        _ = engine.ingest(sample(12, at: 3.0))
        XCTAssertLessThanOrEqual(engine.baseline ?? 0, baselineAfterCal + 1e-9,
                                 "Baseline must never drift toward a worse (larger) tilt")

        // Sitting more upright (smaller tilt) may lower the baseline slightly over time.
        feedConstant(engine, tilt: 5, seconds: 3.0, from: 3.1)
        XCTAssertLessThan(engine.baseline ?? 99, baselineAfterCal,
                          "Baseline should drift toward a more-upright pose")
    }
}

extension PostureEngineTests {
    func testOnboardingDefaultsAndPreservation() {
        var original = PostureSettings()
        original.alertSound = false
        original.sustainedSeconds = 7
        var expected = original
        expected.thresholdDegrees = 15
        expected.cooldownSeconds = 30
        XCTAssertEqual(OnboardingNudges().applying(to: original), expected)
        XCTAssertEqual(OnboardingNudges().angle, .almostTurtle)
        XCTAssertTrue(OnboardingNudges.Angle.almostTurtle.isRecommended)
    }

    func testOnboardingNudgesUseSelectedAngleAndRepeatInterval() {
        let angles: [(OnboardingNudges.Angle, Double)] = [(.human, 8), (.almostTurtle, 15), (.turtle, 30)]
        let intervals: [(OnboardingNudges.Frequency, Double)] = [(.grandma, 60), (.partner, 30), (.mom, 5)]
        for (angle, threshold) in angles {
            for (frequency, interval) in intervals {
                let nudges = OnboardingNudges(angle: angle, frequency: frequency)
                let engine = PostureEngine(settings: nudges.applying(to: fastSettings()))
                feedConstant(engine, tilt: 0, seconds: 2.5, from: 0)
                XCTAssertEqual(engine.ingest(sample(threshold - 1, at: 3)).status, .good)
                let slouch = threshold + 1
                XCTAssertFalse(engine.ingest(sample(slouch, at: 4)).shouldAlert)
                XCTAssertTrue(engine.ingest(sample(slouch, at: 5)).shouldAlert)
                XCTAssertFalse(engine.ingest(sample(slouch, at: 5 + interval - 0.1)).shouldAlert)
                XCTAssertTrue(engine.ingest(sample(slouch, at: 5 + interval)).shouldAlert)
            }
        }
    }
}

final class DeviceAccessTests: XCTestCase {
    func testOnlyAnActiveBluetoothOutputCounts() {
        for port: AVAudioSession.Port in [.builtInSpeaker, .builtInReceiver, .headphones, .airPlay, .usbAudio] {
            let access = DeviceAccess(motion: .authorized, outputs: [(port, "AirPods")])
            XCTAssertNil(access.bluetoothDevice)
            XCTAssertFalse(access.isReady(notifications: true))
        }
        for port: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE] {
            let access = DeviceAccess(motion: .authorized, outputs: [(.builtInSpeaker, "Phone"), (port, "Buds")])
            XCTAssertEqual(access.bluetoothDevice, "Buds")
            XCTAssertTrue(access.isReady(notifications: true))
            XCTAssertFalse(access.isReady(notifications: false))
            XCTAssertFalse(access.isReady(notifications: nil))
        }
    }

    func testDisconnectClearsDeviceAndMotionPermissionIsIndependent() {
        let outputs: [(AVAudioSession.Port, String)] = [(.bluetoothA2DP, "Buds")]
        var access = DeviceAccess(motion: .authorized, outputs: outputs)
        XCTAssertTrue(access.isReady(notifications: true))
        access = DeviceAccess(motion: .authorized, outputs: [])
        XCTAssertNil(access.bluetoothDevice)
        XCTAssertFalse(access.isReady(notifications: true))
        for status: CMAuthorizationStatus in [.denied, .restricted, .notDetermined] {
            let limited = DeviceAccess(motion: status, outputs: outputs)
            XCTAssertEqual(limited.bluetoothDevice, "Buds")
            XCTAssertFalse(limited.isReady(notifications: true))
        }
    }
}
