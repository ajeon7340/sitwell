import Foundation
import SwiftUI

/// Friends, invites, and nudges. Owns the backend, keeps the local friend list, publishes
/// my profile (throttled), and enforces the rate limits that keep nudges kind.
@MainActor
final class SocialStore: ObservableObject {
    @Published private(set) var myCode: String
    @Published private(set) var friends: [FriendProfile] = []
    @Published private(set) var activities: [FriendActivity] = []
    @Published private(set) var availability: SocialAvailability = .checking
    @Published private(set) var isRefreshing = false
    @Published private(set) var isFriendsEnabled: Bool
    /// Short-lived feedback ("Nudge sent to Mina"), shown as a toast.
    @Published var toast: String?
    /// Set when a join link arrives, so the UI can confirm before joining.
    @Published var pendingJoinCode: String?
    /// Receive pushes when a friend has been slouching a while.
    @Published var receiveSlouchAlerts: Bool {
        didSet {
            defaults.set(receiveSlouchAlerts, forKey: Keys.receiveAlerts)
            Task { await ensureSubscriptions() }
        }
    }
    @Published private(set) var usingDemo: Bool

    /// Supplies my current profile (name, otter, posture) — set by `AppStore`.
    var currentProfile: (() -> FriendProfile)?

    private var backend: SocialBackend
    private let defaults = UserDefaults.standard
    private var friendCodes: [String] {
        didSet { defaults.set(friendCodes, forKey: Keys.friends) }
    }
    var nudgeCooldown: TimeInterval = 5 * 60
    /// When each friend was last nudged. Persisted, so relaunching can't skip a cooldown.
    private var lastNudge: [String: Date] = [:] {
        didSet {
            UserDefaults.standard.set(lastNudge.mapValues(\.timeIntervalSince1970), forKey: Keys.lastNudge)
        }
    }
    private var lastSlouchAlert: Date?
    private var lastPublish: Date?
    private var publishScheduled = false
    /// Whether this code has ever been published. Persisted: once friends may have the
    /// code, a publish conflict must never silently rotate it.
    private var profilePublished: Bool {
        get { defaults.bool(forKey: Keys.published) }
        set { defaults.set(newValue, forKey: Keys.published) }
    }
    /// Friends you removed. Their own link to your room still exists in CloudKit, so
    /// without this they'd be re-added on the next refresh. Cleared if you join them again.
    private var removedCodes: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.removed) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.removed) }
    }
    /// A block is stronger than removal: both updated clients suppress the relationship,
    /// and the blocked code cannot be rejoined accidentally.
    private var blockedCodes: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.blocked) ?? []) }
        set { defaults.set(Array(newValue), forKey: Keys.blocked) }
    }

    /// Per-friend nudge cooldown — enough to make a point, not enough to spam. Set from
    /// Settings (default 5 min) by `AppStore`.
    /// At most one "I've been slouching" heads-up per half hour.
    static let slouchAlertCooldown: TimeInterval = 30 * 60
    /// Minimum gap between profile writes; status changes inside it coalesce.
    static let publishInterval: TimeInterval = 20

    private enum Keys {
        static let code = "sitwell.social.code"
        static let friends = "sitwell.social.friends"
        static let receiveAlerts = "sitwell.social.receiveAlerts"
        static let demo = "sitwell.social.demo"
        static let published = "sitwell.social.published"
        static let enabled = "sitwell.social.enabled"
        static let removed = "sitwell.social.removed"
        static let blocked = "sitwell.social.blocked"
        static let realFriends = "sitwell.social.realFriends"
        static let lastNudge = "sitwell.social.lastNudge"
        static let activities = "sitwell.social.activities"
    }

    init() {
        let d = UserDefaults.standard
        let resolvedCode: String
        if let saved = d.string(forKey: Keys.code) {
            resolvedCode = saved
        } else {
            let fresh = InviteCode.generate()
            d.set(fresh, forKey: Keys.code)
            resolvedCode = fresh
        }
        myCode = resolvedCode
        // Friends is intentionally one-to-one for this release.
        let savedFriendCodes = d.stringArray(forKey: Keys.friends) ?? []
        friendCodes = Array(savedFriendCodes.prefix(1))
        if let enabled = d.object(forKey: Keys.enabled) as? Bool {
            isFriendsEnabled = enabled
        } else {
            // Preserve existing users, while new installs make the CloudKit feature opt-in.
            let enabled = d.bool(forKey: Keys.published) || !savedFriendCodes.isEmpty
            isFriendsEnabled = enabled
            d.set(enabled, forKey: Keys.enabled)
        }
        receiveSlouchAlerts = d.object(forKey: Keys.receiveAlerts) as? Bool ?? true
        let saved = d.dictionary(forKey: Keys.lastNudge) as? [String: Double] ?? [:]
        lastNudge = saved.mapValues(Date.init(timeIntervalSince1970:))
        if let data = d.data(forKey: Keys.activities),
           let savedActivities = try? JSONDecoder().decode([FriendActivity].self, from: data) {
            activities = savedActivities.sorted { $0.date > $1.date }
        }
        let demo = d.bool(forKey: Keys.demo)
        usingDemo = demo
        backend = demo ? DemoBackend(ownerCode: resolvedCode) : CloudKitBackend()
    }

    var inviteURL: URL { InviteCode.url(for: myCode) }

    var inviteMessage: String {
        "Sit with me on Sitwell. We'll see each other's posture and can nudge each other to sit up.\n\nTap \(inviteURL.absoluteString) or enter my code \(myCode)."
    }

    // MARK: Lifecycle

    func enableFriends() async {
        guard !isFriendsEnabled else {
            await start()
            return
        }
        isFriendsEnabled = true
        defaults.set(true, forKey: Keys.enabled)
        availability = .checking
        started = false
        await start()
    }

    /// Check iCloud, make sure my profile and push subscriptions exist, then refresh.
    /// Called on every app activation: the full setup once per launch (or until iCloud
    /// becomes available), then just a profile touch + refresh.
    func start() async {
        guard isFriendsEnabled else {
            availability = .disabled
            return
        }
        if started, availability == .available {
            profileChanged()
            if !subscriptionsReady { await ensureSubscriptions() }
            await refresh()
            return
        }
        availability = await backend.availability()
        guard availability == .available else { return }
        started = true
        await publishNow()
        await ensureSubscriptions()
        await refresh()
    }

    private var started = false

    func refresh() async {
        guard availability == .available, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            // Anyone who joined my room becomes my friend too.
            let incoming = try await backend.incomingLinks(to: myCode)
            let removed = removedCodes
            let candidates = Array(Set(friendCodes + incoming)).filter { $0 != myCode }
            let remoteBlocked = try await backend.blockedCodes(for: myCode, among: candidates)
            let blocked = blockedCodes.union(remoteBlocked)
            let linked = try await backend.linkedCodes(for: myCode, among: candidates)

            // A block is enforced in both directions. A removed incoming link remains
            // ignored locally unless the user explicitly joins that code again.
            friendCodes.removeAll { blocked.contains($0) || !linked.contains($0) }
            friends.removeAll { blocked.contains($0.id) || !linked.contains($0.id) }

            let newcomers = incoming.filter {
                !friendCodes.contains($0) && $0 != myCode && !removed.contains($0)
                    && !blocked.contains($0) && linked.contains($0)
            }
            if friendCodes.isEmpty, let firstNewcomer = newcomers.first {
                friendCodes = [firstNewcomer]
            }

            let codes = friendCodes
            let fetched = try await backend.profiles(codes: codes)
            // Read the list again after the await: a join or remove may have landed while
            // we were fetching. Keep the last known profile for anything not fetched.
            let previous = friends
            friends = friendCodes.compactMap { code in
                fetched.first { $0.id == code } ?? previous.first { $0.id == code }
            }
        } catch {
            // Keep the last known room on screen; a failed refresh isn't worth an alert.
        }
    }

    /// Push subscriptions (nudges, joins, slouch alerts). A failure isn't fatal but must
    /// not be forgotten: `start()` tries again on the next activation until it sticks.
    private var subscriptionsReady = false

    private func ensureSubscriptions() async {
        guard availability == .available else { return }
        do {
            try await backend.ensureSubscriptions(for: myCode, slouchAlerts: receiveSlouchAlerts)
            subscriptionsReady = true
        } catch {
            subscriptionsReady = false
        }
    }

    // MARK: Publishing my profile

    /// Something friends can see changed. Writes at most once per `publishInterval`;
    /// changes inside the window coalesce into one trailing write.
    func profileChanged() {
        guard availability == .available, !publishScheduled else { return }
        let wait = lastPublish.map { max(0, Self.publishInterval - Date().timeIntervalSince($0)) } ?? 0
        publishScheduled = true
        Task {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            publishScheduled = false
            await publishNow()
        }
    }

    private func publishNow() async {
        guard let me = currentProfile?() else { return }
        lastPublish = Date()
        do {
            try await backend.publish(withCode(me))
            profilePublished = true
        } catch SocialError.codeTaken where !profilePublished {
            // Six characters from 31 symbols collide about once in 900 million — but
            // if it happens, take a new code before anyone has been given this one.
            myCode = InviteCode.generate()
            defaults.set(myCode, forKey: Keys.code)
            try? await backend.publish(withCode(me))
        } catch {}
    }

    private func withCode(_ p: FriendProfile) -> FriendProfile {
        var p = p; p.id = myCode; return p
    }

    // MARK: Invites

    func handle(url: URL) {
        guard let code = InviteCode.fromURL(url) else { return }
        pendingJoinCode = code
    }

    /// Join a friend's room by code. Returns the friend on success.
    @discardableResult
    func join(code raw: String) async throws -> FriendProfile {
        guard let code = InviteCode.normalize(raw) else { throw SocialError.notFound }
        guard code != myCode else { throw SocialError.ownCode }
        guard !blockedCodes.contains(code) else { throw SocialError.blocked }
        if let existing = friendCodes.first, existing != code {
            throw SocialError.friendLimitReached
        }
        if !isFriendsEnabled { await enableFriends() }
        if availability != .available { availability = await backend.availability() }
        guard availability == .available else { throw SocialError.iCloudUnavailable }
        guard try await backend.blockedCodes(for: myCode, among: [code]).isEmpty else {
            throw SocialError.blocked
        }
        guard let friend = try await backend.profiles(codes: [code]).first else {
            throw SocialError.notFound
        }
        await publishNow()   // make sure they can see me when the "joined" push lands
        try await backend.link(from: myCode, myName: currentProfile?().name ?? "A friend", to: code)
        removedCodes.remove(code)
        friendCodes = [code]
        friends.removeAll { $0.id == code }
        friends.append(friend)
        Haptics.success()
        return friend
    }

    /// Look up who a code belongs to (for the join confirmation). nil if unknown/offline.
    func preview(code raw: String) async -> FriendProfile? {
        guard let code = InviteCode.normalize(raw), code != myCode else { return nil }
        guard !blockedCodes.contains(code) else { return nil }
        if availability != .available { availability = await backend.availability() }
        guard availability == .available else { return nil }
        guard (try? await backend.blockedCodes(for: myCode, among: [code]).isEmpty) == true else {
            return nil
        }
        return try? await backend.profiles(codes: [code]).first
    }

    func remove(_ friend: FriendProfile) {
        removedCodes.insert(friend.id)
        friendCodes.removeAll { $0 == friend.id }
        friends.removeAll { $0.id == friend.id }
        let me = myCode
        Task { try? await backend.unlink(me, friend.id) }
    }

    func block(_ friend: FriendProfile) async {
        blockedCodes.insert(friend.id)
        removedCodes.insert(friend.id)
        friendCodes.removeAll { $0 == friend.id }
        friends.removeAll { $0.id == friend.id }
        do {
            try await backend.block(myCode, friend.id)
            toast = "\(friend.name) was blocked."
        } catch {
            // Local enforcement is immediate even if iCloud is temporarily unavailable.
            toast = "\(friend.name) was blocked on this iPhone. iCloud will retry later."
        }
    }

    func report(_ friend: FriendProfile, reason: FriendReportReason) async {
        do {
            try await backend.report(from: myCode, about: friend.id, reason: reason)
            await block(friend)
            toast = "Report sent. \(friend.name) was blocked."
        } catch {
            await block(friend)
            toast = "\(friend.name) was blocked. The report couldn't be sent; try again when online."
        }
    }

    /// Deletes the optional CloudKit profile and relationships, clears local social data,
    /// and rotates the invite code so an old link cannot reconnect later.
    func deleteFriendsData() async {
        let related = Array(Set(friendCodes).union(removedCodes).union(blockedCodes))
        await backend.deleteFriendsData(for: myCode, relatedCodes: related)

        friendCodes = []
        friends = []
        activities = []
        removedCodes = []
        blockedCodes = []
        lastNudge = [:]
        defaults.removeObject(forKey: Keys.activities)
        defaults.removeObject(forKey: Keys.realFriends)
        profilePublished = false

        myCode = InviteCode.generate()
        defaults.set(myCode, forKey: Keys.code)
        isFriendsEnabled = false
        defaults.set(false, forKey: Keys.enabled)
        started = false
        subscriptionsReady = false
        availability = .disabled
        toast = "Friends data deleted."
    }

    // MARK: Nudges

    func canNudge(_ friend: FriendProfile, now: Date = Date()) -> Bool {
        guard let last = lastNudge[friend.id] else { return true }
        return now.timeIntervalSince(last) >= nudgeCooldown
    }

    /// Minutes until this friend can be nudged again (0 when ready).
    func nudgeCooldownMinutes(_ friend: FriendProfile, now: Date = Date()) -> Int {
        guard let last = lastNudge[friend.id] else { return 0 }
        let left = nudgeCooldown - now.timeIntervalSince(last)
        return left > 0 ? Int((left / 60).rounded(.up)) : 0
    }

    /// Send one status-aware friend notification per cooldown. Slouching gets a
    /// corrective heads-up; good posture gets a positive confirmation.
    func nudge(_ friend: FriendProfile) async {
        guard friend.effectiveStatus() != .away else {
            toast = "\(friend.name) isn't tracking right now."
            return
        }
        guard canNudge(friend) else {
            toast = "You nudged \(friend.name) recently. Try again in \(nudgeCooldownMinutes(friend)) min."
            return
        }
        lastNudge[friend.id] = Date()
        let kind = Nudge.kind(for: friend)
        do {
            let fromName = currentProfile?().name ?? "A friend"
            try await backend.send(Nudge(from: myCode, fromName: fromName,
                                         to: friend.id, kind: kind))
            recordActivity(FriendActivity(id: UUID(), date: Date(), direction: .sent,
                                          fromName: fromName, toName: friend.name, kind: kind))
            Haptics.tap()
            toast = kind == .nudge
                ? "\(friend.name) is slouching. Alert sent."
                : "\(friend.name) is sitting well. Encouragement sent."
        } catch {
            lastNudge[friend.id] = nil
            toast = "Couldn't send the nudge. Check your connection and try again."
        }
    }

    /// Record an incoming push as a local relationship event. The activity feed intentionally
    /// contains no posture history, and delivery is enough to make the event visible.
    func recordIncomingNudge(from code: String, fromName: String, kind: Nudge.Kind) {
        guard !blockedCodes.contains(code) else { return }
        let displayName = friends.first(where: { $0.id == code })?.name ?? fromName
        let toName = currentProfile?().name ?? "You"
        recordActivity(FriendActivity(id: UUID(), date: Date(), direction: .received,
                                      fromName: displayName, toName: toName, kind: kind))
    }

    private func recordActivity(_ activity: FriendActivity) {
        activities.insert(activity, at: 0)
        activities = Array(activities.prefix(20))
        if let data = try? JSONEncoder().encode(activities) {
            defaults.set(data, forKey: Keys.activities)
        }
    }

    /// Nudge back from a notification action, where only the sender's code is known.
    func nudge(code: String) async {
        guard !blockedCodes.contains(code) else { return }
        if let friend = friends.first(where: { $0.id == code }) {
            await nudge(friend)
        } else if let friend = try? await backend.profiles(codes: [code]).first {
            await nudge(friend)
        }
    }

    /// Tell every friend I've been slouching for a while. Rate-limited.
    func sendSlouchAlert(now: Date = Date()) {
        guard availability == .available, !friendCodes.isEmpty else { return }
        if let last = lastSlouchAlert, now.timeIntervalSince(last) < Self.slouchAlertCooldown { return }
        lastSlouchAlert = now
        let name = currentProfile?().name ?? "A friend"
        let me = myCode
        let codes = friendCodes
        Task {
            for code in codes {
                do {
                    try await backend.send(Nudge(from: me, fromName: name, to: code, kind: .slouch))
                    if let friend = friends.first(where: { $0.id == code }) {
                        recordActivity(FriendActivity(id: UUID(), date: Date(), direction: .sent,
                                                      fromName: name, toName: friend.name, kind: .slouch))
                    }
                } catch {
                    // An automatic alert is best-effort and remains rate-limited.
                }
            }
        }
    }

    #if DEBUG
    /// Simulate the exact incoming event used by a friend's corrective push. This records
    /// the Activity row and fires a local banner so the whole recipient flow can be tested.
    func debugReceiveIncomingNudge() {
        let friend = friends.first
        let code = friend?.id ?? "MINA42"
        let name = friend?.name ?? "Mina"
        recordIncomingNudge(from: code, fromName: name, kind: .nudge)
        NotificationManager.shared.fireDebugFriendNudge(fromName: name)
        toast = "Debug friend nudge received from \(name)."
    }
    #endif

    // MARK: Debug

    func setDemo(_ on: Bool) {
        guard on != usingDemo else { return }
        usingDemo = on
        defaults.set(on, forKey: Keys.demo)
        if on {
            isFriendsEnabled = true
            defaults.set(true, forKey: Keys.enabled)
        }
        backend = on ? DemoBackend(ownerCode: myCode) : CloudKitBackend()
        friends = []
        // Park the real list while the demo room is on, and bring it back after.
        if on {
            defaults.set(friendCodes, forKey: Keys.realFriends)
            friendCodes = Array(DemoBackend.demoCodes.prefix(1))
            let name = currentProfile?().name ?? "You"
            activities = [
                FriendActivity(id: UUID(), date: Date().addingTimeInterval(-420), direction: .received,
                               fromName: "Mina", toName: name, kind: .nudge),
                FriendActivity(id: UUID(), date: Date().addingTimeInterval(-930), direction: .sent,
                               fromName: name, toName: "Mina", kind: .watch)
            ]
            if let data = try? JSONEncoder().encode(activities) {
                defaults.set(data, forKey: Keys.activities)
            }
        } else {
            friendCodes = defaults.stringArray(forKey: Keys.realFriends) ?? []
            activities = []
            defaults.removeObject(forKey: Keys.activities)
        }
        started = false
        Task { await start() }
    }
}
