import AVFAudio
import UIKit
import XCTest
@testable import Sitwell

final class FocusSoundTests: XCTestCase {

    func testFocusSoundDefaultsAndLegacyDecode() throws {
        let defaults = PostureSettings()
        XCTAssertFalse(defaults.focusSoundEnabled, "Must default off to preserve foreground-only mode until opted in")
        XCTAssertEqual(defaults.focusSoundKind, .brownNoise)
        XCTAssertEqual(defaults.focusSoundVolume, 0.25, accuracy: 0.001)
        XCTAssertTrue(defaults.focusSoundMixWithOthers)
        XCTAssertTrue(defaults.focusSoundPostureChime)

        let legacy = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"thresholdDegrees":18}"#.utf8))
        XCTAssertFalse(legacy.focusSoundEnabled)
        XCTAssertEqual(legacy.focusSoundKind, .brownNoise)
        XCTAssertEqual(legacy.focusSoundVolume, 0.25, accuracy: 0.001)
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
