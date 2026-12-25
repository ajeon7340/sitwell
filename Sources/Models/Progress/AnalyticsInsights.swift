import Foundation

/// Calculations behind the Analytics summary. Each returns nothing when there is too
/// little tracking to say something fair.
enum AnalyticsInsights {
    /// Both periods need this much tracked time before they are compared.
    static let minimumComparedSeconds = 600.0

    enum Insight: Equatable {
        /// People usually start leaning after `after` seconds; checking in at `checkIn` may help.
        case checkIn(after: Double, checkIn: Double)
        /// The most upright day in the period, when it stands out from the average.
        case bestDay(date: Date, share: Double)
    }

    /// The period of equal length immediately before `days` (which is oldest first).
    static func previousPeriod(of days: [Date], calendar: Calendar = .current) -> [Date] {
        guard let first = days.first else { return [] }
        return (1...days.count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: first) }
    }

    /// Change in upright share against the previous equal period, in percentage points.
    static func uprightChange(days: [Date], log: [String: DayRecord],
                              calendar: Calendar = .current) -> Int? {
        func share(_ period: [Date]) -> Double? {
            let records = period.compactMap { log[DayKey.key(for: $0)] }
            let good = records.reduce(0) { $0 + $1.good }
            let total = records.reduce(0) { $0 + $1.good + $1.bad }
            // A week or more needs at least two real days, not one long sitting.
            let measuredDays = records.filter { $0.good + $0.bad >= DayRecord.minimumTracked }.count
            guard total >= minimumComparedSeconds, measuredDays >= (period.count >= 7 ? 2 : 1) else { return nil }
            return good / total
        }
        guard let current = share(days),
              let previous = share(previousPeriod(of: days, calendar: calendar)) else { return nil }
        // Compare the rounded figures a person would see.
        return Int((current * 100).rounded()) - Int((previous * 100).rounded())
    }

    /// At most two short observations from the person's own data.
    static func insights(days: [Date], log: [String: DayRecord]) -> [Insight] {
        var result: [Insight] = []
        let summary = PostureStats.advancedSummary(for: days, in: log)
        if summary.slouchRuns.count >= 5 && summary.averageTimeBeforeSlouch >= 120 {
            let after = summary.averageTimeBeforeSlouch
            result.append(.checkIn(after: after, checkIn: max(60, after - 180)))
        }
        let measured: [(date: Date, record: DayRecord)] = days.compactMap { date in
            guard let record = log[DayKey.key(for: date)],
                  record.good + record.bad >= DayRecord.minimumTracked else { return nil }
            return (date, record)
        }
        if measured.count >= 3, let best = measured.max(by: { $0.record.goodShare < $1.record.goodShare }) {
            let average = measured.reduce(0) { $0 + $1.record.goodShare } / Double(measured.count)
            // With a tie there is no single best day to name.
            let percent = { (record: DayRecord) in Int((record.goodShare * 100).rounded()) }
            let isAlone = measured.filter { percent($0.record) == percent(best.record) }.count == 1
            if isAlone && best.record.goodShare - average >= 0.05 {
                result.append(.bestDay(date: best.date, share: best.record.goodShare))
            }
        }
        return result
    }

    /// Every session worth showing, newest first.
    static func sessions(in log: [String: DayRecord]) -> [HeadMotionSession] {
        log.values.flatMap(\.headMotionSessions)
            .filter(\.isVisibleInAnalytics)
            .sorted { $0.startedAt > $1.startedAt }
    }
}
