import ActivityKit
import XCTest
@testable import Sitwell

@MainActor
private final class FakeRelay {
    var statuses: [Int?] = []
    private(set) var bodies: [LiveActivityPushBody] = []
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> Int {
        requests.append(request)
        bodies.append(try JSONDecoder().decode(LiveActivityPushBody.self, from: request.httpBody ?? Data()))
        let status = statuses.isEmpty ? 200 : statuses.removeFirst()
        guard let status else { throw URLError(.timedOut) }
        return status
    }
}

/// The app's card, the sender and a fake relay on one clock.
@MainActor
private final class Rig {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var online = true
    var frequent = true
    let relay = FakeRelay()
    let driver = FakeActivityDriver()
    private(set) var sender: LiveActivityPushSender!
    private(set) var live: PostureLiveActivity!

    init(configured: Bool = true) {
        let timeline = LiveActivityTimeline(now: { [unowned self] in now })
        var limits = LiveActivityPushSender.Limits()
        limits.retryDelay = 0
        let endpoint = LiveActivityRelayEndpoint(
            url: URL(string: "https://relay.example/v1/live-activity")!, environment: .sandbox)
        sender = LiveActivityPushSender(
            endpoint: configured ? endpoint : nil, timeline: timeline,
            now: { [unowned self] in now }, limits: limits,
            isOnline: { [unowned self] in online },
            frequentPushesEnabled: { [unowned self] in frequent },
            transport: { [relay] in try await relay.send($0) })
        live = PostureLiveActivity(driver: driver, now: { [unowned self] in now }, pusher: sender)
    }

    var card: FakeActivityHandle { driver.createdHandles[0] }
    var onCard: PostureActivityAttributes.ContentState.Posture? { card.updates.last?.state.posture }
    var bodies: [LiveActivityPushBody] { relay.bodies }

    func state(_ posture: PostureActivityAttributes.ContentState.Posture, minutes: Int = 0)
        -> PostureActivityAttributes.ContentState {
        .init(posture: posture, goodMinutes: minutes)
    }

    /// The app's one-second heartbeat.
    func run(_ seconds: Int, _ posture: PostureActivityAttributes.ContentState.Posture, minutes: Int = 0) async {
        for _ in 0..<seconds {
            now.addTimeInterval(1)
            live.update(state(posture, minutes: minutes))
            await live.flushPendingOperations()
        }
    }

    /// A session on screen whose token has arrived.
    func start(token: String? = String(repeating: "ab", count: 40)) async {
        live.start(species: .turtle, initialPosture: .upright)
        if let token { card.onToken?(token) }
        await live.flushPendingOperations()
    }

    func leave(_ posture: PostureActivityAttributes.ContentState.Posture = .upright) async {
        driver.isForegroundActive = false
        live.leaveForeground(state(posture))
        await live.flushPendingOperations()
    }
}

@MainActor
final class LiveActivityPushTests: XCTestCase {

    // MARK: Without a push route

    func testWithoutARelayTheCardGoesNeutralOnLeavingAndStaysSo() async {
        let rig = Rig(configured: false)
        await rig.start(token: nil)
        XCTAssertEqual(rig.driver.wantedPushToken, [false])
        await rig.leave()
        XCTAssertEqual(rig.onCard, .inBackground)
        XCTAssertEqual(rig.card.updates.last?.staleDate, rig.now.addingTimeInterval(7_200))
        await rig.run(60, .slouching)
        XCTAssertTrue(rig.card.updates.allSatisfy { $0.state.posture == .inBackground })
        XCTAssertTrue(rig.bodies.isEmpty)

        rig.driver.isForegroundActive = true
        rig.live.enterForeground()
        await rig.run(1, .slouching)
        XCTAssertEqual(rig.onCard, .slouching)
        XCTAssertEqual(rig.card.updates.last?.staleDate, rig.now.addingTimeInterval(60))
    }

    func testNoTokenOrNoNetworkIsNoRoute() async {
        let noToken = Rig()
        await noToken.start(token: nil)
        XCTAssertEqual(noToken.driver.wantedPushToken, [true])
        await noToken.leave()
        XCTAssertEqual(noToken.onCard, .inBackground)
        XCTAssertTrue(noToken.bodies.isEmpty)

        let offline = Rig()
        await offline.start()
        offline.online = false
        await offline.leave()
        XCTAssertEqual(offline.onCard, .inBackground)
    }

    func testPausedAndTrackingOffKeepTheirOwnWording() async {
        let rig = Rig(configured: false)
        await rig.start(token: nil)
        await rig.leave()
        await rig.run(1, .paused)
        XCTAssertEqual(rig.onCard, .paused)
        await rig.run(1, .backgroundOff)
        XCTAssertEqual(rig.onCard, .backgroundOff)
    }

    // MARK: With a push route

    func testTokenProvesTheRouteAndPostureStaysOnTheCardOffScreen() async {
        let rig = Rig()
        await rig.start()
        XCTAssertEqual(rig.bodies.count, 1)
        XCTAssertTrue(rig.sender.isAvailable)
        rig.now.addTimeInterval(20)
        await rig.leave()
        XCTAssertEqual(rig.onCard, .upright)
        XCTAssertEqual(rig.card.updates.last?.staleDate, rig.now.addingTimeInterval(600))
        XCTAssertEqual(rig.bodies.count, 2, "leaving sets the long deadline at APNs too")
        XCTAssertEqual(rig.bodies[1].priority, 5)
        XCTAssertEqual(rig.bodies[1].state.validUntil, Int(rig.now.timeIntervalSince1970) + 600)
    }

    func testConfirmedChangesArePushedWithAGapAndTheFinalStateArrives() async {
        let rig = Rig()
        await rig.start()
        await rig.leave()
        await rig.run(30, .upright)
        let before = rig.bodies.count

        await rig.run(4, .slouching)     // past the 1.5 s debounce
        XCTAssertEqual(rig.bodies.count, before + 1)
        XCTAssertEqual(rig.bodies.last?.state.posture, "slouching")
        XCTAssertEqual(rig.bodies.last?.priority, 10)

        await rig.run(4, .upright)       // recovered inside the 10 s gap
        XCTAssertEqual(rig.bodies.count, before + 1)
        await rig.run(8, .upright)
        XCTAssertEqual(rig.bodies.count, before + 2)
        XCTAssertEqual(rig.bodies.last?.state.posture, "upright")
    }

    func testFlickerInsideTheGapSendsNothingExtra() async {
        let rig = Rig()
        await rig.start()
        await rig.leave()
        await rig.run(30, .upright)
        let before = rig.bodies.count
        await rig.run(1, .slouching)
        await rig.run(20, .upright)
        XCTAssertEqual(rig.bodies.count, before)
    }

    func testUnchangedPostureIsOnlyRenewedByARareLowPriorityHeartbeat() async {
        let rig = Rig()
        await rig.start()
        rig.now.addTimeInterval(20)     // past the gap after the token's own push
        await rig.leave()
        let before = rig.bodies.count
        await rig.run(239, .upright, minutes: 0)
        XCTAssertEqual(rig.bodies.count, before)
        await rig.run(30, .upright, minutes: 4)
        XCTAssertEqual(rig.bodies.count, before + 1)
        XCTAssertEqual(rig.bodies.last?.priority, 5)
        XCTAssertEqual(rig.bodies.last?.state.goodMinutes, 4)
    }

    func testReducedFrequencyWidensTheGap() async {
        let rig = Rig()
        rig.frequent = false
        await rig.start()
        await rig.leave()
        await rig.run(70, .upright)
        let before = rig.bodies.count
        await rig.run(5, .slouching)
        await rig.run(20, .upright)
        XCTAssertEqual(rig.bodies.count, before + 1)
        await rig.run(10, .upright)
        XCTAssertEqual(rig.bodies.count, before + 2)
    }

    func testTimestampsRiseAndALocalForegroundUpdateOutranksEarlierPushes() async {
        let rig = Rig()
        await rig.start()
        await rig.leave(.slouching)          // same second as the token probe
        rig.driver.isForegroundActive = true
        rig.live.enterForeground()
        await rig.run(1, .upright)
        await rig.run(3, .upright)
        let stamps = rig.bodies.map(\.timestamp)
        XCTAssertEqual(stamps, stamps.sorted())
        XCTAssertEqual(Set(stamps).count, stamps.count)
        let local = rig.card.timestamps
        XCTAssertEqual(local, local.sorted())
        XCTAssertGreaterThan(local.last!.timeIntervalSince1970, TimeInterval(stamps.last!))
    }

    func testRetriesOnceThenFallsBackToNeutralAndRecovers() async {
        let rig = Rig()
        await rig.start()
        await rig.leave()
        await rig.run(30, .upright)
        let before = rig.bodies.count
        rig.relay.statuses = [nil, 502]
        await rig.run(4, .slouching)
        XCTAssertEqual(rig.bodies.count, before + 2, "one retry, no more")
        XCTAssertFalse(rig.sender.isAvailable)
        await rig.run(1, .slouching)
        XCTAssertEqual(rig.onCard, .inBackground)

        await rig.run(35, .slouching)        // after the backoff
        XCTAssertEqual(rig.bodies.count, before + 3)
        XCTAssertTrue(rig.sender.isAvailable)
        await rig.run(1, .slouching)
        XCTAssertEqual(rig.onCard, .slouching)
    }

    func testAnUnreachableRelayIsTriedLessAndLessOften() async {
        let rig = Rig()
        rig.relay.statuses = Array(repeating: nil, count: 100)
        await rig.start()
        await rig.leave()
        await rig.run(3_600, .upright)
        // Two tries per round; rounds after 30, 60, 120, 240 s and then every 300 s or so.
        XCTAssertLessThanOrEqual(rig.bodies.count, 36)
        XCTAssertEqual(rig.onCard, .inBackground)
    }

    func testACardSwipedAwayOffScreenGetsNoMorePushes() async {
        let rig = Rig()
        await rig.start()
        await rig.leave()
        rig.card.lifecycleState = .dismissed
        let before = rig.bodies.count
        await rig.run(600, .slouching)
        XCTAssertEqual(rig.bodies.count, before)
    }

    func testRateLimitIsNotRetried() async {
        let rig = Rig()
        rig.relay.statuses = [429]
        await rig.start()
        XCTAssertEqual(rig.bodies.count, 1)
        XCTAssertFalse(rig.sender.isAvailable)
    }

    func testDeadTokenIsDroppedAndARotatedOneIsUsed() async {
        let rig = Rig()
        rig.relay.statuses = [410]
        await rig.start()
        await rig.leave()
        await rig.run(300, .upright)
        XCTAssertEqual(rig.bodies.count, 1)

        let rotated = String(repeating: "cd", count: 40)
        rig.card.onToken?(rotated)
        await rig.live.flushPendingOperations()
        XCTAssertEqual(rig.bodies.last?.token, rotated)
        XCTAssertTrue(rig.sender.isAvailable)
    }

    func testEndingOffScreenPushesTheEndAndNothingAfterIt() async {
        let rig = Rig()
        await rig.start()
        await rig.leave()
        rig.live.end()
        await rig.live.flushPendingOperations()
        XCTAssertEqual(rig.bodies.last?.event, "end")
        let count = rig.bodies.count
        rig.card.onToken?(String(repeating: "cd", count: 40))   // a late token
        await rig.run(600, .upright)
        XCTAssertEqual(rig.bodies.count, count, "nothing may revive an ended card")
    }

    func testEndingOnScreenSendsNothing() async {
        let rig = Rig()
        await rig.start()
        rig.live.end()
        await rig.live.flushPendingOperations()
        XCTAssertEqual(rig.bodies.map(\.event), ["update"])
    }

    // MARK: What leaves the phone

    func testRequestCarriesTheTokenAndTheCardAndNothingElse() async throws {
        let rig = Rig()
        await rig.start()
        let request = try XCTUnwrap(rig.relay.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 5)
        XCTAssertEqual(request.allHTTPHeaderFields, ["Content-Type": "application/json"])
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["token", "environment", "event", "priority", "timestamp", "state"])
        let state = try XCTUnwrap(body["state"] as? [String: Any])
        XCTAssertEqual(Set(state.keys), ["posture", "goodMinutes", "species", "updatedAt", "validUntil"])
    }

    // MARK: Payload and configuration

    func testPayloadBuiltByTheRelayDecodesIntoContentState() throws {
        for (name, posture) in [("update-payload", "slouching"), ("end-payload", "paused")] {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
            let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let aps = try XCTUnwrap(root["aps"] as? [String: Any])
            let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(aps["content-state"]))
            // ActivityKit uses a default JSONDecoder.
            let state = try JSONDecoder().decode(PostureActivityAttributes.ContentState.self, from: data)
            XCTAssertEqual(state.posture.rawValue, posture)
            XCTAssertEqual(state.goodMinutes, 7)
            XCTAssertEqual(state.species, "fox")
            XCTAssertEqual(state.updatedAt, Date(timeIntervalSince1970: 1_800_000_000))
            XCTAssertEqual(state.validUntil, Date(timeIntervalSince1970: 1_800_000_600))
        }
    }

    func testRelayIsOffByDefaultAndNeedsHTTPS() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SitwellLiveActivityRelayURL") as? String, "")
        XCTAssertNil(LiveActivityRelayEndpoint.fromBundle())
        XCTAssertNil(LiveActivityRelayEndpoint.url(from: ""))
        XCTAssertNil(LiveActivityRelayEndpoint.url(from: "http://relay.example/v1/live-activity"))
        XCTAssertNotNil(LiveActivityRelayEndpoint.url(from: "https://relay.example/v1/live-activity"))
    }

    func testAPNsEnvironmentFollowsTheSignedEntitlement() {
        func profile(_ value: String) -> Data {
            Data("""
            junk<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key>\
            <dict><key>aps-environment</key><string>\(value)</string></dict></dict></plist>junk
            """.utf8)
        }
        XCTAssertEqual(LiveActivityRelayEndpoint.environment(profile: profile("development"), isSimulator: false), .sandbox)
        XCTAssertEqual(LiveActivityRelayEndpoint.environment(profile: profile("production"), isSimulator: false), .production)
        XCTAssertEqual(LiveActivityRelayEndpoint.environment(profile: nil, isSimulator: false), .production)
        XCTAssertEqual(LiveActivityRelayEndpoint.environment(profile: nil, isSimulator: true), .sandbox)
    }

    func testNeutralCardKeepsNoPostureColour() {
        let state = PostureActivityAttributes.ContentState(posture: .inBackground, goodMinutes: 3)
        XCTAssertEqual(state.accent(isStale: false), .neutral)
        XCTAssertEqual(state.livePoseImageName(), "TurtleLiveResting")
    }
}
