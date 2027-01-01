import ActivityKit
import UIKit
import XCTest
@testable import Sitwell

@MainActor
final class FakeActivityHandle: PostureActivityHandle {
    var lifecycleState: LiveActivityLifecycleState = .active
    /// Set to stand in for an update the system never applied.
    var dropsUpdates = false
    var displayedState: PostureActivityAttributes.ContentState? {
        dropsUpdates ? PostureActivityAttributes.ContentState(posture: .upright, goodMinutes: 0) : updates.last?.state
    }
    private(set) var updates: [ActivityContent<PostureActivityAttributes.ContentState>] = []
    private(set) var endCalls: [ActivityUIDismissalPolicy] = []

    private(set) var timestamps: [Date] = []
    var onToken: (@MainActor (String) -> Void)?

    func observePushToken(_ onToken: @escaping @MainActor (String) -> Void) {
        self.onToken = onToken
    }

    func update(_ content: ActivityContent<PostureActivityAttributes.ContentState>, timestamp: Date) async {
        updates.append(content)
        timestamps.append(timestamp)
    }

    func end(dismissalPolicy: ActivityUIDismissalPolicy) async {
        endCalls.append(dismissalPolicy)
        lifecycleState = .ended
    }
}

@MainActor
final class FakeActivityDriver: PostureActivityDriver {
    var isForegroundActive = true
    var areActivitiesEnabled = true
    var nextRequestError: Error?
    var existing: [FakeActivityHandle] = []
    private(set) var wantedPushToken: [Bool] = []
    private(set) var requestHistory: [(PostureActivityAttributes, ActivityContent<PostureActivityAttributes.ContentState>)] = []
    private(set) var createdHandles: [FakeActivityHandle] = []

    func existingActivities() -> [any PostureActivityHandle] {
        existing
    }

    private(set) var endsBeforeExit = 0
    func endAllBeforeExit() { endsBeforeExit += 1 }

    func request(
        attributes: PostureActivityAttributes,
        content: ActivityContent<PostureActivityAttributes.ContentState>,
        wantsPushToken: Bool
    ) throws -> any PostureActivityHandle {
        wantedPushToken.append(wantsPushToken)
        if let error = nextRequestError {
            throw error
        }
        let handle = FakeActivityHandle()
        requestHistory.append((attributes, content))
        createdHandles.append(handle)
        return handle
    }
}

private struct MockActivityError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class PostureLiveActivityTests: XCTestCase {

    // MARK: The neutral card, which iOS may never let the app renew

    private typealias CardState = PostureActivityAttributes.ContentState

    @MainActor
    private func leaveWithSound() async -> (PostureLiveActivity, FakeActivityDriver, () -> Date, (TimeInterval) -> Void) {
        final class Clock { var now = Date(timeIntervalSince1970: 10_000) }
        let clock = Clock()
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { clock.now })
        live.start(species: .turtle, initialPosture: .upright)
        live.leaveForeground(.init(posture: .upright, goodMinutes: 0))   // `.inactive`
        await live.flushPendingOperations()
        return (live, driver, { clock.now }, { clock.now.addTimeInterval($0) })
    }

    @MainActor
    func testTheUpdateSentWhileLeavingLastsTheSession() async throws {
        let (_, driver, now, advance) = await leaveWithSound()
        let card = try XCTUnwrap(driver.createdHandles.first?.updates.last)
        XCTAssertEqual(card.state.posture, .inBackground)
        XCTAssertEqual(card.staleDate, now().addingTimeInterval(7_200))
        XCTAssertEqual(card.state.validUntil, card.staleDate, "the system timer counts up to here")
        advance(3 * 600)
        XCTAssertGreaterThan(card.staleDate ?? .distantPast, now())
        XCTAssertEqual(card.state.accent(isStale: false), .neutral)
        // An app that died without a word stops claiming anything at the limit.
        XCTAssertEqual(card.state.accent(isStale: true), .outdated)
    }

    @MainActor
    func testReturningCorrectsTheCard() async throws {
        let (live, driver, now, advance) = await leaveWithSound()
        advance(3 * 3_600)   // past the limit
        driver.isForegroundActive = true
        live.enterForeground()
        live.update(.init(posture: .slouching, goodMinutes: 90))
        advance(2)           // a posture change has to hold before it is shown
        live.update(.init(posture: .slouching, goodMinutes: 90))
        await live.flushPendingOperations()
        let card = try XCTUnwrap(driver.createdHandles.first?.updates.last)
        XCTAssertEqual(card.state.posture, .slouching)
        XCTAssertEqual(card.staleDate, now().addingTimeInterval(60))
    }

    @MainActor
    func testASessionThatStopsOffScreenTakesTheCardDown() async {
        let (live, driver, _, _) = await leaveWithSound()
        driver.isForegroundActive = false
        live.end()
        await live.flushPendingOperations()
        XCTAssertEqual(driver.createdHandles.first?.endCalls, [.immediate])
    }

    @MainActor
    func testAStopInTheBackgroundShowsPausedRegardlessOfTheLongDeadline() async throws {
        let (live, driver, _, _) = await leaveWithSound()
        driver.isForegroundActive = false
        live.update(CardState(posture: .backgroundOff, goodMinutes: 0))
        await live.flushPendingOperations()
        let card = try XCTUnwrap(driver.createdHandles.first?.updates.last)
        XCTAssertEqual(card.state.accent(isStale: false), .paused)
    }

    @MainActor
    func testQuittingTheAppEndsTheCardBeforeTheProcessExits() {
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver)
        live.start(species: .turtle)
        NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)
        XCTAssertGreaterThanOrEqual(driver.endsBeforeExit, 1, "done by the time the notification returns")
        XCTAssertFalse(live.hasLiveActivity)
    }

    @MainActor
    func testLaunchEndsCardsLeftByADeadApp() async {
        let driver = FakeActivityDriver()
        driver.existing = [FakeActivityHandle(), FakeActivityHandle()]
        PostureLiveActivity(driver: driver).endStale()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(driver.existing.map(\.endCalls.count), [1, 1])
    }

    @MainActor
    func testDismissedAndEndedActivityRecoversOnForegroundSync() async {
        var now = Date(timeIntervalSince1970: 1_000)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle)
        XCTAssertEqual(driver.createdHandles.count, 1)
        XCTAssertTrue(live.hasLiveActivity)

        // User swipes the Live Activity off the Lock Screen.
        driver.createdHandles[0].lifecycleState = .dismissed
        XCTAssertFalse(live.hasLiveActivity)

        // Foreground tick / ensureRunning recreates it instead of staying dead forever.
        now = now.addingTimeInterval(5)
        live.ensureRunning(with: .init(posture: .upright, goodMinutes: 3, species: Species.turtle.rawValue))
        XCTAssertEqual(driver.createdHandles.count, 2)
        XCTAssertEqual(driver.requestHistory[1].1.state.posture, .upright)
        XCTAssertEqual(driver.requestHistory[1].1.state.goodMinutes, 3)

        // System ends the activity (e.g. 8-hour limit); next update() in foreground recovers.
        driver.createdHandles[1].lifecycleState = .ended
        now = now.addingTimeInterval(5)
        live.update(.init(posture: .slouching, goodMinutes: 4, species: Species.turtle.rawValue))
        XCTAssertEqual(driver.createdHandles.count, 3)
        XCTAssertEqual(driver.requestHistory[2].1.state.posture, .slouching)
    }

    @MainActor
    func testInactiveStartRetriesWhenForegroundBecomesActive() {
        var now = Date(timeIntervalSince1970: 2_000)
        let driver = FakeActivityDriver()
        driver.isForegroundActive = false   // simulates .inactive launch or permission dialog
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle)
        XCTAssertEqual(driver.createdHandles.count, 0)
        XCTAssertFalse(live.hasLiveActivity)

        // App finishes transitioning to .active; next 1s tick update() creates the activity.
        now = now.addingTimeInterval(1)
        driver.isForegroundActive = true
        live.update(.init(posture: .upright, goodMinutes: 0, species: Species.turtle.rawValue))

        XCTAssertEqual(driver.createdHandles.count, 1)
        XCTAssertTrue(live.hasLiveActivity)
        XCTAssertEqual(driver.requestHistory[0].0.sessionStart, Date(timeIntervalSince1970: 2_000))
    }

    @MainActor
    func testRequestFailureRecordsErrorAndBacksOffBeforeRetrying() {
        var now = Date(timeIntervalSince1970: 3_000)
        let driver = FakeActivityDriver()
        driver.nextRequestError = MockActivityError(message: "Activity limit reached")
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle)
        XCTAssertEqual(driver.createdHandles.count, 0)
        XCTAssertEqual(live.lastError, "Activity limit reached")

        // Still inside 5s retry backoff: even if error cleared, don't hammer ActivityKit every second.
        driver.nextRequestError = nil
        now = now.addingTimeInterval(2)
        live.update(.init(posture: .upright, goodMinutes: 0, species: Species.turtle.rawValue))
        XCTAssertEqual(driver.createdHandles.count, 0)

        // Past 5s backoff: retries and succeeds, clearing lastError.
        now = now.addingTimeInterval(4)
        live.update(.init(posture: .upright, goodMinutes: 0, species: Species.turtle.rawValue))
        XCTAssertEqual(driver.createdHandles.count, 1)
        XCTAssertNil(live.lastError)
    }

    @MainActor
    func testBackgroundDisconnectGracePreservesActivityAndResumesWithoutRequest() async {
        var now = Date(timeIntervalSince1970: 4_000)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })

        // Start in foreground, then move to background with Focus Sound running.
        live.start(species: .turtle)
        XCTAssertEqual(driver.createdHandles.count, 1)
        let handle = driver.createdHandles[0]
        driver.isForegroundActive = false

        // Brief AirPods motion drop in the background enters grace instead of calling end().
        now = now.addingTimeInterval(10)
        live.beginDisconnectGrace(goodMinutes: 5, species: .turtle)
        await live.flushPendingOperations()

        XCTAssertTrue(live.isInDisconnectGrace)
        XCTAssertTrue(live.hasLiveActivity)
        XCTAssertTrue(handle.endCalls.isEmpty)
        XCTAssertEqual(handle.updates.last?.state.posture, .paused)
        XCTAssertEqual(handle.updates.last?.state.goodMinutes, 5)

        // AirPods reconnect 8 seconds later while still locked in background.
        now = now.addingTimeInterval(8)
        live.start(species: .turtle, initialPosture: .upright, goodMinutes: 5)
        await live.flushPendingOperations()

        XCTAssertFalse(live.isInDisconnectGrace)
        XCTAssertTrue(live.hasLiveActivity)
        XCTAssertEqual(driver.createdHandles.count, 1, "Must reuse existing activity in background")
        // No push route here, so the card off screen claims no posture.
        XCTAssertEqual(handle.updates.last?.state.posture, .inBackground)
    }

    @MainActor
    func testDisconnectGraceEndsActivityOnceExpired() async {
        var now = Date(timeIntervalSince1970: 5_000)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle)
        let handle = driver.createdHandles[0]
        driver.isForegroundActive = false

        live.beginDisconnectGrace(goodMinutes: 2, species: .turtle)
        await live.flushPendingOperations()

        // 20s in: still inside 30s grace window.
        now = now.addingTimeInterval(20)
        live.tickDisconnectGrace()
        await live.flushPendingOperations()
        XCTAssertTrue(handle.endCalls.isEmpty)
        XCTAssertTrue(live.isInDisconnectGrace)

        // 31s in: grace expired -> cleanly ended.
        now = now.addingTimeInterval(11)
        live.tickDisconnectGrace()
        await live.flushPendingOperations()
        XCTAssertEqual(handle.endCalls.count, 1)
        XCTAssertFalse(live.isInDisconnectGrace)
        XCTAssertFalse(live.hasLiveActivity)
    }

    @MainActor
    func testPostureDebounceSuppressesJitterAndThrottlesKeepAlive() async {
        var now = Date(timeIntervalSince1970: 6_000)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle, initialPosture: .upright, goodMinutes: 0)
        let handle = driver.createdHandles[0]
        XCTAssertEqual(driver.requestHistory[0].1.staleDate, now.addingTimeInterval(60))

        // Brief threshold jitter (slouch for 0.5s then back upright): must not push.
        now = now.addingTimeInterval(3)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        now = now.addingTimeInterval(0.5)
        live.update(.init(posture: .upright, goodMinutes: 0, species: Species.turtle.rawValue))
        await live.flushPendingOperations()
        XCTAssertEqual(handle.updates.count, 0)

        // Sustained slouch (> 1.5s debounce): pushes once.
        now = now.addingTimeInterval(2)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        now = now.addingTimeInterval(1.6)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        await live.flushPendingOperations()
        XCTAssertEqual(handle.updates.count, 1)
        XCTAssertEqual(handle.updates[0].state.posture, .slouching)

        // Unchanged state at +10s and +19s must NOT force keep-alive updates.
        now = now.addingTimeInterval(10)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        now = now.addingTimeInterval(9)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        await live.flushPendingOperations()
        XCTAssertEqual(handle.updates.count, 1)

        // At +20s keep-alive interval: refreshes staleDate (+60s ahead).
        now = now.addingTimeInterval(1)
        live.update(.init(posture: .slouching, goodMinutes: 0, species: Species.turtle.rawValue))
        await live.flushPendingOperations()
        XCTAssertEqual(handle.updates.count, 2)
        XCTAssertEqual(handle.updates[1].staleDate, now.addingTimeInterval(60))
    }

    @MainActor
    func testCompanionChangeUpdatesImmediatelyAndPoseAssetNamesMatchStates() async {
        var now = Date(timeIntervalSince1970: 7_000)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })

        live.start(species: .turtle, initialPosture: .upright, goodMinutes: 1)
        let handle = driver.createdHandles[0]

        now = now.addingTimeInterval(0.2)
        live.update(.init(posture: .upright, goodMinutes: 1, species: Species.fox.rawValue))
        await live.flushPendingOperations()

        XCTAssertEqual(handle.updates.count, 1)
        XCTAssertEqual(handle.updates[0].state.species, Species.fox.rawValue)

        for species in Species.allCases {
            let prefix = species.name
            XCTAssertEqual(
                PostureActivityAttributes.ContentState(posture: .upright, goodMinutes: 0, species: species.rawValue)
                    .livePoseImageName(),
                "\(prefix)LiveUpright"
            )
            XCTAssertEqual(
                PostureActivityAttributes.ContentState(posture: .slouching, goodMinutes: 0, species: species.rawValue)
                    .livePoseImageName(),
                "\(prefix)LiveSlouch"
            )
            XCTAssertEqual(
                PostureActivityAttributes.ContentState(posture: .paused, goodMinutes: 0, species: species.rawValue)
                    .livePoseImageName(),
                "\(prefix)LiveResting"
            )
            XCTAssertEqual(
                PostureActivityAttributes.ContentState(posture: .upright, goodMinutes: 0, species: species.rawValue)
                    .livePoseImageName(isStale: true),
                "\(prefix)LiveResting"
            )
        }
    }

    func testInfoPlistEnablesLiveActivitiesFrequentUpdates() {
        let supports = Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool
        let frequent = Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivitiesFrequentUpdates") as? Bool
        XCTAssertEqual(supports, true)
        XCTAssertEqual(frequent, true)
    }

    func testWidgetExtensionBundlesAllCompanionLivePoseAssets() throws {
        let pluginsURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widgetURL = pluginsURL.appendingPathComponent("SitwellWidgets.appex")
        let widgetBundle = try XCTUnwrap(Bundle(url: widgetURL), "SitwellWidgets.appex should be embedded")
        for species in Species.allCases {
            for suffix in ["LiveUpright", "LiveSlouch", "LiveResting"] {
                let name = "\(species.name)\(suffix)"
                XCTAssertNotNil(
                    UIImage(named: name, in: widgetBundle, compatibleWith: nil),
                    "Missing widget live pose asset: \(name)"
                )
            }
        }
    }

    @MainActor
    func testTerminationEndsActivityAndDiscardsQueuedUpdates() async {
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver)
        live.start(species: .turtle, initialPosture: .upright)
        live.refresh(.init(posture: .slouching, goodMinutes: 1))
        NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)
        await live.flushPendingOperations()
        let handle = driver.createdHandles[0]
        XCTAssertTrue(handle.updates.isEmpty)
        XCTAssertEqual(handle.endCalls, [.immediate])
        XCTAssertFalse(live.hasLiveActivity)
    }

    @MainActor
    func testTimerDeadlineTracksEveryHeartbeatAcrossSceneChanges() async throws {
        var now = Date(timeIntervalSince1970: 100)
        let driver = FakeActivityDriver()
        let live = PostureLiveActivity(driver: driver, now: { now })
        live.start(species: .turtle, initialPosture: .upright)
        let initial = driver.requestHistory[0].1
        XCTAssertEqual(initial.state.validUntil, initial.staleDate)
        for i in 1...360 {
            driver.isForegroundActive = i % 6 < 2
            now.addTimeInterval(20)
            live.update(.init(posture: .upright, goodMinutes: 0))
            await live.flushPendingOperations()
            let content = try XCTUnwrap(driver.createdHandles[0].updates.last)
            // With no push route the card off screen is neutral and lasts longer.
            let deadline: TimeInterval = driver.isForegroundActive ? 60 : 7_200
            XCTAssertEqual(content.state.validUntil, now.addingTimeInterval(deadline))
            XCTAssertEqual(content.state.posture, driver.isForegroundActive ? .upright : .inBackground)
            XCTAssertEqual(content.state.validUntil, content.staleDate)
        }
    }
}
