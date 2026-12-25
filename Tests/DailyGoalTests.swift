import XCTest
@testable import Sitwell

final class DailyGoalCalculationTests: XCTestCase {
    func testProgressUsesTheDaysOwnGoal() {
        let record = DayRecord(good: 45 * 60, uprightGoalMinutes: 90)
        XCTAssertEqual(record.goalMinutes, 90)
        XCTAssertEqual(record.dailyGoalProgress, 0.5)
        XCTAssertFalse(record.metDailyGoal)
        XCTAssertTrue(DayRecord(good: 15 * 60, uprightGoalMinutes: 15).metDailyGoal)
        XCTAssertFalse(DayRecord(good: 239 * 60, uprightGoalMinutes: 240).metDailyGoal)
        XCTAssertTrue(DayRecord(good: 240 * 60, uprightGoalMinutes: 240).metDailyGoal)
    }

    func testGoalStaysInRange() {
        XCTAssertEqual(DayRecord.clampedGoal(0), 15)
        XCTAssertEqual(DayRecord.clampedGoal(999), 240)
        XCTAssertEqual(DayRecord(uprightGoalMinutes: 0).goalMinutes, 15)
    }

    func testOldRecordAndSettingsDecodeAsSixtyMinutes() throws {
        let record = try JSONDecoder().decode(DayRecord.self, from: Data(#"{"good":3600,"bad":10}"#.utf8))
        XCTAssertEqual(record.goalMinutes, 60)
        XCTAssertTrue(record.metDailyGoal)

        let settings = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"sustainedSeconds":12}"#.utf8))
        XCTAssertEqual(settings.dailyUprightGoalMinutes, 60)
        XCTAssertEqual(settings.sustainedSeconds, 12)
    }

    func testOutOfRangeSavedGoalIsClamped() throws {
        let settings = try JSONDecoder().decode(PostureSettings.self,
                                                from: Data(#"{"dailyUprightGoalMinutes":5000}"#.utf8))
        XCTAssertEqual(settings.dailyUprightGoalMinutes, 240)
    }
}

final class CalendarRatioTests: XCTestCase {
    func testNormalDayIsUprightOverMeasuredTime() {
        let record = DayRecord(good: 42 * 60, bad: 13 * 60)
        XCTAssertEqual(record.activeSeconds, 55 * 60)
        XCTAssertEqual(record.uprightPercent, 76)
        XCTAssertEqual(record.uprightSummary, "42 of 55 min upright")
    }

    func testNothingMeasuredIsZeroPercent() {
        let record = DayRecord()
        XCTAssertEqual(record.activeSeconds, 0)
        XCTAssertEqual(record.goodShare, 0)
        XCTAssertEqual(record.uprightPercent, 0)
    }

    func testAllLeaningAndAllUpright() {
        let leaning = DayRecord(good: 0, bad: 20 * 60)
        XCTAssertEqual(leaning.uprightPercent, 0)
        XCTAssertEqual(leaning.uprightSummary, "0 of 20 min upright")
        let upright = DayRecord(good: 20 * 60, bad: 0)
        XCTAssertEqual(upright.uprightPercent, 100)
        XCTAssertEqual(upright.uprightSummary, "20 of 20 min upright")
    }

    func testUnderAMinuteIsGivenInSeconds() {
        XCTAssertEqual(DayRecord(good: 10, bad: 30).uprightSummary, "10 of 40 sec upright")
    }

    func testGoalDoesNotChangeTheRatio() {
        let short = DayRecord(good: 42 * 60, bad: 13 * 60, uprightGoalMinutes: 15)
        let long = DayRecord(good: 42 * 60, bad: 13 * 60, uprightGoalMinutes: 240)
        XCTAssertEqual(short.goodShare, long.goodShare)
        XCTAssertEqual(short.uprightSummary, long.uprightSummary)
    }
}

@MainActor
final class DailyGoalStoreTests: XCTestCase {
    private let cal = Calendar.current
    private var yesterday: Date { cal.date(byAdding: .day, value: -1, to: Date())! }
    private var twoDaysAgo: Date { cal.date(byAdding: .day, value: -2, to: Date())! }

    private func setGoal(_ minutes: Double, on store: AppStore) {
        var settings = store.settings
        settings.dailyUprightGoalMinutes = minutes
        store.updateSettings(settings)
    }

    func testChangingTheGoalLeavesPastDaysAsTheyWere() {
        let store = AppStore()
        setGoal(60, on: store)
        store.dailyLog = [
            DayKey.key(for: twoDaysAgo): DayRecord(good: 3600),   // saved without a goal
            DayKey.key(for: yesterday): DayRecord(good: 1800, uprightGoalMinutes: 60),
            DayKey.key(for: Date()): DayRecord(good: 1800, uprightGoalMinutes: 60),
        ]
        let streak = PostureStats.currentStreak(in: store.dailyLog)
        defer { store.dailyLog = [:]; setGoal(60, on: store) }

        let ratio = store.todayRecord.goodShare
        setGoal(30, on: store)
        XCTAssertEqual(store.todayRecord.goodShare, ratio)
        XCTAssertEqual(store.record(for: yesterday)?.goalMinutes, 60)
        XCTAssertEqual(store.record(for: yesterday)?.metDailyGoal, false)
        XCTAssertEqual(store.todayRecord.goalMinutes, 30)
        XCTAssertTrue(store.todayRecord.metDailyGoal)

        setGoal(120, on: store)
        XCTAssertEqual(store.record(for: twoDaysAgo)?.metDailyGoal, true)
        XCTAssertNil(store.dailyLog[DayKey.key(for: twoDaysAgo)]?.uprightGoalMinutes)
        XCTAssertEqual(store.todayRecord.goalMinutes, 120)
        XCTAssertFalse(store.todayRecord.metDailyGoal)
        XCTAssertEqual(PostureStats.currentStreak(in: store.dailyLog), streak)
    }

    func testUntrackedTodayUsesTheCurrentGoal() {
        let store = AppStore()
        store.dailyLog = [:]
        defer { setGoal(60, on: store) }
        setGoal(75, on: store)
        XCTAssertEqual(store.todayRecord.goalMinutes, 75)
        XCTAssertNil(store.record(for: Date()))
    }

    func testChosenGoalSurvivesRelaunch() {
        let store = AppStore()
        defer { setGoal(60, on: store); AppStore.saveQueue.sync {} }
        setGoal(105, on: store)
        AppStore.saveQueue.sync {}
        XCTAssertEqual(AppStore().settings.dailyUprightGoalMinutes, 105)
    }

    func testOldSavedStateLoads() {
        let key = "sitwell.state.v1"
        let old = #"{"game":{"credits":7},"displayName":"Sam","hasOnboarded":true,"settings":{"thresholdDegrees":12,"alertBanner":false,"sessionNotices":false,"notificationsEnabled":false,"alertSound":false},"dailyLog":{"2026-01-01":{"good":3600,"bad":60}}}"#
        AppStore.saveQueue.sync {}
        UserDefaults.standard.set(Data(old.utf8), forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }

        let store = AppStore()
        XCTAssertEqual(store.displayName, "Sam")
        XCTAssertEqual(store.settings.thresholdDegrees, 12)
        XCTAssertFalse(store.settings.alertBanner)
        XCTAssertFalse(store.settings.sessionNotices)
        XCTAssertTrue(store.settings.notificationsEnabled)
        XCTAssertTrue(store.settings.alertSound)
        XCTAssertEqual(store.settings.dailyUprightGoalMinutes, 60)
        XCTAssertEqual(store.dailyLog["2026-01-01"]?.goalMinutes, 60)
        XCTAssertEqual(store.dailyLog["2026-01-01"]?.metDailyGoal, true)
    }
}
