import XCTest
@testable import Sitwell

final class AnalyticsInsightsTests: XCTestCase {
    private let calendar = Calendar.current
    private var week: [Date] { PostureStats.lastDays(7, calendar: calendar) }

    private func log(_ entries: [(daysAgo: Int, record: DayRecord)]) -> [String: DayRecord] {
        Dictionary(uniqueKeysWithValues: entries.map {
            (DayKey.key(for: calendar.date(byAdding: .day, value: -$0.daysAgo, to: Date())!), $0.record)
        })
    }

    func testPreviousPeriodIsTheSameLengthJustBefore() {
        let previous = AnalyticsInsights.previousPeriod(of: week, calendar: calendar)
        XCTAssertEqual(previous.count, 7)
        XCTAssertEqual(previous, PostureStats.lastDays(14, calendar: calendar).prefix(7).map { $0 })
        XCTAssertTrue(AnalyticsInsights.previousPeriod(of: []).isEmpty)
    }

    func testChangeIsInPercentagePoints() {
        let data = log([(0, DayRecord(good: 800, bad: 200)), (1, DayRecord(good: 800, bad: 200)),
                        (7, DayRecord(good: 700, bad: 300)), (8, DayRecord(good: 700, bad: 300))])
        XCTAssertEqual(AnalyticsInsights.uprightChange(days: week, log: data, calendar: calendar), 10)
    }

    func testNoComparisonWithoutEnoughTracking() {
        let noPrevious = log([(0, DayRecord(good: 800, bad: 200)), (1, DayRecord(good: 800, bad: 200))])
        XCTAssertNil(AnalyticsInsights.uprightChange(days: week, log: noPrevious, calendar: calendar))
        let oneDayOnly = log([(0, DayRecord(good: 800, bad: 200)), (1, DayRecord(good: 800, bad: 200)),
                              (7, DayRecord(good: 3000, bad: 300))])
        XCTAssertNil(AnalyticsInsights.uprightChange(days: week, log: oneDayOnly, calendar: calendar))
        let tooShort = log([(0, DayRecord(good: 200, bad: 100)), (1, DayRecord(good: 200, bad: 0))])
        XCTAssertNil(AnalyticsInsights.uprightChange(days: PostureStats.lastDays(1), log: tooShort))
    }

    func testInsightsNeedEnoughData() {
        let thin = log([(0, DayRecord(good: 900, bad: 100, goodStreaks: [600], slouchStreaks: [60]))])
        XCTAssertTrue(AnalyticsInsights.insights(days: week, log: thin).isEmpty)
        XCTAssertTrue(AnalyticsInsights.insights(days: week, log: [:]).isEmpty)
    }

    func testCheckInAndBestDayComeFromTheData() {
        let runs = DayRecord(good: 500, bad: 500, goodStreaks: [360, 360, 360],
                             slouchStreaks: [30, 30, 30])
        var best = runs
        best.good = 900
        best.bad = 100
        let data = log([(0, runs), (1, runs), (2, best)])
        let insights = AnalyticsInsights.insights(days: week, log: data)
        XCTAssertEqual(insights.count, 2)
        XCTAssertEqual(insights.first, .checkIn(after: 360, checkIn: 180))
        guard case .bestDay(_, let share) = insights.last else { return XCTFail("expected best day") }
        XCTAssertEqual(share, 0.9, accuracy: 0.001)
    }

    func testTiedBestDaysAreNotNamed() {
        let high = DayRecord(good: 900, bad: 100), low = DayRecord(good: 200, bad: 800)
        let data = log([(0, high), (1, high), (2, low)])
        XCTAssertTrue(AnalyticsInsights.insights(days: week, log: data).isEmpty)
    }

    func testSessionsAreNewestFirstAndSkipAccidentalOnes() {
        let now = Date()
        func session(_ minutesAgo: Double, lasting: Double) -> HeadMotionSession {
            let start = now.addingTimeInterval(-minutesAgo * 60)
            return HeadMotionSession(startedAt: start, endedAt: start.addingTimeInterval(lasting),
                                     points: [.init(elapsed: 0, forwardDegrees: 1, lateralDegrees: 0)])
        }
        let old = session(3000, lasting: 120), new = session(10, lasting: 120), blip = session(5, lasting: 10)
        let data = log([(0, DayRecord(headMotionSessions: [blip, new])), (2, DayRecord(headMotionSessions: [old]))])
        XCTAssertEqual(AnalyticsInsights.sessions(in: data).map(\.id), [new.id, old.id])
    }
}
