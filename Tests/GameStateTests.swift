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

    func testTurtleCarePledgeIsEarnedOnceAfterOneGoodHour() {
        var g = GameState()
        XCTAssertFalse(g.earnTurtleCarePledgeIfEligible(dayKey: "2026-11-29", goodSeconds: 3_599))
        XCTAssertTrue(g.earnTurtleCarePledgeIfEligible(dayKey: "2026-11-29", goodSeconds: 3_600))
        XCTAssertTrue(g.hasTurtleCarePledge(for: "2026-11-29"))
        XCTAssertEqual(g.turtleCarePledgeCount, 1)
        XCTAssertFalse(g.earnTurtleCarePledgeIfEligible(dayKey: "2026-11-29", goodSeconds: 7_200))
    }

    func testOneGoodHourGraduatesNamedTurtleAndKeepsElapsedDays() {
        var g = GameState()
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let completed = calendar.date(byAdding: .day, value: 4, to: start)!

        // The name was chosen on Nov 1. One upright hour on Nov 5 graduates this turtle.
        g.nameActiveTurtle("Moss", at: start)
        XCTAssertTrue(g.earnTurtleCarePledgeIfEligible(dayKey: "2026-11-05", goodSeconds: 3_600))
        let grown = g.applyCarePledgeToActiveTurtle(dayKey: "2026-11-05", at: completed)

        XCTAssertNotNil(grown)
        XCTAssertTrue(g.activeTurtleName.isEmpty)
        XCTAssertEqual(g.grownTurtles.count, 1)
        XCTAssertEqual(g.grownTurtles[0].name, "Moss")
        XCTAssertEqual(g.grownTurtles[0].pledgeDays, 1)
        XCTAssertEqual(g.grownTurtles[0].daysToGrow, 5)
    }

    func testOldSavesWithLevelFieldsStillDecode() throws {
        // Saves written while levels existed carry a claimed-levels key; it's ignored.
        let old = #"{"credits":42,"totalGoodSeconds":900,"creditFraction":0.25,"claimedRewardLevelsValue":[2,3]}"#
        let g = try JSONDecoder().decode(GameState.self, from: Data(old.utf8))
        XCTAssertEqual(g.credits, 42)
        XCTAssertEqual(g.nextStarProgress, 0.25, accuracy: 0.001)
        XCTAssertEqual(g.turtleCarePledgeCount, 0)
    }
}
