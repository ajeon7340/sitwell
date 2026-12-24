import XCTest
@testable import Sitwell

final class FocusSoundTests: XCTestCase {

    func testFocusSoundDefaultsAndLegacyDecode() throws {
        let defaults = PostureSettings()
        XCTAssertFalse(defaults.focusSoundEnabled, "Must default off to preserve foreground-only mode until opted in")
        XCTAssertEqual(defaults.focusSoundKind, .brownNoise)
        XCTAssertEqual(defaults.focusSoundVolume, 0.35, accuracy: 0.001)
        XCTAssertTrue(defaults.focusSoundMixWithOthers)
        XCTAssertTrue(defaults.focusSoundPostureChime)

        let legacy = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"thresholdDegrees":18}"#.utf8))
        XCTAssertFalse(legacy.focusSoundEnabled)
        XCTAssertEqual(legacy.focusSoundKind, .brownNoise)
        XCTAssertEqual(legacy.focusSoundVolume, 0.35, accuracy: 0.001)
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
}
