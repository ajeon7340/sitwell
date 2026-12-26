import ActivityKit
import Foundation

/// The posture-session Live Activity contract, shared verbatim between the app target
/// (which starts/updates/ends the activity) and the widget extension (which renders it
/// in the Dynamic Island and on the Lock Screen). Both targets compile this same file —
/// ActivityKit matches activities by the attribute type's shape, so it must never drift.
struct PostureActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Posture: String, Codable, Hashable {
            case calibrating, upright, slouching, paused
            /// The app left the screen without Focus Sound, so nothing is being measured.
            case backgroundOff
            /// No upright baseline yet, and one is never taken while the app is in the background.
            case needsSetup
            /// Measuring off screen with no way to update the card, so it claims no posture.
            case inBackground
        }

        enum Accent { case green, orange, neutral, paused, outdated }

        func accent(isStale: Bool) -> Accent {
            if posture == .paused || posture == .backgroundOff { return .paused }
            if isStale { return .outdated }
            switch posture {
            case .upright: return .green
            case .slouching: return .orange
            default: return .neutral
            }
        }

        /// Same deadline as ActivityContent.staleDate, even if WidgetKit delays its stale render.
        var validUntil: Date?
        var updatedAt: Date?
        var posture: Posture
        /// Whole minutes of good posture accrued this session.
        var goodMinutes: Int
        /// Active companion species; stored in ContentState so switching companions
        /// updates the Lock Screen and Dynamic Island immediately mid-session.
        var species: String

        init(posture: Posture, goodMinutes: Int, species: String = Species.turtle.rawValue) {
            self.posture = posture
            self.goodMinutes = goodMinutes
            self.species = species
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
            validUntil = try container.decodeIfPresent(Date.self, forKey: .validUntil)
            posture = try container.decode(Posture.self, forKey: .posture)
            goodMinutes = try container.decode(Int.self, forKey: .goodMinutes)
            species = try container.decodeIfPresent(String.self, forKey: .species)
                ?? Species.turtle.rawValue
        }

        var avatar: Avatar { Avatar(species: Species(rawValue: species) ?? .turtle) }

        /// Compact pose asset bundled in `Widgets/Assets.xcassets` matching the active
        /// companion and current posture state.
        func livePoseImageName(isStale: Bool = false) -> String {
            let prefix = avatar.spritePrefix
            if isStale { return "\(prefix)LiveResting" }
            switch posture {
            case .upright, .calibrating, .needsSetup: return "\(prefix)LiveUpright"
            case .slouching: return "\(prefix)LiveSlouch"
            case .paused, .backgroundOff, .inBackground: return "\(prefix)LiveResting"
            }
        }
    }

    /// When the session began; fixed for the life of one activity (drives the live timer).
    var sessionStart: Date
    /// Initial companion species kept for compatibility and fallback.
    var species: String = Species.turtle.rawValue

    var avatar: Avatar { Avatar(species: Species(rawValue: species) ?? .turtle) }
}
