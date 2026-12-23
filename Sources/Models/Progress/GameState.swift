import Foundation

// Preserve previously saved companion history when upgrading.
private struct GrownTurtle: Codable, Equatable {
    let id: UUID
    let name: String
    let startedAt: Date
    let completedAt: Date
    let pledgeDays: Int
    let species: Species?
}

/// Stars, and the record of time spent sitting well. There are no levels: sitting well
/// earns stars at one flat rate.
///
/// 1. `credits`          — spendable stars. Earned only during good posture. Never decrease
///                         except by spending; slouching simply earns nothing (no penalty).
/// 2. `totalGoodSeconds` — lifetime good-posture time. Monotonic.
struct GameState: Codable, Equatable {
    private struct ResidentVisit: Codable, Equatable {
        let residentID: UUID
        let uprightSeconds: TimeInterval
    }

    var credits: Int = 0
    var totalGoodSeconds: TimeInterval = 0

    /// Fractional stars accumulate so sub-star-per-tick earning isn't lost to rounding.
    var creditFraction: Double = 0

    // Read and round-trip legacy fields without advancing the retired game.
    private var turtleCarePledgeDays: [String] = []
    private var activeTurtleName = ""
    private var activeTurtleStartedAt: Date?
    /// Missing only on saves written before cumulative garden progress.
    private var gardenGoodSeconds: TimeInterval? = 0
    private var grownTurtles: [GrownTurtle] = []
    private var residentVisits: [String: ResidentVisit] = [:]

    /// One star every five minutes of good posture.
    static let secondsPerStar: TimeInterval = 5 * 60
    var companionName: String {
        let defaults = ["Moss", "Clover", "Pebble", "Fern"]
        return activeTurtleName.isEmpty ? defaults[grownTurtles.count % defaults.count] : activeTurtleName
    }

    private enum CodingKeys: String, CodingKey {
        case credits, totalGoodSeconds, creditFraction, turtleCarePledgeDays
        case activeTurtleName, activeTurtleStartedAt, gardenGoodSeconds, grownTurtles, residentVisits
    }

    init() {}

    /// Older saves may contain a name and graduation history without a cumulative counter.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        credits = try values.decodeIfPresent(Int.self, forKey: .credits) ?? 0
        totalGoodSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .totalGoodSeconds) ?? 0
        creditFraction = try values.decodeIfPresent(Double.self, forKey: .creditFraction) ?? 0
        turtleCarePledgeDays = try values.decodeIfPresent([String].self, forKey: .turtleCarePledgeDays) ?? []
        activeTurtleName = try values.decodeIfPresent(String.self, forKey: .activeTurtleName) ?? ""
        activeTurtleStartedAt = try values.decodeIfPresent(Date.self, forKey: .activeTurtleStartedAt)
        gardenGoodSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .gardenGoodSeconds)
        grownTurtles = try values.decodeIfPresent([GrownTurtle].self, forKey: .grownTurtles) ?? []
        residentVisits = try values.decodeIfPresent([String: ResidentVisit].self, forKey: .residentVisits) ?? [:]
    }

    mutating func nameActiveTurtle(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        activeTurtleName = String(name.prefix(20))
    }

    /// Progress 0…1 toward the next star.
    var nextStarProgress: Double { min(1, max(0, creditFraction)) }

    /// Good-posture seconds until the next star lands.
    var secondsToNextStar: TimeInterval { (1 - nextStarProgress) * Self.secondsPerStar }

    // MARK: Per-tick evolution (dt in seconds)

    mutating func tickGoodPosture(dt: TimeInterval) {
        totalGoodSeconds += dt
        creditFraction += dt / Self.secondsPerStar
        let whole = Int(creditFraction)
        if whole > 0 {
            credits += whole
            creditFraction -= Double(whole)
        }
    }

    /// Spend stars if affordable. Returns whether the purchase succeeded.
    mutating func spend(_ amount: Int) -> Bool {
        guard credits >= amount else { return false }
        credits -= amount
        return true
    }
}
