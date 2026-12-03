import ActivityKit
import Foundation

/// The posture-session Live Activity contract, shared verbatim between the app target
/// (which starts/updates/ends the activity) and the widget extension (which renders it
/// in the Dynamic Island and on the Lock Screen). Both targets compile this same file —
/// ActivityKit matches activities by the attribute type's shape, so it must never drift.
struct PostureActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// True while the user is currently slouching — drives the island's color and copy.
        var isSlouching: Bool
        /// Whole minutes of good posture accrued this session.
        var goodMinutes: Int
        /// Advanced by the app's 1 Hz heartbeat. A keep-fresh signal: every tick pushes a new
        /// state, so a dropped/reordered color update self-heals within a second.
        var walkFrame: Int = 0
    }

    /// When the session began; fixed for the life of one activity (drives the live timer).
    var sessionStart: Date
    /// Your companion, so the island shows *yours*.
    var species: String = Species.turtle.rawValue

    var avatar: Avatar { Avatar(species: Species(rawValue: species) ?? .turtle) }
}
