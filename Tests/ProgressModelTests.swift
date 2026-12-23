import XCTest
@testable import Sitwell

final class DayRecordTests: XCTestCase {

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
}

