import ActivityKit
import XCTest
@testable import Sitwell

@MainActor
private final class Handle: PostureActivityHandle {
    var lifecycleState: LiveActivityLifecycleState = .active
    var displayedState: PostureActivityAttributes.ContentState?
    /// The next n updates are accepted but never applied.
    var drops = 0
    private(set) var sent: [PostureActivityAttributes.ContentState.Posture] = []

    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>) async {
        sent.append(content.state.posture)
        if drops > 0 { drops -= 1 } else { displayedState = content.state }
    }

    func end(dismissalPolicy: ActivityUIDismissalPolicy) async { lifecycleState = .ended }
}

@MainActor
private final class Driver: PostureActivityDriver {
    var isForegroundActive = true
    var areActivitiesEnabled = true
    let handle = Handle()
    func existingActivities() -> [any PostureActivityHandle] { [] }
    func request(attributes: PostureActivityAttributes,
                 content: ActivityContent<PostureActivityAttributes.ContentState>) throws -> any PostureActivityHandle {
        handle.displayedState = content.state
        return handle
    }
}

final class BackgroundTrackingTests: XCTestCase {
    private typealias State = PostureActivityAttributes.ContentState

    private func state(_ posture: State.Posture) -> State { State(posture: posture, goodMinutes: 0) }

    // MARK: The display follows the real state

    /// Feeds the display like the app does: on every change and once a second.
    @MainActor
    private func run(seconds: Double, drops: Int = 0,
                     posture: @escaping (Double) -> State.Posture) async -> (Handle, [(Double, State.Posture)]) {
        var now = Date(timeIntervalSince1970: 0)
        let driver = Driver()
        let live = PostureLiveActivity(driver: driver, now: { now })
        live.start(species: .turtle, initialPosture: .upright)
        driver.isForegroundActive = false
        driver.handle.drops = drops
        var changes: [(Double, State.Posture)] = []
        var shown: State.Posture = .upright
        var last: State.Posture = .upright
        for step in 1...Int(seconds * 10) {
            let t = Double(step) / 10
            now = Date(timeIntervalSince1970: t)
            let current = posture(t)
            if current != last || step % 10 == 0 {
                live.update(state(current))
                await live.flushPendingOperations()
            }
            last = current
            if let next = driver.handle.displayedState?.posture, next != shown {
                changes.append((t, next))
                shown = next
            }
        }
        return (driver.handle, changes)
    }

    @MainActor
    func testRepeatedSlouchAndRecoveryBothReachTheDisplayWithinThreeSeconds() async {
        // Ten minutes, switching every 20 s.
        let (_, changes) = await run(seconds: 600) { Int(($0 - 0.05) / 20) % 2 == 1 ? .slouching : .upright }
        XCTAssertEqual(changes.count, 29)
        for (time, _) in changes {
            XCTAssertLessThanOrEqual(time.truncatingRemainder(dividingBy: 20), 3, "late change at \(time)")
        }
    }

    @MainActor
    func testBriefFlickerDoesNotPostponeARealChangeForever() async {
        // Slouched, but a reading says upright for 0.2 s every 1.3 s.
        let (_, changes) = await run(seconds: 30) {
            $0 < 5 ? .upright : ($0.truncatingRemainder(dividingBy: 1.3) < 0.2 ? .upright : .slouching)
        }
        XCTAssertEqual(changes.first?.1, .slouching)
        XCTAssertLessThanOrEqual(changes.first?.0 ?? 99, 9)
    }

    @MainActor
    func testADroppedUpdateIsSentAgainInTheBackground() async {
        let (handle, changes) = await run(seconds: 30, drops: 1) { $0 < 5 ? .upright : .slouching }
        XCTAssertEqual(handle.displayedState?.posture, .slouching)
        XCTAssertLessThanOrEqual(changes.first?.0 ?? 99, 14)
        XCTAssertLessThanOrEqual(handle.sent.count, 3, "must not hammer ActivityKit")
    }

    @MainActor
    func testLeavingWithoutFocusSoundIsShownImmediately() async {
        var now = Date(timeIntervalSince1970: 0)
        let driver = Driver()
        let live = PostureLiveActivity(driver: driver, now: { now })
        live.start(species: .turtle, initialPosture: .upright)
        driver.isForegroundActive = false
        now = now.addingTimeInterval(0.1)
        live.update(state(.backgroundOff))
        await live.flushPendingOperations()
        XCTAssertEqual(driver.handle.displayedState?.posture, .backgroundOff)
    }

    @MainActor
    func testBackgroundingWithoutFocusSoundNeverLeavesAPostureColourUp() {
        let store = AppStore()
        var s = store.settings
        s.focusSoundEnabled = false
        store.updateSettings(s)
        store.isTrackingSession = true
        store.onAppInactive()
        store.onAppBackground()
        XCTAssertFalse(store.isBackgroundTrackingActive)
        store.isTrackingSession = false
    }

    // MARK: Sample gaps

    @MainActor
    func testSilenceIsJudgedMorePatientlyInTheBackground() {
        XCTAssertEqual(AppStore.silenceLimit(inBackground: false), 3)
        XCTAssertGreaterThan(AppStore.silenceLimit(inBackground: true),
                             HeadphoneMotionSource.backgroundTimeout)
        XCTAssertGreaterThan(HeadphoneMotionSource.backgroundTimeout, HeadphoneMotionSource.foregroundTimeout)
    }

    // MARK: Threshold and baseline

    private var clock: TimeInterval = 0

    private func feed(_ engine: PostureEngine, tilt: Double, seconds: Double) -> PostureStatus {
        var status = PostureStatus.unavailable
        for _ in 0..<Int(seconds * 10) {
            clock += 0.1
            status = engine.ingest(MotionSample(pitchDegrees: tilt, rollDegrees: 0,
                                                absoluteTiltDegrees: tilt, timestamp: clock)).status
        }
        return status
    }

    func testHoveringAtTheThresholdStaysSlouching() {
        let engine = PostureEngine(settings: PostureSettings())
        XCTAssertEqual(feed(engine, tilt: 10, seconds: 3), .good)
        XCTAssertEqual(feed(engine, tilt: 26, seconds: 1), .slouching)
        for _ in 0..<10 {
            XCTAssertEqual(feed(engine, tilt: 24, seconds: 0.3), .slouching)
            XCTAssertEqual(feed(engine, tilt: 26, seconds: 0.3), .slouching)
        }
        XCTAssertEqual(feed(engine, tilt: 21, seconds: 0.3), .good)
        XCTAssertEqual(feed(engine, tilt: 24, seconds: 0.3), .good, "needs the full threshold again")
    }

    func testBackgroundRecalibrationKeepsThePreviousBaselineWhenSlumped() {
        let engine = PostureEngine(settings: PostureSettings())
        _ = feed(engine, tilt: 10, seconds: 3)
        engine.recalibrate()
        engine.isInBackground = true
        _ = feed(engine, tilt: 35, seconds: 3)
        XCTAssertTrue(engine.keptPreviousBaseline)
        XCTAssertEqual(engine.baseline ?? 0, 10, accuracy: 0.5)
        XCTAssertEqual(feed(engine, tilt: 35, seconds: 1), .slouching)
        XCTAssertEqual(feed(engine, tilt: 10, seconds: 1), .good)
    }

    func testBackgroundRecalibrationAcceptsAPlausibleNewFit() {
        let engine = PostureEngine(settings: PostureSettings())
        _ = feed(engine, tilt: 10, seconds: 3)
        engine.recalibrate()
        engine.isInBackground = true
        _ = feed(engine, tilt: 14, seconds: 3)
        XCTAssertFalse(engine.keptPreviousBaseline)
        XCTAssertEqual(engine.baseline ?? 0, 14, accuracy: 0.5)
    }

    func testFirstCalibrationWaitsForTheAppToBeOpen() {
        let engine = PostureEngine(settings: PostureSettings())
        engine.isInBackground = true
        XCTAssertEqual(feed(engine, tilt: 40, seconds: 10), .calibrating)
        XCTAssertFalse(engine.isCalibrated)
        XCTAssertTrue(engine.needsForegroundSetup)
        engine.isInBackground = false
        XCTAssertEqual(feed(engine, tilt: 10, seconds: 3), .good)
        XCTAssertEqual(engine.baseline ?? 0, 10, accuracy: 0.5)
    }

    // MARK: Default volume

    func testOldDefaultVolumeMovesOnceAndChosenValuesStay() {
        var old = PostureSettings()
        old.focusSoundVolume = 0.35
        XCTAssertEqual(PostureSettings.migratingDefaults(old, from: nil).focusSoundVolume, 0.25)
        XCTAssertEqual(PostureSettings.migratingDefaults(old, from: 1).focusSoundVolume, 0.35,
                       "0.35 picked after the move is a choice")
        old.focusSoundVolume = 0.5
        XCTAssertEqual(PostureSettings.migratingDefaults(old, from: nil).focusSoundVolume, 0.5)
    }

    func testOldTimingDefaultsMoveOnlyOnce() {
        var old = PostureSettings()
        old.sustainedSeconds = 20
        old.cooldownSeconds = 30
        XCTAssertEqual(PostureSettings.migratingDefaults(old, from: nil).sustainedSeconds, 5)
        XCTAssertEqual(PostureSettings.migratingDefaults(old, from: 1).sustainedSeconds, 20)
    }

    func testNewDefaultIsALittleQuieter() {
        func gain(_ volume: Double) -> Double { 0.035 + pow(volume, 1.55) * 0.24 }
        let change = 20 * log10(gain(PostureSettings.defaultFocusSoundVolume) / gain(0.35))
        XCTAssertLessThan(change, -1.5)
        XCTAssertGreaterThan(change, -4)
    }

    // MARK: Explanation card

    @MainActor
    func testBackgroundHintDoesNotNag() {
        let now = Date()
        XCTAssertTrue(AppStore.shouldShowBackgroundHint(lastShown: nil, timesShown: 0, now: now))
        XCTAssertFalse(AppStore.shouldShowBackgroundHint(lastShown: now.addingTimeInterval(-3_600), timesShown: 1, now: now))
        XCTAssertTrue(AppStore.shouldShowBackgroundHint(lastShown: now.addingTimeInterval(-4 * 86_400), timesShown: 2, now: now))
        XCTAssertFalse(AppStore.shouldShowBackgroundHint(lastShown: nil, timesShown: 3, now: now))
    }
}
