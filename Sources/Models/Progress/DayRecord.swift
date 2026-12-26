import Foundation

/// A compact, on-device trace of one posture session.  This is intentionally sampled
/// rather than storing AirPods' full 25–60 Hz stream: it makes a session readable as a
/// chart while keeping the user's local history small.
struct HeadMotionSession: Codable, Equatable, Identifiable {
    /// A trace needs enough context to describe a person's posture instead of an
    /// accidental reconnect or a quick pause. Shorter runs never become a saved session.
    static let minimumSavedDuration: TimeInterval = 60

    struct Point: Codable, Equatable, Identifiable {
        /// Seconds from the beginning of this session.
        let elapsed: TimeInterval
        /// Degrees away from the calibrated upright posture. Positive means farther
        /// forward/down; zero is the user's upright baseline.
        let forwardDegrees: Double
        /// Degrees tilted sideways from the calibrated upright posture. Negative is left,
        /// positive is right.
        let lateralDegrees: Double

        var id: TimeInterval { elapsed }
    }

    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    var points: [Point]
    /// Starts at two seconds and doubles when we compact a very long session.
    private var samplingInterval: TimeInterval

    init(id: UUID = UUID(), startedAt: Date = Date(), endedAt: Date? = nil,
         points: [Point] = [], samplingInterval: TimeInterval = 2) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.points = points
        self.samplingInterval = samplingInterval
    }

    /// Returns whether a chart point was retained. Callers use this to avoid publishing a
    /// new day record for sensor samples that are intentionally discarded between points.
    @discardableResult
    mutating func append(elapsed: TimeInterval, forwardDegrees: Double, lateralDegrees: Double) -> Bool {
        guard points.last.map({ elapsed - $0.elapsed >= samplingInterval }) ?? true else { return false }
        points.append(Point(elapsed: elapsed, forwardDegrees: forwardDegrees, lateralDegrees: lateralDegrees))

        // A session can run for hours on Premium.  Keep its whole shape, just at a lower
        // resolution, rather than retaining an unbounded sensor history.
        if points.count > 1_800 {
            points = points.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }
            samplingInterval *= 2
        }
        return true
    }

    /// Most points a finished session keeps once its day is over. A chart is drawn at
    /// phone width, so more than this adds size without adding detail.
    static let archivedPointLimit = 360

    /// A copy thinned to at most `archivedPointLimit` points, evenly spaced, always keeping
    /// the first and last point so the chart's time span is unchanged.
    func archived() -> HeadMotionSession {
        guard points.count > Self.archivedPointLimit else { return self }
        let step = Double(points.count - 1) / Double(Self.archivedPointLimit - 1)
        var kept: [Point] = []
        kept.reserveCapacity(Self.archivedPointLimit)
        for i in 0..<Self.archivedPointLimit {
            kept.append(points[Int((Double(i) * step).rounded())])
        }
        var copy = self
        copy.points = kept
        copy.samplingInterval = max(samplingInterval, step * samplingInterval)
        return copy
    }

    mutating func finish(at date: Date = Date()) {
        endedAt = date
    }

    var trackedDuration: TimeInterval {
        max(0, (endedAt ?? Date()).timeIntervalSince(startedAt))
    }

    /// Only completed, one-minute traces count as a browsable head-motion session.
    var qualifiesForSavedSession: Bool {
        endedAt != nil && trackedDuration >= Self.minimumSavedDuration && !points.isEmpty
    }

    /// A session is useful in the analytics UI as soon as it is running. It remains in
    /// the local history only once `qualifiesForSavedSession` is true after it ends.
    /// This separates immediate feedback from the one-minute persistence rule.
    var isVisibleInAnalytics: Bool {
        endedAt == nil || qualifiesForSavedSession
    }
}

/// Posture totals for a single calendar day, used by the calendar view.
struct DayRecord: Codable, Equatable {
    var good: Double = 0   // seconds of good posture
    var bad: Double = 0    // seconds of sustained slouching
    /// Completed continuous posture runs, used by Premium posture analysis.
    var goodStreaks: [Double] = []
    var slouchStreaks: [Double] = []
    /// Actionable coaching signals. A recovery is measured from the first delivered
    /// reminder in a slouch run until posture returns to good.
    var nudgeCount: Int = 0
    var nudgeRecoverySeconds: [Double] = []
    var selfCorrections: Int = 0
    /// Snapshot of the goal used that day, so changing today's preference never rewrites
    /// whether an older calendar day was completed.
    var uprightGoalMinutes: Double?
    /// Each tracking session started on this day, with its compact head-motion trace.
    var headMotionSessions: [HeadMotionSession] = []

    init(good: Double = 0, bad: Double = 0,
         goodStreaks: [Double] = [], slouchStreaks: [Double] = [],
         nudgeCount: Int = 0, nudgeRecoverySeconds: [Double] = [],
         selfCorrections: Int = 0, uprightGoalMinutes: Double? = nil,
         headMotionSessions: [HeadMotionSession] = []) {
        self.good = good
        self.bad = bad
        self.goodStreaks = goodStreaks
        self.slouchStreaks = slouchStreaks
        self.nudgeCount = nudgeCount
        self.nudgeRecoverySeconds = nudgeRecoverySeconds
        self.selfCorrections = selfCorrections
        self.uprightGoalMinutes = uprightGoalMinutes
        self.headMotionSessions = headMotionSessions
    }

    private enum CodingKeys: String, CodingKey {
        case good, bad, goodStreaks, slouchStreaks
        case nudgeCount, nudgeRecoverySeconds, selfCorrections
        case uprightGoalMinutes
        case headMotionSessions
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        good = try values.decodeIfPresent(Double.self, forKey: .good) ?? 0
        bad = try values.decodeIfPresent(Double.self, forKey: .bad) ?? 0
        // Older saves only had good/bad totals.
        goodStreaks = try values.decodeIfPresent([Double].self, forKey: .goodStreaks) ?? []
        slouchStreaks = try values.decodeIfPresent([Double].self, forKey: .slouchStreaks) ?? []
        nudgeCount = try values.decodeIfPresent(Int.self, forKey: .nudgeCount) ?? 0
        nudgeRecoverySeconds = try values.decodeIfPresent([Double].self, forKey: .nudgeRecoverySeconds) ?? []
        selfCorrections = try values.decodeIfPresent(Int.self, forKey: .selfCorrections) ?? 0
        uprightGoalMinutes = try values.decodeIfPresent(Double.self, forKey: .uprightGoalMinutes)
        headMotionSessions = try values.decodeIfPresent([HeadMotionSession].self, forKey: .headMotionSessions) ?? []
    }

    /// Day classification for coloring: neutral (too little tracking to judge), good, or bad.
    /// A day counts as good only when MORE than 50% of tracked time was good posture, and
    /// only once there's at least `minimumTracked` of it — ten seconds of AirPods shouldn't
    /// make or break a streak.
    enum Kind { case neutral, good, bad }
    static let minimumTracked: Double = 120
    var kind: Kind {
        let total = good + bad
        if total < Self.minimumTracked { return .neutral }
        return (good / total) > 0.5 ? .good : .bad
    }

    var goodShare: Double { activeSeconds > 0 ? good / activeSeconds : 0 }

    /// Time actually measured: upright plus leaning. Calibrating, paused and
    /// disconnected time is never recorded. This is the Calendar's denominator.
    var activeSeconds: Double { good + bad }
    var uprightPercent: Int { Int((goodShare * 100).rounded()) }

    /// "42 of 55 min upright". Under a minute of measuring is given in seconds.
    var uprightSummary: String {
        activeSeconds < 60
            ? "\(Int(good)) of \(Int(activeSeconds)) sec upright"
            : "\(Int((good / 60).rounded())) of \(Int((activeSeconds / 60).rounded())) min upright"
    }

    /// Goal for days saved without one, and for people who never changed it.
    static let defaultGoalMinutes = 60.0
    static let goalRange: ClosedRange<Double> = 15...240
    static let goalStep = 15.0
    static func clampedGoal(_ minutes: Double) -> Double {
        min(goalRange.upperBound, max(goalRange.lowerBound, minutes))
    }

    /// The goal that applied on this day. Never read from the current setting, so a
    /// later change can't rewrite whether this day was completed.
    var goalMinutes: Double { Self.clampedGoal(uprightGoalMinutes ?? Self.defaultGoalMinutes) }
    var dailyGoalProgress: Double { min(1, max(0, good / (goalMinutes * 60))) }
    var metDailyGoal: Bool { dailyGoalProgress >= 1 }

    func reachedUprightGoal(fallbackMinutes: Double) -> Bool {
        good >= max(1, uprightGoalMinutes ?? fallbackMinutes) * 60
    }
}

enum DayKey {
    /// Stable "yyyy-MM-dd" key in the user's current timezone.
    ///
    /// Pinned to Gregorian + en_US_POSIX so keys don't change meaning with the device's
    /// calendar/locale (a Buddhist-calendar device would otherwise write era-year keys like
    /// "2569-07-03", orphaning the whole history on a settings change). The timezone is
    /// `autoupdatingCurrent` so a user who travels keeps agreeing with the fresh
    /// `Calendar.current` day-boundary math in `PostureStats` — a cached `.current` zone
    /// would misfile hours around the mismatch and read streaks as broken.
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(for date: Date) -> String { formatter.string(from: date) }
}
