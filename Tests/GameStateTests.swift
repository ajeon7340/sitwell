import XCTest
@testable import Sitwell

final class GameStateTests: XCTestCase {

    func testOneStarEveryFiveMinutesOfGoodPosture() {
        var g = GameState()
        for _ in 0..<(5 * 60) { g.tickGoodPosture(dt: 1) }
        XCTAssertEqual(g.totalGoodSeconds, 300, accuracy: 0.001)
        XCTAssertEqual(Double(g.credits) + g.creditFraction, 1, accuracy: 0.001)
        for _ in 0..<(55 * 60) { g.tickGoodPosture(dt: 1) }
        // Compare total accrual so float error in the 3600-step sum can't flip a boundary.
        XCTAssertEqual(Double(g.credits) + g.creditFraction, 12, accuracy: 0.001, "12 stars an hour")
    }

    func testSubStarFractionsAreCarriedAndReported() {
        var g = GameState()
        for _ in 0..<150 { g.tickGoodPosture(dt: 1) }   // half of five minutes
        XCTAssertEqual(g.credits, 0)
        XCTAssertEqual(g.nextStarProgress, 0.5, accuracy: 0.001)
        XCTAssertEqual(g.secondsToNextStar, 150, accuracy: 0.5)
    }

    func testSpendOnlySucceedsWhenAffordable() {
        var g = GameState()
        g.credits = 30
        XCTAssertFalse(g.spend(31))
        XCTAssertEqual(g.credits, 30)
        XCTAssertTrue(g.spend(30))
        XCTAssertEqual(g.credits, 0)
    }

    func testLegacyProgressAndNameSurviveUpgradeWithoutAdvancing() throws {
        let old = #"{"activeTurtleName":"Ripple","gardenGoodSeconds":800,"turtleCarePledgeDays":["2026-01-01"],"residentVisits":{"2026-01-01":{"residentID":"B5D981A2-1C5D-4D1B-A47A-6D041243AB16","uprightSeconds":54}}}"#
        var state = try JSONDecoder().decode(GameState.self, from: Data(old.utf8))
        state.tickGoodPosture(dt: 3601)
        let data = try JSONEncoder().encode(state)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(saved["gardenGoodSeconds"] as? Int, 800)
        XCTAssertEqual((saved["residentVisits"] as? [String: Any])?.count, 1)
        XCTAssertEqual(saved["turtleCarePledgeDays"] as? [String], ["2026-01-01"])
        XCTAssertEqual(try JSONDecoder().decode(GameState.self, from: data).companionName, "Ripple")
    }

    func testOldSavesWithLevelFieldsStillDecode() throws {
        let old = #"{"credits":42,"totalGoodSeconds":900,"creditFraction":0.25,"claimedRewardLevelsValue":[2,3]}"#
        let state = try JSONDecoder().decode(GameState.self, from: Data(old.utf8))
        XCTAssertEqual(state.credits, 42)
        XCTAssertEqual(state.nextStarProgress, 0.25, accuracy: 0.001)
        XCTAssertEqual(state.companionName, "Moss")
    }

    func testDailyGoalCountsOnlyUprightTime() {
        XCTAssertEqual(DayRecord(good: 1800, bad: 3600, uprightGoalMinutes: 20).dailyGoalProgress, 0.5)
        XCTAssertFalse(DayRecord(good: 3599).metDailyGoal)
        XCTAssertTrue(DayRecord(good: 3600).metDailyGoal)
    }

    func testProgressCapsAtOneHourWithoutDiscardingExtraTime() {
        let record = DayRecord(good: 7200)
        XCTAssertEqual(record.dailyGoalProgress, 1)
        XCTAssertEqual(record.good, 7200)
        XCTAssertEqual(DayRecord().dailyGoalProgress, 0)
    }

    func testNameSurvivesMultipleHours() {
        var state = GameState()
        state.nameActiveTurtle("Clover")
        state.tickGoodPosture(dt: 10800)
        XCTAssertEqual(state.companionName, "Clover")
    }
}
