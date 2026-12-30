import AVFAudio
import UIKit
import XCTest
@testable import Sitwell

final class FocusSoundTests: XCTestCase {

    func testFocusSoundDefaultsAndLegacyDecode() throws {
        let defaults = PostureSettings()
        XCTAssertFalse(defaults.focusSoundEnabled, "Must default off to preserve foreground-only mode until opted in")
        XCTAssertEqual(defaults.focusSoundKind, .brownNoise)
        XCTAssertEqual(defaults.focusSoundVolume, 0.5, accuracy: 0.001)
        XCTAssertTrue(defaults.focusSoundMixWithOthers)
        XCTAssertTrue(defaults.focusSoundPostureChime)

        let legacy = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"thresholdDegrees":18}"#.utf8))
        XCTAssertFalse(legacy.focusSoundEnabled)
        XCTAssertEqual(legacy.focusSoundKind, .brownNoise)
        XCTAssertEqual(legacy.focusSoundVolume, 0.5, accuracy: 0.001)
        XCTAssertTrue(legacy.focusSoundMixWithOthers)
        XCTAssertTrue(legacy.focusSoundPostureChime)
    }

    func testFocusSoundVolumeClampsToAudibleFloor() throws {
        XCTAssertEqual(PostureSettings.clampedFocusSoundVolume(0), PostureSettings.minFocusSoundVolume)
        XCTAssertEqual(PostureSettings.clampedFocusSoundVolume(-0.5), PostureSettings.minFocusSoundVolume)
        XCTAssertEqual(PostureSettings.clampedFocusSoundVolume(1.5), PostureSettings.maxFocusSoundVolume)

        let zeroVolume = try JSONDecoder().decode(
            PostureSettings.self,
            from: Data(#"{"focusSoundVolume":0.0}"#.utf8)
        )
        XCTAssertGreaterThanOrEqual(zeroVolume.focusSoundVolume, PostureSettings.minFocusSoundVolume)
    }

    func testSynthesizerProducesFiniteAudibleStereoAudioForEverySoundscape() {
        let frameCount = 4_096
        for kind in FocusSoundKind.allCases {
            let synth = FocusSoundSynthesizer(kind: kind, volume: PostureSettings.minFocusSoundVolume)
            var left = [Float](repeating: 0, count: frameCount)
            var right = [Float](repeating: 0, count: frameCount)
            _ = render(synth, frames: 44_100) // past the fade-in: judge the settled level

            left.withUnsafeMutableBufferPointer { lBuf in
                right.withUnsafeMutableBufferPointer { rBuf in
                    synth.render(sampleRate: 44_100, frameCount: frameCount,
                                 leftBuffer: lBuf.baseAddress!, rightBuffer: rBuf.baseAddress!)
                }
            }

            XCTAssertTrue(left.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "\(kind) left samples must be finite and bounded")
            XCTAssertTrue(right.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "\(kind) right samples must be finite and bounded")

            let rmsL = sqrt(left.reduce(0) { $0 + Double($1 * $1) } / Double(frameCount))
            let rmsR = sqrt(right.reduce(0) { $0 + Double($1 * $1) } / Double(frameCount))
            XCTAssertGreaterThan(rmsL, 0.001, "\(kind) must produce genuinely audible output, never silence")
            XCTAssertGreaterThan(rmsR, 0.001, "\(kind) right channel must produce audible output")
            XCTAssertNotEqual(left, right, "\(kind) should produce stereo decorrelated channels")
        }
    }

    func testPostureChimeAddsBoundedAudibleEnergy() {
        let frameCount = 8_192
        let baselineSynth = FocusSoundSynthesizer(kind: .brownNoise, volume: PostureSettings.minFocusSoundVolume)
        let chimeSynth = FocusSoundSynthesizer(kind: .brownNoise, volume: PostureSettings.minFocusSoundVolume)
        chimeSynth.triggerPostureChime()

        var baseLeft = [Float](repeating: 0, count: frameCount)
        var chimeLeft = [Float](repeating: 0, count: frameCount)

        baseLeft.withUnsafeMutableBufferPointer { buf in
            baselineSynth.render(sampleRate: 44_100, frameCount: frameCount,
                                 leftBuffer: buf.baseAddress!, rightBuffer: nil)
        }
        chimeLeft.withUnsafeMutableBufferPointer { buf in
            chimeSynth.render(sampleRate: 44_100, frameCount: frameCount,
                              leftBuffer: buf.baseAddress!, rightBuffer: nil)
        }

        XCTAssertTrue(chimeLeft.allSatisfy { $0.isFinite && abs($0) <= 1.0 })
        let baseRMS = sqrt(baseLeft.reduce(0) { $0 + Double($1 * $1) } / Double(frameCount))
        let chimeRMS = sqrt(chimeLeft.reduce(0) { $0 + Double($1 * $1) } / Double(frameCount))
        XCTAssertGreaterThan(chimeRMS, baseRMS * 1.4, "Chime should clearly rise above the quiet ambient floor")
    }

    func testDuckerLowersWhenOtherAudioStarts() {
        var ducker = OtherAudioDucker()
        XCTAssertFalse(ducker.update(otherAudioPlaying: false, isActive: true, now: 0))
        XCTAssertTrue(ducker.update(otherAudioPlaying: true, isActive: true, now: 0.5))
    }

    func testDuckerStaysLowThroughShortGapAndRestoresAfterRealStop() {
        var ducker = OtherAudioDucker()
        let delay = OtherAudioDucker.restoreDelay
        _ = ducker.update(otherAudioPlaying: true, isActive: true, now: 10)
        XCTAssertTrue(ducker.update(otherAudioPlaying: false, isActive: true, now: 11))
        XCTAssertTrue(ducker.update(otherAudioPlaying: false, isActive: true, now: 11 + delay - 0.1))
        XCTAssertTrue(ducker.update(otherAudioPlaying: true, isActive: true, now: 11 + delay))
        // The next gap is timed from its own start, not from the earlier one.
        XCTAssertTrue(ducker.update(otherAudioPlaying: false, isActive: true, now: 20))
        XCTAssertTrue(ducker.update(otherAudioPlaying: false, isActive: true, now: 20 + delay - 0.1))
        XCTAssertFalse(ducker.update(otherAudioPlaying: false, isActive: true, now: 20 + delay))
    }

    func testDuckerNeverDucksWhenInactiveAndForgetsAfterReset() {
        var ducker = OtherAudioDucker()
        XCTAssertFalse(ducker.update(otherAudioPlaying: true, isActive: false, now: 0))
        _ = ducker.update(otherAudioPlaying: true, isActive: true, now: 1)
        ducker.reset()
        XCTAssertFalse(ducker.update(otherAudioPlaying: false, isActive: true, now: 1.1),
                       "After an interruption the old ducked state must not linger")
    }

    func testDuckedAmbientIsAboutFivePercentAndNeverSilent() {
        for kind in FocusSoundKind.allCases {
            for volume in [PostureSettings.minFocusSoundVolume, 0.35, PostureSettings.maxFocusSoundVolume] {
                let normal = FocusSoundSynthesizer(kind: kind, volume: volume)
                let ducked = FocusSoundSynthesizer(kind: kind, volume: volume)
                ducked.setDucked(true)
                ducked.snapDucking()
                _ = render(normal, frames: 44_100)
                _ = render(ducked, frames: 44_100)

                let duckedRMS = rms(render(ducked, frames: 44_100))
                let ratio = duckedRMS / rms(render(normal, frames: 44_100))
                XCTAssertEqual(ratio, 0.05, accuracy: 0.008, "\(kind) at \(volume)")
                XCTAssertGreaterThan(duckedRMS, 0, "\(kind) must stay audible")
            }
        }
    }

    func testVolumeChangeWhileDuckedAppliesDuckedAndOnRestore() {
        let normal = FocusSoundSynthesizer(volume: 0.2)
        let ducked = FocusSoundSynthesizer(volume: 0.2)
        ducked.setDucked(true)
        ducked.snapDucking()
        _ = render(normal, frames: 44_100)
        let quietAtLowVolume = rms(render(ducked, frames: 44_100))

        normal.update(kind: .brownNoise, volume: 0.9)
        ducked.update(kind: .brownNoise, volume: 0.9)
        _ = render(normal, frames: 44_100)
        _ = render(ducked, frames: 44_100)
        let quietAtHighVolume = rms(render(ducked, frames: 44_100))
        XCTAssertGreaterThan(quietAtHighVolume, quietAtLowVolume * 1.5)
        XCTAssertEqual(quietAtHighVolume / rms(render(normal, frames: 44_100)), 0.05, accuracy: 0.015)

        ducked.setDucked(false)
        _ = render(normal, frames: 88_200)
        _ = render(ducked, frames: 88_200)
        XCTAssertEqual(rms(render(ducked, frames: 44_100)), rms(render(normal, frames: 44_100)), accuracy: 0.001)
    }

    func testDuckingFadesDownQuicklyAndUpGently() {
        let normal = FocusSoundSynthesizer()
        let ducked = FocusSoundSynthesizer()
        _ = render(normal, frames: 44_100)
        _ = render(ducked, frames: 44_100)
        func ratio(afterFrames skip: Int) -> Double {
            _ = render(normal, frames: skip)
            _ = render(ducked, frames: skip)
            return rms(render(ducked, frames: 2_048)) / rms(render(normal, frames: 2_048))
        }

        ducked.setDucked(true)
        XCTAssertGreaterThan(ratio(afterFrames: 0), 0.8, "Must fade, not jump")
        XCTAssertEqual(ratio(afterFrames: 22_050), 0.05, accuracy: 0.01, "Down within half a second")

        ducked.setDucked(false)
        XCTAssertLessThan(ratio(afterFrames: 0), 0.15, "Must fade, not jump")
        XCTAssertLessThan(ratio(afterFrames: 22_050), 0.7, "Still rising after half a second")
        XCTAssertEqual(ratio(afterFrames: 66_150), 1, accuracy: 0.01)
    }

    func testDuckingDoesNotLowerThePostureChime() {
        for volume in [PostureSettings.minFocusSoundVolume, PostureSettings.maxFocusSoundVolume] {
            func chimeEnergy(isDucked: Bool) -> Double {
                let quiet = FocusSoundSynthesizer(volume: volume)
                let chiming = FocusSoundSynthesizer(volume: volume)
                for synth in [quiet, chiming] {
                    synth.setDucked(isDucked)
                    synth.snapDucking()
                    _ = render(synth, frames: 44_100)
                }
                chiming.triggerPostureChime()
                let base = render(quiet, frames: 19_404)
                return rms(zip(render(chiming, frames: 19_404), base).map { $0 - $1 })
            }
            XCTAssertEqual(chimeEnergy(isDucked: true) / chimeEnergy(isDucked: false), 1, accuracy: 0.08)
        }
    }

    @MainActor
    func testEngineDoesNotDuckWhenFocusSoundIsOff() {
        let engine = FocusSoundEngine(isOtherAudioPlaying: { true })
        engine.refreshDucking()
        XCTAssertFalse(engine.isDucked)
    }

    @MainActor
    func testEngineDucksAndResetsAcrossInterruption() async throws {
        var otherAudio = true
        let engine = FocusSoundEngine(isOtherAudioPlaying: { otherAudio })
        engine.start(kind: .brownNoise, volume: 0.35, mixWithOthers: true)
        defer { engine.stop() }
        try XCTSkipUnless(engine.isPlaying, "No audio output on this test host")
        XCTAssertTrue(engine.isDucked)

        func postInterruption(_ type: AVAudioSession.InterruptionType) async throws {
            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue,
                           AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
            try await Task.sleep(for: .milliseconds(200))
        }

        try await postInterruption(.began)
        XCTAssertFalse(engine.isDucked)
        otherAudio = false
        try await postInterruption(.ended)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isDucked, "Must never stay ducked after an interruption")

        otherAudio = true
        engine.refreshDucking()
        XCTAssertTrue(engine.isDucked)
        engine.stop()
        XCTAssertFalse(engine.isDucked)
    }

    private func render(_ synth: FocusSoundSynthesizer, frames: Int) -> [Float] {
        var samples = [Float](repeating: 0, count: frames)
        samples.withUnsafeMutableBufferPointer {
            synth.render(sampleRate: 44_100, frameCount: frames, leftBuffer: $0.baseAddress!, rightBuffer: nil)
        }
        return samples
    }

    private func rms(_ samples: [Float]) -> Double {
        sqrt(samples.reduce(0) { $0 + Double($1 * $1) } / Double(samples.count))
    }

    // MARK: Volume scale

    private func decibels(_ gain: Double, over reference: Double) -> Double {
        20 * log10(gain / reference)
    }

    @MainActor
    private func post(_ name: Notification.Name, _ info: [AnyHashable: Any]) async throws {
        NotificationCenter.default.post(name: name, object: nil, userInfo: info)
        try await Task.sleep(for: .milliseconds(100))
    }

    @MainActor
    private func changeRoute(_ reason: AVAudioSession.RouteChangeReason) async throws {
        try await post(AVAudioSession.routeChangeNotification,
                       [AVAudioSessionRouteChangeReasonKey: NSNumber(value: reason.rawValue)])
    }

    @MainActor
    func testSoundComesBackWithTheSameHeadphonesOnly() async throws {
        var outputs: Set<String> = ["airpods"]
        let engine = FocusSoundEngine(isOtherAudioPlaying: { false }, currentOutputs: { outputs })
        defer { engine.stop() }
        engine.start(kind: .brownNoise, volume: 0.5, mixWithOthers: true)
        try XCTSkipUnless(engine.isPlaying, "no audio on this machine")

        outputs = ["speaker"]
        try await changeRoute(.oldDeviceUnavailable)
        XCTAssertFalse(engine.isPlaying)
        engine.resumeOnForeground()
        XCTAssertFalse(engine.isPlaying, "never on the speaker")
        outputs = ["car"]
        try await changeRoute(.newDeviceAvailable)
        XCTAssertFalse(engine.isPlaying, "nor on another output")

        outputs = ["airpods"]
        try await changeRoute(.newDeviceAvailable)
        XCTAssertTrue(engine.isPlaying)
    }

    @MainActor
    func testReturningToTheAppRestartsSoundAfterTheHeadphonesCameBackUnseen() async throws {
        var outputs: Set<String> = ["airpods"]
        let engine = FocusSoundEngine(isOtherAudioPlaying: { false }, currentOutputs: { outputs })
        defer { engine.stop() }
        engine.start(kind: .brownNoise, volume: 0.5, mixWithOthers: true)
        try XCTSkipUnless(engine.isPlaying, "no audio on this machine")
        outputs = ["speaker"]
        try await changeRoute(.oldDeviceUnavailable)
        outputs = ["airpods"]   // back while the app was suspended: no notification
        engine.resumeOnForeground()
        XCTAssertTrue(engine.isPlaying)
    }

    @MainActor
    func testStoppedSoundDoesNotComeBackWithTheHeadphones() async throws {
        var outputs: Set<String> = ["airpods"]
        let engine = FocusSoundEngine(isOtherAudioPlaying: { false }, currentOutputs: { outputs })
        engine.start(kind: .brownNoise, volume: 0.5, mixWithOthers: true)
        try XCTSkipUnless(engine.isPlaying, "no audio on this machine")
        outputs = ["speaker"]
        try await changeRoute(.oldDeviceUnavailable)
        engine.stop()
        outputs = ["airpods"]
        try await changeRoute(.newDeviceAvailable)
        XCTAssertFalse(engine.isPlaying)
    }

    @MainActor
    func testReturningToTheAppEndsAnInterruptionThatNeverEnded() async throws {
        let engine = FocusSoundEngine(isOtherAudioPlaying: { false })
        defer { engine.stop() }
        engine.start(kind: .brownNoise, volume: 0.5, mixWithOthers: true)
        try XCTSkipUnless(engine.isPlaying, "no audio on this machine")
        try await post(AVAudioSession.interruptionNotification,
                       [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        XCTAssertTrue(engine.isInterrupted)
        engine.resumeOnForeground()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isInterrupted)
    }

    @MainActor
    func testReturningDoesNotStopOtherAudioWhenSoundDoesNotMix() async throws {
        var otherAudio = false
        let engine = FocusSoundEngine(isOtherAudioPlaying: { otherAudio })
        defer { engine.stop() }
        engine.start(kind: .brownNoise, volume: 0.5, mixWithOthers: false)
        try XCTSkipUnless(engine.isPlaying, "no audio on this machine")
        try await post(AVAudioSession.interruptionNotification,
                       [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        otherAudio = true
        engine.resumeOnForeground()
        XCTAssertFalse(engine.isPlaying)
        XCTAssertTrue(engine.isInterrupted)
    }

    func testMiddleIsTheOldMinimumAndTheTopIsTheOldMaximum() {
        let gain = PostureSettings.focusSoundGain
        XCTAssertEqual(gain(PostureSettings.defaultFocusSoundVolume),
                       PostureSettings.legacyFocusSoundGain(0.10), accuracy: 1e-12)
        XCTAssertEqual(gain(PostureSettings.maxFocusSoundVolume),
                       PostureSettings.legacyFocusSoundGain(1.0), accuracy: 1e-12)
        XCTAssertEqual(decibels(gain(PostureSettings.minFocusSoundVolume), over: gain(0.5)), -12, accuracy: 1e-9)
        XCTAssertGreaterThan(gain(PostureSettings.minFocusSoundVolume), 0.01, "Never silent")
    }

    func testVolumeStepsAreEvenInDecibels() {
        let gains = (0...20).map { PostureSettings.focusSoundGain(Double($0) * 0.05) }
        let steps = zip(gains.dropFirst(), gains).map { decibels($0, over: $1) }
        for step in steps[..<10] { XCTAssertEqual(step, steps[0], accuracy: 1e-9) }
        for step in steps[10...] { XCTAssertEqual(step, steps[10], accuracy: 1e-9) }
        XCTAssertEqual(steps[0], 1.2, accuracy: 0.01)
        XCTAssertEqual(steps[10], 1.64, accuracy: 0.01)
    }

    private func migratedVolume(_ volume: Double, from version: Int?) -> Double {
        var old = PostureSettings()
        old.focusSoundVolume = volume
        return PostureSettings.migratingDefaults(old, from: version).focusSoundVolume
    }

    func testOldDefaultVolumesMoveToTheMiddle() {
        XCTAssertEqual(migratedVolume(0.25, from: nil), 0.5)
        XCTAssertEqual(migratedVolume(0.25, from: 1), 0.5)
        XCTAssertEqual(migratedVolume(0.35, from: nil), 0.5)
    }

    func testChosenVolumesKeepTheirLoudness() {
        // 0.35 picked after it stopped being the default is a choice, as is every step
        // of the old slider.
        let steps = (2...20).map { Double($0) * 0.05 }.filter { abs($0 - 0.25) > 0.001 }
        for (version, volume) in [(1, 0.35)] + steps.filter({ abs($0 - 0.35) > 0.001 }).flatMap({ [(0, $0), (1, $0)] }) {
            let migrated = migratedVolume(volume, from: version == 0 ? nil : version)
            XCTAssertEqual(decibels(PostureSettings.focusSoundGain(migrated),
                                    over: PostureSettings.legacyFocusSoundGain(volume)),
                           0, accuracy: 1e-9, "\(volume) from \(version)")
        }
        XCTAssertEqual(migratedVolume(0.10, from: nil), 0.5, "The old minimum is exactly the middle")
        XCTAssertEqual(migratedVolume(0.10, from: 1), 0.5)
        XCTAssertEqual(migratedVolume(1.0, from: 1), 1.0, accuracy: 1e-9)
    }

    func testVolumeIsConvertedOnlyOnce() throws {
        XCTAssertEqual(PostureSettings.currentDefaultsVersion, 2)
        for volume in [0.0, 0.25, 0.35, 0.5, 0.8] {
            XCTAssertEqual(migratedVolume(volume, from: 2), volume, "Fresh installs and later launches")
        }
        // First launch after the update, then a relaunch from what that launch saved.
        var old = PostureSettings()
        old.focusSoundVolume = 0.6
        let first = PostureSettings.migratingDefaults(old, from: 1)
        let saved = try JSONDecoder().decode(PostureSettings.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(PostureSettings.migratingDefaults(saved, from: 2), first)
    }

    func testPreFocusSoundSaveStaysAtMiddleAfterMigration() throws {
        let legacy = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"thresholdDegrees":18}"#.utf8))
        let migrated = PostureSettings.migratingDefaults(legacy, from: nil)
        XCTAssertEqual(migrated.focusSoundVolume, PostureSettings.defaultFocusSoundVolume, accuracy: 1e-12)
    }

    func testAllThreeSoundscapesScaleDownAndUpFromMiddle() {
        for kind in FocusSoundKind.allCases {
            let quiet = FocusSoundSynthesizer(kind: kind, volume: PostureSettings.minFocusSoundVolume)
            let middle = FocusSoundSynthesizer(kind: kind, volume: PostureSettings.defaultFocusSoundVolume)
            let loud = FocusSoundSynthesizer(kind: kind, volume: PostureSettings.maxFocusSoundVolume)
            _ = render(quiet, frames: 44_100)
            _ = render(middle, frames: 44_100)
            _ = render(loud, frames: 44_100)

            let quietRMS = rms(render(quiet, frames: 44_100))
            let middleRMS = rms(render(middle, frames: 44_100))
            let loudRMS = rms(render(loud, frames: 44_100))

            XCTAssertGreaterThan(quietRMS, 0.001, "\(kind) must stay audible at slider minimum")
            XCTAssertLessThan(quietRMS, middleRMS, "\(kind) must get quieter below middle")
            XCTAssertLessThan(middleRMS, loudRMS, "\(kind) must get louder above middle")
            XCTAssertEqual(decibels(quietRMS, over: middleRMS), -12, accuracy: 0.6,
                           "\(kind) bottom should sit ~12 dB below middle")
        }
    }

    // MARK: Equal loudness across soundscapes

    func testLoudnessMeterMatchesReferenceTone() {
        for rate in [44_100.0, 48_000.0] {
            let sine = (0..<Int(rate) * 5).map { Float(sin(2 * .pi * 997 * Double($0) / rate)) }
            let silence = [Float](repeating: 0, count: sine.count)
            // ITU-R BS.1770: a full-scale 997 Hz sine in one channel reads -3.01 LKFS.
            XCTAssertEqual(loudness([sine, silence], sampleRate: rate), -3.01, accuracy: 0.05)
            XCTAssertEqual(loudness([sine, sine], sampleRate: rate), 0, accuracy: 0.05)
        }
    }

    /// 100 s is one full cycle of Meadow Breeze's two swells (0.11 and 0.15 Hz).
    func testSoundscapesAreEquallyLoudWithoutClipping() {
        let low = PostureSettings.minFocusSoundVolume
        let middle = PostureSettings.defaultFocusSoundVolume
        let high = PostureSettings.maxFocusSoundVolume
        let cases: [(volume: Double, ducked: Bool, rate: Double)] = [
            (low, false, 48_000), (middle, false, 48_000), (high, false, 48_000),
            (low, true, 48_000), (middle, true, 48_000), (high, true, 48_000),
            (middle, false, 44_100),
        ]
        for (volume, ducked, rate) in cases {
            var levels: [Double] = []
            for kind in FocusSoundKind.allCases {
                let synth = FocusSoundSynthesizer(kind: kind, volume: volume)
                synth.setDucked(ducked)
                synth.snapDucking()
                _ = renderStereo(synth, frames: Int(rate) * 2, sampleRate: rate) // past the fade-in
                let channels = renderStereo(synth, frames: Int(rate) * 100, sampleRate: rate)
                let peak = channels.joined().reduce(Float(0)) { max($0, abs($1)) }
                let level = loudness(channels, sampleRate: rate)
                levels.append(level)

                let context = "\(kind) volume \(volume) ducked \(ducked) \(rate) Hz"
                XCTAssertGreaterThan(peak, 0, "\(context): silence would end background tracking")
                XCTAssertLessThan(peak, 0.7, "\(context): needs at least 3 dB of headroom")
                XCTAssertTrue(level.isFinite, context)
            }
            XCTAssertLessThanOrEqual(levels.max()! - levels.min()!, 1.5,
                                     "volume \(volume) ducked \(ducked) \(rate) Hz: \(levels) LUFS")
        }
    }

    func testSwitchingSoundsCrossfadesWithoutAJump() {
        let volume = PostureSettings.maxFocusSoundVolume
        for from in FocusSoundKind.allCases {
            for to in FocusSoundKind.allCases where to != from {
                let steady = FocusSoundSynthesizer(kind: from, volume: volume)
                let switching = FocusSoundSynthesizer(kind: from, volume: volume)
                _ = render(steady, frames: 44_100)
                _ = render(switching, frames: 44_100)
                switching.update(kind: to, volume: volume)

                let old = render(steady, frames: 44_100)
                let new = render(switching, frames: 44_100)
                // The first millisecond is still the old sound: nothing steps.
                for i in 0..<44 {
                    XCTAssertEqual(new[i], old[i], accuracy: 0.005, "\(from) to \(to), frame \(i)")
                }
                // Once faded, only the new sound is left.
                let settled = FocusSoundSynthesizer(kind: to, volume: volume)
                _ = render(settled, frames: 44_100)
                let ratio = rms(Array(new[22_050...])) / rms(render(settled, frames: 44_100))
                XCTAssertEqual(ratio, 1, accuracy: 0.25, "\(from) to \(to)")
            }
        }
    }

    private func renderStereo(_ synth: FocusSoundSynthesizer, frames: Int, sampleRate: Double) -> [[Float]] {
        var left = [Float](repeating: 0, count: frames)
        var right = left
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                synth.render(sampleRate: sampleRate, frameCount: frames,
                             leftBuffer: l.baseAddress!, rightBuffer: r.baseAddress!)
            }
        }
        return [left, right]
    }

    /// Integrated loudness in LUFS (ITU-R BS.1770): K-weighting, 400 ms blocks every
    /// 100 ms, then the -10 LU relative gate. The absolute gate is lowered from -70 to
    /// -100 LUFS because a lowered Focus Sound at the bottom of the slider sits below -70.
    private func loudness(_ channels: [[Float]], sampleRate: Double) -> Double {
        // The BS.1770 filters, designed for any sample rate.
        var k = tan(Double.pi * 1681.974450955533 / sampleRate)
        var q = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let shelf = (b: [(vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0],
                     a: [2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0])
        k = tan(Double.pi * 38.13547087602444 / sampleRate)
        q = 0.5003270373238773
        a0 = 1 + k / q + k * k
        let highPass = (b: [1.0, -2.0, 1.0], a: [2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0])

        let step = Int(sampleRate / 10)
        var energy = [Double](repeating: 0, count: channels[0].count / step)
        for channel in channels {
            var s1 = 0.0, s2 = 0.0, h1 = 0.0, h2 = 0.0
            for i in 0..<energy.count * step {
                let x = Double(channel[i])
                let y = shelf.b[0] * x + s1
                s1 = shelf.b[1] * x - shelf.a[0] * y + s2
                s2 = shelf.b[2] * x - shelf.a[1] * y
                let z = highPass.b[0] * y + h1
                h1 = highPass.b[1] * y - highPass.a[0] * z + h2
                h2 = highPass.b[2] * y - highPass.a[1] * z
                energy[i / step] += z * z
            }
        }
        let blockFrames = Double(4 * step)
        let blocks: [Double] = (0...energy.count - 4).map { i -> Double in
            energy[i..<i + 4].reduce(0, +) / blockFrames
        }
        func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(power) }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
        let audible = blocks.filter { lufs($0) > -100 }
        let relativeGate = lufs(mean(audible)) - 10
        return lufs(mean(audible.filter { lufs($0) > relativeGate }))
    }

    func testAppInfoPlistDeclaresAudioBackgroundMode() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        XCTAssertTrue(modes.contains("audio"), "UIBackgroundModes must declare audio for Focus Sound background sessions")
    }

    @MainActor
    func testAppStoreKeepsFocusSoundOffByDefaultAndClampsVolume() {
        let store = AppStore()
        var s = store.settings
        s.focusSoundEnabled = false
        s.focusSoundVolume = 0.0
        store.updateSettings(s)

        XCTAssertEqual(store.settings.focusSoundVolume, PostureSettings.minFocusSoundVolume)
        XCTAssertFalse(store.focusSound.isPlaying)
        XCTAssertFalse(store.isBackgroundTrackingActive)
        XCTAssertEqual(store.trackingModeNotice, AppStore.openAppNotice)

        store.isTrackingSession = true
        XCTAssertFalse(store.focusSound.isPlaying, "Foreground-only mode must not start audio when Focus Sound is off")
        XCTAssertFalse(store.isBackgroundTrackingActive)
        store.isTrackingSession = false
    }

    @MainActor
    func testFocusSoundStopsCleanlyWhenSessionEnds() {
        let store = AppStore()
        var s = store.settings
        s.focusSoundEnabled = true
        s.focusSoundKind = .softRain
        s.focusSoundVolume = 0.4
        store.updateSettings(s)

        store.isTrackingSession = true
        store.isTrackingSession = false

        XCTAssertFalse(store.focusSound.isPlaying, "Stopping a tracking session must stop Focus Sound")
        XCTAssertFalse(store.isBackgroundTrackingActive)

        s.focusSoundEnabled = false
        store.updateSettings(s)
    }

    /// Today must not change height when the notice changes: 343 pt is the text width on
    /// the narrowest supported iPhone (375 pt less the screen padding).
    @MainActor
    func testTodayNoticesFitOneLineOnSmallIPhone() {
        let size: CGFloat = 13 // .footnote at the default text size
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? base
        for notice in [AppStore.openAppNotice, AppStore.backgroundActiveNotice,
                       AppStore.soundInterruptedNotice, AppStore.soundReadyNotice] {
            XCTAssertLessThanOrEqual((notice as NSString).size(withAttributes: [.font: font]).width, 343, notice)
        }
    }
}
