import Foundation
import CloudKit

/// Where friends live. CloudKit in production; an in-memory demo room for the Simulator
/// and screenshots (Settings → Debug → Demo friends).
protocol SocialBackend {
    func availability() async -> SocialAvailability
    /// Save (create or overwrite) my profile. Throws `SocialError.codeTaken` if the code
    /// already belongs to someone else.
    func publish(_ me: FriendProfile) async throws
    func profiles(codes: [String]) async throws -> [FriendProfile]
    /// Record that `me` joined `friend`'s room, so they find me on their next refresh and
    /// get a "joined" push.
    func link(from me: String, myName: String, to friend: String) async throws
    /// Codes of everyone who has joined my room.
    func incomingLinks(to me: String) async throws -> [String]
    /// Existing relationships and blocks are deterministic records, so no new CloudKit
    /// indexes are needed to enforce them in both directions.
    func linkedCodes(for me: String, among candidates: [String]) async throws -> Set<String>
    func blockedCodes(for me: String, among candidates: [String]) async throws -> Set<String>
    func unlink(_ me: String, _ friend: String) async throws
    func block(_ me: String, _ friend: String) async throws
    func report(from me: String, about friend: String, reason: FriendReportReason) async throws
    func deleteFriendsData(for me: String, relatedCodes: [String]) async
    func send(_ nudge: Nudge) async throws
    /// Push subscriptions for nudges, slouch alerts, and joins. Idempotent.
    func ensureSubscriptions(for me: String, slouchAlerts: Bool) async throws
}

enum SocialError: LocalizedError {
    case codeTaken
    case notFound
    case ownCode
    case friendLimitReached
    case blocked
    case iCloudUnavailable

    var errorDescription: String? {
        switch self {
        case .codeTaken: return "That code is already taken."
        case .notFound: return "No one has that code. Check it with your friend and try again."
        case .ownCode: return "That's your own code. Send it to a friend instead."
        case .friendLimitReached: return "Sitwell currently supports one friend at a time. Remove your current friend before adding another."
        case .blocked: return "This connection is blocked. Delete Friends data to start over with a new invite code."
        case .iCloudUnavailable: return "Can't reach iCloud. Sign in to iCloud in Settings, or check your connection, then try again."
        }
    }
}

// MARK: - CloudKit

/// The public database, laid out so almost nothing needs a query:
///
///  - `Profile`  recordName `profile-<CODE>` — what friends see (FriendProfile fields).
///  - `Link`     recordName `link-<FROM>-<TO>` — "FROM joined TO's room". Queried by `to`.
///  - `Nudge`    auto id — fields `from`, `fromName`, `to`, `kind`. Never read back by the
///               app; it exists to fire the recipient's query subscription (the push).
///               Safety events reuse this existing schema: deterministic `block-*`
///               records use kind `block`, and reports use kind `report-<REASON>`.
///
/// Public records are world-readable but only their creator can modify them, so nobody
/// can overwrite your profile. Indexes to add in CloudKit Console (dev, then deploy to
/// prod): `recordName` QUERYABLE on Link and Nudge; `to` QUERYABLE on Link and Nudge;
/// `kind` QUERYABLE on Nudge.
struct CloudKitBackend: SocialBackend {
    static let containerID = "iCloud.ee.diem.sitwell"

    private var container: CKContainer { CKContainer(identifier: Self.containerID) }
    private var db: CKDatabase { container.publicCloudDatabase }

    func availability() async -> SocialAvailability {
        do {
            switch try await container.accountStatus() {
            case .available: return .available
            case .noAccount: return .noAccount
            case .restricted: return .unavailable("iCloud is restricted on this iPhone.")
            case .temporarilyUnavailable: return .unavailable("iCloud is temporarily unavailable. Try again in a minute.")
            case .couldNotDetermine: return .unavailable("Couldn't reach iCloud. Check your connection.")
            @unknown default: return .unavailable("Couldn't reach iCloud.")
            }
        } catch {
            return .unavailable("Couldn't reach iCloud. Check your connection.")
        }
    }

    private func profileID(_ code: String) -> CKRecord.ID { CKRecord.ID(recordName: "profile-\(code)") }
    private func linkID(_ from: String, _ to: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "link-\(from)-\(to)")
    }
    private func blockID(_ from: String, _ to: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "block-\(from)-\(to)")
    }

    func publish(_ me: FriendProfile) async throws {
        let record = CKRecord(recordType: "Profile", recordID: profileID(me.id))
        record["name"] = me.name
        record["look"] = (try? String(data: JSONEncoder().encode(me.look), encoding: .utf8)) ?? ""
        record["status"] = me.status.rawValue
        record["statusAt"] = me.statusAt
        record["goodToday"] = me.goodMinutesToday
        record["streak"] = me.streak
        record["sharesAlerts"] = me.sharesSlouchAlerts ? 1 : 0
        do {
            // .allKeys overwrites without a change-tag check: this device is the only
            // writer of its own profile.
            let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
            if case .failure(let error) = result.saveResults[record.recordID] { throw error }
        } catch let error as CKError where error.code == .permissionFailure {
            throw SocialError.codeTaken   // someone else created this profile id
        }
    }

    func profiles(codes: [String]) async throws -> [FriendProfile] {
        guard !codes.isEmpty else { return [] }
        let results = try await db.records(for: codes.map(profileID))
        return results.values.compactMap { try? $0.get() }.compactMap(Self.profile(from:))
    }

    static func profile(from r: CKRecord) -> FriendProfile? {
        let name = r.recordID.recordName
        guard name.hasPrefix("profile-") else { return nil }
        let look = (r["look"] as? String)
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(OtterLook.self, from: $0) } ?? OtterLook()
        return FriendProfile(
            id: String(name.dropFirst("profile-".count)),
            name: r["name"] as? String ?? "Friend",
            look: look,
            status: LiveStatus(rawValue: r["status"] as? String ?? "") ?? .away,
            statusAt: r["statusAt"] as? Date ?? .distantPast,
            goodMinutesToday: r["goodToday"] as? Int ?? 0,
            streak: r["streak"] as? Int ?? 0,
            sharesSlouchAlerts: (r["sharesAlerts"] as? Int ?? 0) != 0)
    }

    func link(from me: String, myName: String, to friend: String) async throws {
        let record = CKRecord(recordType: "Link", recordID: linkID(me, friend))
        record["from"] = me
        record["fromName"] = myName
        record["to"] = friend
        let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        if case .failure(let error) = result.saveResults[record.recordID] { throw error }
    }

    func incomingLinks(to me: String) async throws -> [String] {
        let query = CKQuery(recordType: "Link", predicate: NSPredicate(format: "to == %@", me))
        let (matches, _) = try await db.records(matching: query, desiredKeys: ["from"], resultsLimit: 200)
        return matches.compactMap { try? $0.1.get()["from"] as? String }
    }

    func linkedCodes(for me: String, among candidates: [String]) async throws -> Set<String> {
        var owners: [CKRecord.ID: String] = [:]
        for code in Set(candidates) where code != me {
            owners[linkID(me, code)] = code
            owners[linkID(code, me)] = code
        }
        guard !owners.isEmpty else { return [] }
        let results = try await db.records(for: Array(owners.keys))
        return Set(results.compactMap { id, result in
            guard case .success = result else { return nil }
            return owners[id]
        })
    }

    func blockedCodes(for me: String, among candidates: [String]) async throws -> Set<String> {
        var owners: [CKRecord.ID: String] = [:]
        for code in Set(candidates) where code != me {
            owners[blockID(me, code)] = code
            owners[blockID(code, me)] = code
        }
        guard !owners.isEmpty else { return [] }
        let results = try await db.records(for: Array(owners.keys))
        return Set(results.compactMap { id, result in
            guard case .success = result else { return nil }
            return owners[id]
        })
    }

    func unlink(_ me: String, _ friend: String) async throws {
        // Only my own outgoing link is deletable by me; theirs lapses when they remove me.
        _ = try? await db.modifyRecords(saving: [],
                                        deleting: [linkID(me, friend)])
    }

    func block(_ me: String, _ friend: String) async throws {
        // Reuse the deployed Nudge schema so this safety update does not require a new
        // production record type. Existing subscriptions only match explicit nudge kinds.
        let record = CKRecord(recordType: "Nudge", recordID: blockID(me, friend))
        record["from"] = me
        record["to"] = friend
        record["fromName"] = ""
        record["kind"] = "block"
        _ = try await db.save(record)
        try? await unlink(me, friend)
    }

    func report(from me: String, about friend: String, reason: FriendReportReason) async throws {
        let record = CKRecord(recordType: "Nudge")
        record["from"] = me
        record["to"] = friend
        record["fromName"] = ""
        record["kind"] = "report-\(reason.rawValue)"
        _ = try await db.save(record)
    }

    func deleteFriendsData(for me: String, relatedCodes: [String]) async {
        var ids: Set<CKRecord.ID> = [profileID(me)]
        for code in Set(relatedCodes) where code != me {
            // These are the records this user can own and therefore delete.
            ids.insert(linkID(me, code))
            ids.insert(blockID(me, code))
        }
        _ = try? await db.modifyRecords(saving: [], deleting: Array(ids))
        _ = try? await db.modifySubscriptions(
            saving: [],
            deleting: ["nudge-\(me)", "watch-\(me)", "joined-\(me)", "slouch-\(me)"])
    }

    func send(_ nudge: Nudge) async throws {
        let record = CKRecord(recordType: "Nudge")
        record["from"] = nudge.from
        record["fromName"] = nudge.fromName
        record["to"] = nudge.to
        record["kind"] = nudge.kind.rawValue
        _ = try await db.save(record)
    }

    func ensureSubscriptions(for me: String, slouchAlerts: Bool) async throws {
        func sub(_ id: String, _ type: String, _ predicate: NSPredicate,
                 title: String, body: String, category: String?) -> CKQuerySubscription {
            let s = CKQuerySubscription(recordType: type, predicate: predicate,
                                        subscriptionID: id, options: .firesOnRecordCreation)
            let info = CKSubscription.NotificationInfo()
            // Copy lives in Localizable.strings; `fromName` fills the %@.
            info.titleLocalizationKey = title
            info.titleLocalizationArgs = ["fromName"]
            info.alertLocalizationKey = body
            info.soundName = "default"
            info.desiredKeys = ["from", "fromName", "kind"]
            info.category = category
            s.notificationInfo = info
            return s
        }
        var save = [
            sub("nudge-\(me)", "Nudge", NSPredicate(format: "to == %@ AND kind == %@", me, "nudge"),
                title: "NUDGE_TITLE", body: "NUDGE_BODY", category: NotificationManager.friendCategory),
            sub("watch-\(me)", "Nudge", NSPredicate(format: "to == %@ AND kind == %@", me, "watch"),
                title: "WATCH_TITLE", body: "WATCH_BODY", category: NotificationManager.friendCategory),
            sub("joined-\(me)", "Link", NSPredicate(format: "to == %@", me),
                title: "JOINED_TITLE", body: "JOINED_BODY", category: NotificationManager.friendCategory),
        ]
        var delete: [CKSubscription.ID] = []
        if slouchAlerts {
            save.append(sub("slouch-\(me)", "Nudge", NSPredicate(format: "to == %@ AND kind == %@", me, "slouch"),
                            title: "SLOUCH_TITLE", body: "SLOUCH_BODY",
                            category: NotificationManager.slouchAlertCategory))
        } else {
            delete.append("slouch-\(me)")
        }
        _ = try await db.modifySubscriptions(saving: save, deleting: delete)
    }
}

// MARK: - Demo

/// A pretend room for the Simulator (which has no iCloud account by default) and for
/// screenshots: four friends whose posture drifts on its own. Nothing leaves the device.
final class DemoBackend: SocialBackend {
    private var people: [String: FriendProfile]
    private var links: Set<String> = []
    private var blocks: Set<String> = []

    init(ownerCode: String? = nil) {
        let now = Date()
        func p(_ code: String, _ name: String, _ look: OtterLook,
               _ status: LiveStatus, _ mins: Int, _ streak: Int) -> FriendProfile {
            FriendProfile(id: code, name: name, look: look, status: status,
                          statusAt: now, goodMinutesToday: mins, streak: streak,
                          sharesSlouchAlerts: true)
        }
        let list = [
            p("MINA42", "Mina", OtterLook(species: .otter),
              .good, 84, 6),
            p("JAYPK7", "Jay", OtterLook(species: .fox),
              .slouching, 23, 2),
            p("SORA9X", "Sora", OtterLook(species: .turtle),
              .good, 131, 12),
            p("DEV5QZ", "Dev", OtterLook(species: .otter),
              .away, 40, 0),
        ]
        people = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        if let ownerCode, let firstDemoCode = Self.demoCodes.first {
            links.insert("\(ownerCode)>\(firstDemoCode)")
        }
    }

    static let demoCodes = ["MINA42", "JAYPK7", "SORA9X", "DEV5QZ"]

    func availability() async -> SocialAvailability { .available }

    func publish(_ me: FriendProfile) async throws { people[me.id] = me }

    func profiles(codes: [String]) async throws -> [FriendProfile] {
        // Each refresh, the requested demo friend drifts so the room feels alive while
        // still obeying the same recent-heartbeat logic as the real backend.
        if let code = codes.first, var f = people[code], f.status != .away {
            f.status = Bool.random() ? .good : .slouching
            f.statusAt = Date()
            people[code] = f
        }
        return codes.compactMap { people[$0] }
    }

    func link(from me: String, myName: String, to friend: String) async throws {
        guard people[friend] != nil else { throw SocialError.notFound }
        links.insert("\(me)>\(friend)")
    }

    func incomingLinks(to me: String) async throws -> [String] { [] }

    func linkedCodes(for me: String, among candidates: [String]) async throws -> Set<String> {
        Set(candidates.filter { links.contains("\(me)>\($0)") || links.contains("\($0)>\(me)") })
    }

    func blockedCodes(for me: String, among candidates: [String]) async throws -> Set<String> {
        Set(candidates.filter { blocks.contains("\(me)>\($0)") || blocks.contains("\($0)>\(me)") })
    }

    func unlink(_ me: String, _ friend: String) async throws { links.remove("\(me)>\(friend)") }
    func block(_ me: String, _ friend: String) async throws {
        blocks.insert("\(me)>\(friend)")
        links.remove("\(me)>\(friend)")
    }
    func report(from me: String, about friend: String, reason: FriendReportReason) async throws {}
    func deleteFriendsData(for me: String, relatedCodes: [String]) async {
        people[me] = nil
        links = links.filter { !$0.hasPrefix("\(me)>") }
        blocks = blocks.filter { !$0.hasPrefix("\(me)>") }
    }
    func send(_ nudge: Nudge) async throws {}
    func ensureSubscriptions(for me: String, slouchAlerts: Bool) async throws {}
}
