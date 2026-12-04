import Foundation

/// A companion added to the garden after one measured upright hour.
struct GrownTurtle: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    let startedAt: Date
    let completedAt: Date
    let pledgeDays: Int
    // Records written before companion selection contain no species.
    private let species: Species?

    var avatar: Avatar { Avatar(species: species ?? .turtle) }

    init(id: UUID = UUID(), name: String, startedAt: Date, completedAt: Date,
         pledgeDays: Int = 1, species: Species = .turtle) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.pledgeDays = pledgeDays
        self.species = species == .turtle ? nil : species
    }

    /// Inclusive calendar days: a turtle finished on the seventh consecutive day reads
    /// as seven days, not six elapsed midnights.
    var daysToGrow: Int {
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.startOfDay(for: startedAt)
        let end = calendar.startOfDay(for: completedAt)
        return max(1, (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1)
    }
}

/// Stars, and the record of time spent sitting well. There are no levels: sitting well
/// earns stars at one flat rate.
///
/// 1. `credits`          — spendable stars. Earned only during good posture. Never decrease
///                         except by spending; slouching simply earns nothing (no penalty).
/// 2. `totalGoodSeconds` — lifetime good-posture time. Monotonic.
struct GameState: Codable, Equatable {
    var credits: Int = 0
    var totalGoodSeconds: TimeInterval = 0

    /// Fractional stars accumulate so sub-star-per-tick earning isn't lost to rounding.
    var creditFraction: Double = 0

    /// Local record of days on which the person earned a turtle-care pledge. A pledge is
    /// deliberately not called a donation until Sitwell has a verified conservation
    /// partner and a fulfilment record for it.
    private(set) var turtleCarePledgeDays: [String] = []
    /// The turtle currently waiting for its one-hour graduation. It must have a
    /// user-chosen name before the daily measured-posture target can graduate it.
    private(set) var activeTurtleName = ""
    private(set) var activeTurtleStartedAt: Date?
    private(set) var activeTurtlePledgeDays: [String] = []
    private(set) var grownTurtles: [GrownTurtle] = []

    /// One star every five minutes of good posture.
    static let secondsPerStar: TimeInterval = 5 * 60
    /// One hour of measured upright time creates one daily turtle-care pledge.
    static let secondsPerTurtleCarePledge: TimeInterval = 60 * 60

    private enum CodingKeys: String, CodingKey {
        case credits, totalGoodSeconds, creditFraction, turtleCarePledgeDays
        case activeTurtleName, activeTurtleStartedAt, activeTurtlePledgeDays, grownTurtles
    }

    init(credits: Int = 0, totalGoodSeconds: TimeInterval = 0,
         creditFraction: Double = 0, turtleCarePledgeDays: [String] = [],
         activeTurtleName: String = "", activeTurtleStartedAt: Date? = nil,
         activeTurtlePledgeDays: [String] = [], grownTurtles: [GrownTurtle] = []) {
        self.credits = credits
        self.totalGoodSeconds = totalGoodSeconds
        self.creditFraction = creditFraction
        self.turtleCarePledgeDays = turtleCarePledgeDays
        self.activeTurtleName = activeTurtleName
        self.activeTurtleStartedAt = activeTurtleStartedAt
        self.activeTurtlePledgeDays = activeTurtlePledgeDays
        self.grownTurtles = grownTurtles
    }

    /// Migration-safe decoding: all saves made before Turtle Time simply begin with no
    /// pledges, rather than becoming unreadable when the feature ships.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        credits = try values.decodeIfPresent(Int.self, forKey: .credits) ?? 0
        totalGoodSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .totalGoodSeconds) ?? 0
        creditFraction = try values.decodeIfPresent(Double.self, forKey: .creditFraction) ?? 0
        turtleCarePledgeDays = try values.decodeIfPresent([String].self, forKey: .turtleCarePledgeDays) ?? []
        activeTurtleName = try values.decodeIfPresent(String.self, forKey: .activeTurtleName) ?? ""
        activeTurtleStartedAt = try values.decodeIfPresent(Date.self, forKey: .activeTurtleStartedAt)
        activeTurtlePledgeDays = try values.decodeIfPresent([String].self, forKey: .activeTurtlePledgeDays) ?? []
        grownTurtles = try values.decodeIfPresent([GrownTurtle].self, forKey: .grownTurtles) ?? []
    }

    var turtleCarePledgeCount: Int { turtleCarePledgeDays.count }

    func hasTurtleCarePledge(for dayKey: String) -> Bool {
        turtleCarePledgeDays.contains(dayKey)
    }

    /// Gives the in-progress turtle its required personal name. If a turtle has already
    /// graduated, the next name begins a fresh one-hour graduation cycle.
    mutating func nameActiveTurtle(_ rawName: String, at date: Date = Date()) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if activeTurtleName.isEmpty {
            activeTurtleStartedAt = date
            // Clear stale progress from the retired seven-day model when an old save is
            // given its first new turtle.
            activeTurtlePledgeDays = []
        }
        activeTurtleName = String(name.prefix(20))
    }

    /// Returns true exactly once for a calendar day when its measured upright time
    /// reaches the one-hour Turtle Time threshold.
    @discardableResult
    mutating func earnTurtleCarePledgeIfEligible(dayKey: String, goodSeconds: TimeInterval) -> Bool {
        guard goodSeconds >= Self.secondsPerTurtleCarePledge,
              !turtleCarePledgeDays.contains(dayKey) else { return false }
        turtleCarePledgeDays.append(dayKey)
        turtleCarePledgeDays.sort()
        return true
    }

    /// Graduates the currently named turtle after today's one-hour target lands. A local
    /// day can still graduate at most one turtle, which prevents a long session from
    /// creating duplicate entries while keeping the user-facing rule beautifully simple.
    @discardableResult
    mutating func applyCarePledgeToActiveTurtle(dayKey: String, at date: Date = Date(),
                                              species: Species = .turtle) -> GrownTurtle? {
        guard !activeTurtleName.isEmpty else { return nil }
        let startedAt = activeTurtleStartedAt ?? date
        let grown = GrownTurtle(name: activeTurtleName, startedAt: startedAt, completedAt: date,
                                pledgeDays: 1, species: species)
        grownTurtles.insert(grown, at: 0)
        activeTurtleName = ""
        activeTurtleStartedAt = nil
        activeTurtlePledgeDays = []
        return grown
    }

    /// Renaming a completed turtle changes only its collection label; graduation dates
    /// and the earned record remain untouched.
    mutating func renameGrownTurtle(id: UUID, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let index = grownTurtles.firstIndex(where: { $0.id == id }) else { return }
        grownTurtles[index].name = String(name.prefix(20))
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
