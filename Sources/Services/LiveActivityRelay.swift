import Foundation
import Network
import UIKit

/// iOS does not let an app that only plays audio in the background update its Live
/// Activity, so posture changes also go to a small relay that sends them back to this
/// iPhone as ActivityKit pushes (`server/live-activity-relay`). The request carries the
/// activity's push token and what the card shows, and nothing else.
@MainActor
protocol LiveActivityPushing: AnyObject {
    /// True once a push for the current token got through and nothing has failed since.
    /// Only then may a posture colour be left on a card the app cannot update.
    var isAvailable: Bool { get }
    var isConfigured: Bool { get }
    /// A token of a new or rotated activity; nil forgets the old one.
    func setToken(_ token: String?)
    /// The newest state the card should show while the app is off screen. `leaving`
    /// sends it even if unchanged, to set the longer deadline.
    func offer(_ state: PostureActivityAttributes.ContentState, leaving: Bool)
    /// Sends a waiting state or a due heartbeat.
    func tick()
    /// A local update in the foreground reached the card: nothing is waiting any more.
    func shownLocally(_ state: PostureActivityAttributes.ContentState)
    /// Ends the card from outside, for when the local `end` may be refused.
    func end(_ state: PostureActivityAttributes.ContentState)
    func flush() async
}

/// Gives local updates and pushes one rising order, so a late push can't overwrite
/// what the app has shown since.
@MainActor
final class LiveActivityTimeline {
    private var last = Date.distantPast
    private let now: () -> Date

    init(now: @escaping () -> Date) { self.now = now }

    func localStamp() -> Date {
        last = max(now(), last.addingTimeInterval(0.001))
        return last
    }

    /// APNs takes whole seconds. Rounded up, so it is newer than a local update made
    /// earlier in the same second (which iOS may have refused).
    func pushStamp() -> Int {
        let stamp = Int(max(now(), last).timeIntervalSince1970.rounded(.down)) + 1
        last = Date(timeIntervalSince1970: TimeInterval(stamp))
        return stamp
    }
}

struct LiveActivityRelayEndpoint: Equatable {
    enum Environment: String { case sandbox, production }

    let url: URL
    let environment: Environment

    /// An empty build setting turns the feature off.
    static func url(from value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
              let url = URL(string: value), let host = url.host, !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        #if DEBUG
        if url.scheme == "http", host == "localhost" || host == "127.0.0.1" { return url }
        #endif
        return nil
    }

    /// The APNs host follows the signed entitlement, which the provisioning profile
    /// records. App Store installs have no profile and are always production.
    static func environment(profile: Data?, isSimulator: Bool) -> Environment {
        if isSimulator { return .sandbox }
        guard let profile,
              let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return .production }
        return entitlements["aps-environment"] as? String == "development" ? .sandbox : .production
    }

    static func fromBundle(_ bundle: Bundle = .main) -> LiveActivityRelayEndpoint? {
        guard let url = url(from: bundle.object(forInfoDictionaryKey: "SitwellLiveActivityRelayURL") as? String)
        else { return nil }
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        let profile = bundle.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
        return LiveActivityRelayEndpoint(url: url, environment: environment(profile: profile, isSimulator: simulator))
    }
}

/// Everything that leaves the phone for a Live Activity push.
struct LiveActivityPushBody: Codable, Equatable {
    struct State: Codable, Equatable {
        var posture: String
        var goodMinutes: Int
        var species: String
        /// Unix seconds; the relay converts them to what ActivityKit decodes.
        var updatedAt: Int
        var validUntil: Int
    }

    var token: String
    var environment: String
    var event: String
    var priority: Int
    var timestamp: Int
    var state: State
}

@MainActor
final class LiveActivityPushSender: LiveActivityPushing {
    typealias State = PostureActivityAttributes.ContentState
    /// Returns the HTTP status, or throws when the relay could not be reached.
    typealias Transport = (URLRequest) async throws -> Int

    struct Limits {
        /// A card pushed to stays valid this long without another push. It is also how
        /// long a wrong colour can remain if the app is killed or loses the network.
        var deadline: TimeInterval = 600
        /// Unchanged posture is renewed this often, at low priority.
        var heartbeat: TimeInterval = 240
        /// Between pushes. The newest state is always sent once this has passed.
        var minimumGap: TimeInterval = 10
        /// The same when the person turned "More Frequent Updates" off.
        var reducedMinimumGap: TimeInterval = 30
        /// Doubles with each failure in a row, up to the maximum.
        var failureBackoff: TimeInterval = 30
        var maximumFailureBackoff: TimeInterval = 300
        var rateLimitBackoff: TimeInterval = 120
        var retryDelay: TimeInterval = 2
        var timeout: TimeInterval = 5
    }

    let limits: Limits
    private let endpoint: LiveActivityRelayEndpoint?
    private let timeline: LiveActivityTimeline
    private let now: () -> Date
    private let transport: Transport
    private let isOnline: () -> Bool
    private let frequentPushesEnabled: () -> Bool

    private var token: String?
    private var verified = false
    /// Newest state still to send, and whether it goes even if unchanged.
    private var waiting: (state: State, leaving: Bool)?
    /// What the card last received, by push or by a local foreground update.
    private var shown: (state: State, at: Date)?
    private var lastAttempt = Date.distantPast
    private var notBefore = Date.distantPast
    private var failures = 0
    private var inFlight: Task<Void, Never>?
    private var endTask: Task<Void, Never>?
    /// Bumped to make an older request's result irrelevant.
    private var generation = 0

    init(
        endpoint: LiveActivityRelayEndpoint?,
        timeline: LiveActivityTimeline,
        now: @escaping () -> Date = Date.init,
        limits: Limits = Limits(),
        isOnline: @escaping () -> Bool = NetworkStatus.shared.check,
        frequentPushesEnabled: @escaping () -> Bool,
        transport: @escaping Transport = LiveActivityPushSender.urlSession
    ) {
        self.endpoint = endpoint
        self.timeline = timeline
        self.now = now
        self.limits = limits
        self.isOnline = isOnline
        self.frequentPushesEnabled = frequentPushesEnabled
        self.transport = transport
    }

    var isConfigured: Bool { endpoint != nil }
    var isAvailable: Bool { endpoint != nil && token != nil && verified && isOnline() }

    func setToken(_ newToken: String?) {
        guard newToken != token else { return }
        cancel()
        token = newToken
        verified = false
        failures = 0
        shown = nil
        notBefore = .distantPast
        lastAttempt = .distantPast
    }

    func offer(_ state: State, leaving: Bool) {
        guard endpoint != nil else { return }
        waiting = (state, leaving || waiting?.leaving == true)
        tick()
    }

    func shownLocally(_ state: State) {
        guard endpoint != nil else { return }
        // Never cancel the first request: it is what proves the route works.
        if verified { cancel() }
        waiting = nil
        shown = (state, now())
    }

    func tick() {
        guard endpoint != nil, token != nil, inFlight == nil, isOnline() else { return }
        let current = now()
        guard current >= notBefore else { return }

        let priority: Int
        let state: State
        if let waiting, waiting.leaving || !verified || changed(waiting.state) {
            // "Not measuring" goes at once: the app may be suspended right after.
            let urgent = waiting.state.posture == .paused || waiting.state.posture == .backgroundOff
            let gap = frequentPushesEnabled() ? limits.minimumGap : limits.reducedMinimumGap
            guard urgent || current.timeIntervalSince(lastAttempt) >= gap else { return }
            state = waiting.state
            priority = changed(state) ? 10 : 5
        } else if let newest = waiting?.state ?? shown?.state, let shown,
                  current.timeIntervalSince(shown.at) >= limits.heartbeat {
            state = newest
            priority = 5
        } else {
            return
        }
        send(state, priority: priority)
    }

    private func changed(_ state: State) -> Bool {
        guard let shown else { return true }
        return shown.state.posture != state.posture || shown.state.species != state.species
    }

    private func send(_ state: State, priority: Int) {
        lastAttempt = now()
        waiting = (state, false)
        let started = generation
        inFlight = Task { [weak self] in
            await self?.withBackgroundTime {
                await self?.deliver(priority: priority, generation: started)
            }
        }
    }

    private func deliver(priority: Int, generation started: Int) async {
        for attempt in 1...2 {
            // The retry carries whatever is newest by then.
            guard started == generation, !Task.isCancelled,
                  let state = waiting?.state ?? shown?.state,
                  let token, let request = request(event: "update", priority: priority, token: token, state: state)
            else { break }
            let status = await perform(request, label: "update \(state.posture.rawValue) p\(priority)")
            guard started == generation else { return }
            switch status {
            case 200:
                verified = true
                failures = 0
                shown = (state, now())
                if waiting?.state == state { waiting = nil }
                inFlight = nil
                return
            case 410, 422:
                // APNs no longer knows this token. A rotated one arrives by itself.
                setToken(nil)
                return
            case 429:
                fail(backoff: limits.rateLimitBackoff)
                return
            case .some(400..<500):
                fail()
                return
            default:
                if attempt == 1 {
                    try? await Task.sleep(for: .seconds(limits.retryDelay))
                }
            }
        }
        guard started == generation else { return }
        fail()
    }

    private func fail(backoff: TimeInterval? = nil) {
        failures += 1
        let backoff = backoff ?? min(limits.failureBackoff * pow(2, Double(min(failures, 8) - 1)),
                                     limits.maximumFailureBackoff)
        verified = false
        notBefore = now().addingTimeInterval(backoff)
        inFlight = nil
    }

    func end(_ state: State) {
        guard let token, let request = request(event: "end", priority: 10, token: token, state: state) else {
            setToken(nil)
            return
        }
        setToken(nil)
        endTask = Task { [weak self] in
            await self?.withBackgroundTime {
                guard let self else { return }
                let status = await self.perform(request, label: "end")
                if status == nil || status! >= 500 {
                    try? await Task.sleep(for: .seconds(self.limits.retryDelay))
                    _ = await self.perform(request, label: "end retry")
                }
            }
        }
    }

    private func cancel() {
        generation += 1
        inFlight?.cancel()
        inFlight = nil
        waiting = nil
    }

    func flush() async {
        await inFlight?.value
        await endTask?.value
    }

    private func request(event: String, priority: Int, token: String, state: State) -> URLRequest? {
        guard let endpoint else { return nil }
        let current = now()
        let body = LiveActivityPushBody(
            token: token,
            environment: endpoint.environment.rawValue,
            event: event,
            priority: priority,
            timestamp: timeline.pushStamp(),
            state: .init(posture: state.posture.rawValue,
                         goodMinutes: state.goodMinutes,
                         species: state.species,
                         updatedAt: Int(current.timeIntervalSince1970),
                         validUntil: Int(current.addingTimeInterval(limits.deadline).timeIntervalSince1970)))
        var request = URLRequest(url: endpoint.url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: limits.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)
        return request
    }

    private func perform(_ request: URLRequest, label: String) async -> Int? {
        let start = Date()
        var status: Int?
        var failure = ""
        do {
            status = try await transport(request)
        } catch {
            failure = " error=\((error as NSError).code)"
        }
        TrackingLog.note("relay \(label) result=\(status.map(String.init) ?? "none")\(failure) "
            + "latency=\(Int(Date().timeIntervalSince(start) * 1000))ms")
        return status
    }

    private func withBackgroundTime(_ work: () async -> Void) async {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "posture-live-push") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        await work()
        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
    }

    /// No cookies, cache or stored credentials, and no waiting for a network.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static let urlSession: Transport = { request in
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return http.statusCode
    }
}

/// Whether there is any network path. Says nothing about the relay itself.
final class NetworkStatus: @unchecked Sendable {
    static let shared = NetworkStatus()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var online = true

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock { self.online = path.status != .unsatisfied }
        }
        monitor.start(queue: DispatchQueue(label: "sitwell.network-status"))
    }

    func check() -> Bool { lock.withLock { online } }
}
