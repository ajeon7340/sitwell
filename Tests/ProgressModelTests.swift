import XCTest
@testable import Sitwell

final class DayRecordTests: XCTestCase {

    func testCalendarRoundsBothMinutesButUsesSecondsForPercent() {
        let record = DayRecord(good: 173, bad: 71)
        XCTAssertEqual(record.uprightSummary, "3 of 4 min upright")
        XCTAssertEqual(record.uprightPercent, 71)
        XCTAssertEqual(DayRecord(good: 29.9, bad: 60).uprightSummary, "0 of 1 min upright")
        XCTAssertEqual(DayRecord(good: 30, bad: 60).uprightSummary, "1 of 2 min upright")
        XCTAssertEqual(DayRecord(good: 30, bad: 29).uprightSummary, "30 of 59 sec upright")
        XCTAssertEqual(CalendarView.sessionDuration(173), "3m")
        XCTAssertEqual(CalendarView.sessionDuration(3599), "1h 0m")
    }

    @MainActor
    func testTodayKeepsSecondsPastAMinute() {
        XCTAssertEqual(HomeView.liveDuration(0), "0s")
        XCTAssertEqual(HomeView.liveDuration(59), "59s")
        XCTAssertEqual(HomeView.liveDuration(60), "1m 00s")
        XCTAssertEqual(HomeView.liveDuration(83), "1m 23s")
        XCTAssertEqual(HomeView.liveDuration(3599), "59m 59s")
        XCTAssertEqual(HomeView.liveDuration(3600), "1h 00m 00s")
        XCTAssertEqual(HomeView.liveDuration(45_296), "12h 34m 56s")
        XCTAssertEqual(HomeView.liveDuration(-1), "0s")
    }

    func testNeutralWhenNoData() {
        XCTAssertEqual(DayRecord().kind, .neutral)
    }

    func testGoodWhenMajorityGood() {
        XCTAssertEqual(DayRecord(good: 1800, bad: 200).kind, .good)
    }

    func testBadWhenMajorityBad() {
        XCTAssertEqual(DayRecord(good: 300, bad: 1200).kind, .bad)
    }

    func testExactlyHalfCountsAsBad() {
        // kind is good only when strictly MORE than 50% is good.
        XCTAssertEqual(DayRecord(good: 100, bad: 100).kind, .bad)
    }

    func testHeadMotionTraceOnlyRetainsItsSamplingInterval() {
        var session = HeadMotionSession(samplingInterval: 2)

        XCTAssertTrue(session.append(elapsed: 0, forwardDegrees: 3, lateralDegrees: 0))
        XCTAssertFalse(session.append(elapsed: 1.99, forwardDegrees: 4, lateralDegrees: 1))
        XCTAssertTrue(session.append(elapsed: 2, forwardDegrees: 5, lateralDegrees: -1))

        XCTAssertEqual(session.points.count, 2)
        XCTAssertEqual(session.points.map(\.elapsed), [0, 2])
    }

    func testPastDayTracesAreThinnedButTodayIsKept() {
        let points = (0..<1_800).map {
            HeadMotionSession.Point(elapsed: Double($0) * 2, forwardDegrees: Double($0 % 20), lateralDegrees: 0)
        }
        let session = HeadMotionSession(startedAt: Date(), endedAt: Date(), points: points)
        let today = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let yesterday = today.addingTimeInterval(-86_400)
        let log = [
            DayKey.key(for: today): DayRecord(good: 10, headMotionSessions: [session]),
            DayKey.key(for: yesterday): DayRecord(good: 20, headMotionSessions: [session]),
        ]
        let out = AppStore.compactingPastTraces(log, today: today)
        XCTAssertEqual(out[DayKey.key(for: today)]?.headMotionSessions.first?.points.count, 1_800)
        let old = out[DayKey.key(for: yesterday)]
        XCTAssertEqual(old?.good, 20)
        XCTAssertEqual(old?.headMotionSessions.first?.points.count, HeadMotionSession.archivedPointLimit)
        XCTAssertEqual(old?.headMotionSessions.first?.points.first?.elapsed, 0)
        XCTAssertEqual(old?.headMotionSessions.first?.points.last?.elapsed, 3_598)
    }

    func testHeadMotionTraceRetainsBothAxes() {
        var session = HeadMotionSession(samplingInterval: 2)
        _ = session.append(elapsed: 0, forwardDegrees: 6.5, lateralDegrees: -4.25)

        XCTAssertEqual(session.points.first?.forwardDegrees, 6.5)
        XCTAssertEqual(session.points.first?.lateralDegrees, -4.25)
    }

    func testHeadMotionSessionRequiresOneMinuteBeforeItIsSaved() {
        let start = Date(timeIntervalSinceReferenceDate: 10_000)
        let point = HeadMotionSession.Point(elapsed: 0, forwardDegrees: 2, lateralDegrees: 1)

        let short = HeadMotionSession(startedAt: start,
                                      endedAt: start.addingTimeInterval(59),
                                      points: [point])
        let qualifying = HeadMotionSession(startedAt: start,
                                           endedAt: start.addingTimeInterval(60),
                                           points: [point])

        XCTAssertFalse(short.qualifiesForSavedSession)
        XCTAssertTrue(qualifying.qualifiesForSavedSession)
        XCTAssertFalse(short.isVisibleInAnalytics)
        XCTAssertTrue(qualifying.isVisibleInAnalytics)
    }

    func testInProgressHeadMotionSessionIsVisibleBeforeItCanBeSaved() {
        let live = HeadMotionSession(startedAt: Date())

        XCTAssertFalse(live.qualifiesForSavedSession)
        XCTAssertTrue(live.isVisibleInAnalytics)
    }

    func testClosingAbandonedSessionsClosesQualifyingTracesAndDropsShortRemnants() {
        let start = Date(timeIntervalSinceReferenceDate: 50_000)
        let qualifyingOrphan = HeadMotionSession(
            startedAt: start,
            endedAt: nil,
            points: [
                .init(elapsed: 0, forwardDegrees: 2, lateralDegrees: 0),
                .init(elapsed: 180, forwardDegrees: 5, lateralDegrees: 1),
            ]
        )
        let shortOrphan = HeadMotionSession(
            startedAt: start.addingTimeInterval(300),
            endedAt: nil,
            points: [.init(elapsed: 20, forwardDegrees: 3, lateralDegrees: 0)]
        )
        let emptyOrphan = HeadMotionSession(
            startedAt: start.addingTimeInterval(400),
            endedAt: nil,
            points: []
        )
        let completed = HeadMotionSession(
            startedAt: start.addingTimeInterval(-600),
            endedAt: start.addingTimeInterval(-300),
            points: [.init(elapsed: 0, forwardDegrees: 1, lateralDegrees: 0)]
        )

        let key = DayKey.key(for: start)
        let cleaned = AppStore.closingAbandonedSessions([
            key: DayRecord(headMotionSessions: [completed, qualifyingOrphan, shortOrphan, emptyOrphan])
        ])

        XCTAssertTrue(cleaned.changed)
        let sessions = cleaned.log[key]?.headMotionSessions ?? []
        XCTAssertEqual(sessions.count, 2)
        XCTAssertTrue(sessions.allSatisfy { $0.endedAt != nil }, "No session may remain Tracking live after restart")
        XCTAssertEqual(sessions[0], completed)
        XCTAssertEqual(sessions[1].id, qualifyingOrphan.id)
        XCTAssertEqual(sessions[1].endedAt, start.addingTimeInterval(180))
        XCTAssertTrue(sessions[1].qualifiesForSavedSession)

        // Running again on an already-clean log is a no-op.
        let secondPass = AppStore.closingAbandonedSessions(cleaned.log)
        XCTAssertFalse(secondPass.changed)
    }
}

