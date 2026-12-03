import Foundation

/// Pure, testable analytics over the per-day posture log. No view or storage concerns —
/// the calendar and any future trends screen derive everything from these functions.
enum PostureStats {

    struct AdvancedSummary: Equatable {
        var averageGoodRun: Double
        var averageSlouchRun: Double
        var longestGoodRun: Double
        var averageTimeBeforeSlouch: Double
        var goodRuns: [Double]
        var slouchRuns: [Double]
        var trackedSeconds: Double
        var slouchSeconds: Double
        var nudgeCount: Int
        var nudgeRecoverySeconds: [Double]
        var selfCorrections: Int
        var hasEnoughRunData: Bool { !goodRuns.isEmpty || !slouchRuns.isEmpty }
        var slouchEvents: Int { slouchRuns.count }
        var slouchShare: Double {
            trackedSeconds > 0 ? slouchSeconds / trackedSeconds : 0
        }
        var slouchesPerHour: Double {
            trackedSeconds > 0 ? Double(slouchEvents) / (trackedSeconds / 3600) : 0
        }
        var averageRecoverySeconds: Double {
            nudgeRecoverySeconds.isEmpty ? 0
                : nudgeRecoverySeconds.reduce(0, +) / Double(nudgeRecoverySeconds.count)
        }
        /// A nudge is useful when posture returns within two minutes.
        var nudgeEffectiveness: Double {
            guard nudgeCount > 0 else { return 0 }
            return Double(nudgeRecoverySeconds.filter { $0 <= 120 }.count) / Double(nudgeCount)
        }
        var selfCorrectionRate: Double {
            let resolvedRuns = selfCorrections + nudgeRecoverySeconds.count
            return resolvedRuns > 0 ? Double(selfCorrections) / Double(resolvedRuns) : 0
        }
    }

    /// Analyze continuous posture runs rather than only daily totals.
    static func advancedSummary(for dates: [Date], in log: [String: DayRecord]) -> AdvancedSummary {
        let records = dates.compactMap { log[DayKey.key(for: $0)] }
        let goodRuns = records.flatMap(\.goodStreaks).filter { $0 >= 2 }
        let slouchRuns = records.flatMap(\.slouchStreaks).filter { $0 >= 2 }
        let trackedSeconds = records.reduce(0) { $0 + $1.good + $1.bad }
        let slouchSeconds = records.reduce(0) { $0 + $1.bad }
        let nudgeCount = records.reduce(0) { $0 + $1.nudgeCount }
        let nudgeRecoverySeconds = records.flatMap(\.nudgeRecoverySeconds).filter { $0 >= 0 }
        let selfCorrections = records.reduce(0) { $0 + $1.selfCorrections }
        // A good run immediately followed by a slouch run is the closest durable
        // representation of "how long you usually stay upright before slipping".
        // DayRecord keeps the two sequences in transition order, so pair them before
        // averaging instead of treating every good run as a pre-slouch run.
        let beforeSlouchRuns = records.flatMap { record in
            zip(record.goodStreaks, record.slouchStreaks).map(\.0)
        }.filter { $0 >= 2 }
        let avgGood = goodRuns.isEmpty ? 0 : goodRuns.reduce(0, +) / Double(goodRuns.count)
        let avgSlouch = slouchRuns.isEmpty ? 0 : slouchRuns.reduce(0, +) / Double(slouchRuns.count)
        let avgBeforeSlouch = beforeSlouchRuns.isEmpty
            ? avgGood
            : beforeSlouchRuns.reduce(0, +) / Double(beforeSlouchRuns.count)
        return AdvancedSummary(averageGoodRun: avgGood,
                               averageSlouchRun: avgSlouch,
                               longestGoodRun: goodRuns.max() ?? 0,
                               averageTimeBeforeSlouch: avgBeforeSlouch,
                               goodRuns: goodRuns,
                               slouchRuns: slouchRuns,
                               trackedSeconds: trackedSeconds,
                               slouchSeconds: slouchSeconds,
                               nudgeCount: nudgeCount,
                               nudgeRecoverySeconds: nudgeRecoverySeconds,
                               selfCorrections: selfCorrections)
    }

    /// A rolling summary the UI can show at a glance.
    struct Summary: Equatable {
        var goodDays: Int          // days classified `.good`
        var slouchyDays: Int       // days classified `.bad`
        var trackedDays: Int       // days with any tracking at all
        var currentStreak: Int     // consecutive good days ending today (or yesterday)
        var bestStreak: Int        // longest consecutive good run ever
        var goodMinutes: Int       // total good-posture minutes across the window
        var slouchMinutes: Int     // total slouching minutes across the window
    }

    /// Consecutive `.good` days ending at `asOf`. Today only counts once it's a good day;
    /// until then we count from yesterday, so a rough first hour doesn't read as a broken
    /// streak. A `.bad` or untracked day before today breaks it.
    static func currentStreak(in log: [String: DayRecord],
                              asOf date: Date = Date(),
                              calendar: Calendar = .current) -> Int {
        var cursor = calendar.startOfDay(for: date)
        // Today is still in progress: only count it once it's already good.
        if log[DayKey.key(for: cursor)]?.kind != .good,
           let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) {
            cursor = yesterday
        }
        var streak = 0
        while let rec = log[DayKey.key(for: cursor)], rec.kind == .good {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    /// Longest run of consecutive `.good` calendar days anywhere in the log.
    static func bestStreak(in log: [String: DayRecord],
                           calendar: Calendar = .current) -> Int {
        let goodDays = log.compactMap { key, rec -> Date? in
            rec.kind == .good ? DayKey.formatter.date(from: key) : nil
        }
        .map { calendar.startOfDay(for: $0) }
        .sorted()

        guard !goodDays.isEmpty else { return 0 }

        var best = 1, run = 1
        for i in 1..<goodDays.count {
            let gap = calendar.dateComponents([.day], from: goodDays[i - 1], to: goodDays[i]).day ?? 0
            run = (gap == 1) ? run + 1 : 1
            best = max(best, run)
        }
        return best
    }

    /// Summarize the records for the days in `dates` (e.g. a month, or the last 30 days).
    static func summary(for dates: [Date],
                        in log: [String: DayRecord],
                        asOf date: Date = Date(),
                        calendar: Calendar = .current) -> Summary {
        var good = 0, bad = 0, tracked = 0
        var goodSec = 0.0, badSec = 0.0
        for d in dates {
            guard let rec = log[DayKey.key(for: d)] else { continue }
            switch rec.kind {
            case .good: good += 1
            case .bad: bad += 1
            case .neutral: break
            }
            if rec.good + rec.bad > 0 { tracked += 1 }
            goodSec += rec.good
            badSec += rec.bad
        }
        return Summary(goodDays: good, slouchyDays: bad, trackedDays: tracked,
                       currentStreak: currentStreak(in: log, asOf: date, calendar: calendar),
                       bestStreak: bestStreak(in: log, calendar: calendar),
                       goodMinutes: Int(goodSec / 60), slouchMinutes: Int(badSec / 60))
    }

    /// The last `count` calendar days ending at `date`, oldest first.
    static func lastDays(_ count: Int, asOf date: Date = Date(),
                         calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: date)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: -($0), to: today) }
            .reversed()
    }
}
