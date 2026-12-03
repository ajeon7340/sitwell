import Foundation

/// What a friend sees about you, live: sitting tall, slouching, or away.
enum LiveStatus: String, Codable {
    case good, slouching, away

    var label: String {
        switch self {
        case .good: return "Sitting tall"
        case .slouching: return "Slouching"
        case .away: return "Away"
        }
    }
}

/// One person in the room — you or a friend. This is exactly what's published to the
/// CloudKit public database, so it holds nothing beyond what friends are meant to see.
struct FriendProfile: Codable, Identifiable, Hashable {
    /// The invite code. Doubles as the stable identity friends know you by.
    var id: String
    var name: String
    /// Their selected companion.
    var look: OtterLook
    var status: LiveStatus
    var statusAt: Date
    var goodMinutesToday: Int
    var streak: Int
    /// Whether this person shares slouch alerts (so friends know a heads-up may come).
    var sharesSlouchAlerts: Bool

    /// A status older than this is shown as away. The owner publishes a heartbeat every
    /// minute, so a friend who closes the app cannot remain "slouching" for many minutes.
    static let staleAfter: TimeInterval = 2 * 60

    func effectiveStatus(now: Date = Date()) -> LiveStatus {
        now.timeIntervalSince(statusAt) > Self.staleAfter ? .away : status
    }

    /// The pose a friend's otter takes, mirroring their real posture.
    func pose(now: Date = Date()) -> OtterPose {
        switch effectiveStatus(now: now) {
        case .good: return .upright
        case .slouching: return .slouch(0.7)
        case .away: return .resting
        }
    }
}

/// A ping from one friend to another, delivered as a push via a CloudKit subscription.
struct Nudge: Equatable {
    enum Kind: String, Codable {
        /// Sent while the friend is slouching: a corrective posture alert.
        case nudge
        /// Sent while they're sitting fine: a positive posture message.
        case watch
        /// Automatic heads-up that the sender has been slouching a while.
        case slouch
    }

    /// The kind a manual nudge should be, from what the friend is doing right now.
    static func kind(for friend: FriendProfile, now: Date = Date()) -> Kind {
        friend.effectiveStatus(now: now) == .slouching ? .nudge : .watch
    }
    let from: String
    let fromName: String
    let to: String
    let kind: Kind
}

/// Fixed report reasons keep abuse reports useful without collecting free-form text.
enum FriendReportReason: String, CaseIterable, Codable, Identifiable {
    case inappropriateName
    case abusiveNudges
    case unwantedContact
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .inappropriateName: return "Inappropriate name"
        case .abusiveNudges: return "Abusive nudges"
        case .unwantedContact: return "Unwanted contact"
        case .other: return "Other safety concern"
        }
    }
}

/// A compact local history of friend nudges. It records only the relationship event,
/// never posture history or motion data.
struct FriendActivity: Codable, Equatable, Identifiable {
    enum Direction: String, Codable {
        case sent
        case received
    }

    let id: UUID
    let date: Date
    let direction: Direction
    let fromName: String
    let toName: String
    let kind: Nudge.Kind

    var title: String {
        switch (direction, kind) {
        case (.sent, .nudge): return "You nudged \(toName)"
        case (.sent, .watch): return "You praised \(toName)"
        case (.sent, .slouch): return "You alerted \(toName)"
        case (.received, .nudge): return "\(fromName) nudged you"
        case (.received, .watch): return "\(fromName) praised your posture"
        case (.received, .slouch): return "\(fromName) sent a slouch alert"
        }
    }

    var detail: String {
        switch kind {
        case .nudge: return "A posture reminder was sent."
        case .watch: return "A little encouragement for sitting tall."
        case .slouch: return "A sustained slouch was noticed."
        }
    }

    var icon: String {
        switch kind {
        case .nudge: return "hand.point.up.left.fill"
        case .watch: return "hand.thumbsup.fill"
        case .slouch: return "bell.badge.fill"
        }
    }
}

enum SocialAvailability: Equatable {
    /// Friends is opt-in and can be disabled again by deleting Friends data.
    case disabled
    case checking
    case available
    /// No iCloud account on this device — friends need one to find each other.
    case noAccount
    /// iCloud is restricted (Screen Time, MDM) or temporarily unavailable.
    case unavailable(String)
}

enum InviteCode {
    /// No 0/O, 1/I/L — codes get read aloud and typed from screenshots.
    static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    static let length = 6

    static func generate() -> String {
        String((0..<length).map { _ in alphabet.randomElement()! })
    }

    /// Uppercases, strips spaces/dashes, and validates. Nil when it can't be a code.
    static func normalize(_ raw: String) -> String? {
        let cleaned = raw.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard cleaned.count == length, cleaned.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return cleaned
    }

    /// `sitwell://join/K7QF2M` → "K7QF2M".
    static func fromURL(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "sitwell" else { return nil }
        let parts = ([url.host] + url.pathComponents).compactMap { $0 }.filter { $0 != "/" }
        guard parts.first?.lowercased() == "join", parts.count >= 2 else { return nil }
        return normalize(parts[1])
    }

    static func url(for code: String) -> URL { URL(string: "sitwell://join/\(code)")! }
}
