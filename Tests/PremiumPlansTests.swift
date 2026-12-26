import XCTest
@testable import Sitwell

final class PremiumPlansTests: XCTestCase {
    private typealias Length = PremiumPlans.Length

    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }

    func testSavingIsYearlyAgainstTwelveMonthsRoundedDown() {
        XCTAssertEqual(PremiumPlans.savingPercent(monthly: decimal("1.99"), yearly: decimal("20.00")), 16)
        XCTAssertEqual(PremiumPlans.savingPercent(monthly: decimal("7700"), yearly: decimal("33000")), 64)
    }

    func testNoSavingOrMissingPriceHidesBadge() {
        XCTAssertNil(PremiumPlans.savingPercent(monthly: nil, yearly: 20))
        XCTAssertNil(PremiumPlans.savingPercent(monthly: 2, yearly: nil))
        XCTAssertNil(PremiumPlans.savingPercent(monthly: 0, yearly: 20))
        XCTAssertNil(PremiumPlans.savingPercent(monthly: 2, yearly: 24))
        XCTAssertNil(PremiumPlans.savingPercent(monthly: 2, yearly: 30))
        // Under one percent is not worth a badge.
        XCTAssertNil(PremiumPlans.savingPercent(monthly: 2, yearly: decimal("23.90")))
    }

    func testSelectionPrefersYearlyAndSurvivesMissingPlans() {
        let both = ["y", "m"]
        XCTAssertEqual(PremiumPlans.selection(choice: nil, available: both, preferred: "y"), "y")
        XCTAssertEqual(PremiumPlans.selection(choice: "m", available: both, preferred: "y"), "m")
        XCTAssertEqual(PremiumPlans.selection(choice: nil, available: ["m"], preferred: "y"), "m")
        XCTAssertEqual(PremiumPlans.selection(choice: "y", available: ["m"], preferred: "y"), "m")
        XCTAssertNil(PremiumPlans.selection(choice: "y", available: [], preferred: "y"))
    }

    func testLengthWording() {
        XCTAssertEqual(Length(.week, 2).text, "2 weeks")
        XCTAssertEqual(Length(.day, 14).text, "2 weeks")
        XCTAssertEqual(Length(.day, 3).text, "3 days")
        XCTAssertEqual(Length(.month, 1).text, "1 month")
        XCTAssertEqual(Length(.year, 1).perText, "per year")
        XCTAssertEqual(Length(.month, 3).perText, "every 3 months")
    }

    func testTrialWordingNamesLengthPriceAndRenewal() {
        XCTAssertEqual(PremiumPlans.terms(trial: Length(.week, 2), price: "$20.00", period: Length(.year, 1)),
                       "Free for 2 weeks, then $20.00 per year. Renews automatically until cancelled.")
        XCTAssertEqual(PremiumPlans.buttonTitle(trial: Length(.week, 2), price: "$20.00", period: Length(.year, 1)),
                       "Start free trial")
    }

    /// The plans have different trials: one month on yearly, two weeks on monthly.
    func testEachPlansTrialIsWordedInItsOwnLength() {
        XCTAssertEqual(PremiumPlans.terms(trial: Length(.month, 1), price: "$20.00", period: Length(.year, 1)),
                       "Free for 1 month, then $20.00 per year. Renews automatically until cancelled.")
        XCTAssertEqual(PremiumPlans.terms(trial: Length(.week, 2), price: "$1.99", period: Length(.month, 1)),
                       "Free for 2 weeks, then $1.99 per month. Renews automatically until cancelled.")
    }

    func testNoTrialWordingNeverMentionsOne() {
        let terms = PremiumPlans.terms(trial: nil, price: "$1.99", period: Length(.month, 1))
        let button = PremiumPlans.buttonTitle(trial: nil, price: "$1.99", period: Length(.month, 1))
        XCTAssertEqual(terms, "$1.99 per month. Renews automatically until cancelled.")
        XCTAssertEqual(button, "Subscribe for $1.99 per month")
        for text in [terms, button] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("free"))
            XCTAssertFalse(text.localizedCaseInsensitiveContains("trial"))
        }
    }
}
