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
                       "2 weeks free, then $20.00/year · Auto-renews")
        XCTAssertEqual(PremiumPlans.spokenTerms(trial: Length(.week, 2), price: "$20.00", period: Length(.year, 1)),
                       "2 weeks free, then $20.00 per year. Renews automatically.")
        XCTAssertEqual(PremiumPlans.buttonTitle(trial: Length(.week, 2), price: "$20.00", period: Length(.year, 1)),
                       "Start free trial")
    }

    /// Only yearly is meant to have a trial, but while the store still reports a monthly
    /// one, buying would start it, so the button and small print have to say so.
    func testAMonthlyTrialStillReportedIsWordedButNotTagged() {
        XCTAssertEqual(PremiumPlans.terms(trial: Length(.week, 2), price: "$1.99", period: Length(.month, 1)),
                       "2 weeks free, then $1.99/month · Auto-renews")
        XCTAssertEqual(PremiumPlans.buttonTitle(trial: Length(.week, 2), price: "$1.99", period: Length(.month, 1)),
                       "Start free trial")
    }

    func testNoTrialWordingNeverMentionsOne() {
        let period = Length(.month, 1)
        let terms = PremiumPlans.terms(trial: nil, price: "$1.99", period: period)
        let button = PremiumPlans.buttonTitle(trial: nil, price: "$1.99", period: period)
        XCTAssertEqual(terms, "$1.99/month · Auto-renews")
        XCTAssertEqual(button, "Subscribe for $1.99 per month")
        let spoken = PremiumPlans.spokenTerms(trial: nil, price: "$1.99", period: period)
        let details = PremiumPlans.details(trial: nil, price: "$1.99", period: period)
        for text in [terms, button, spoken] + details {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("free"))
            XCTAssertFalse(text.localizedCaseInsensitiveContains("trial"))
        }
    }

    func testDetailsNameTrialPriceRenewalCancellationAndAccount() {
        XCTAssertEqual(PremiumPlans.details(trial: Length(.week, 2), price: "$20.00", period: Length(.year, 1)), [
            "Free for 2 weeks, then $20.00 per year.",
            "Renews automatically until you cancel.",
            "Cancel at least 24 hours before the trial or period ends to avoid the next charge.",
            "To cancel, open Settings, tap your name, then Subscriptions.",
            "Payment is charged to your Apple Account.",
        ])
        let paid = PremiumPlans.details(trial: nil, price: "$1.99", period: Length(.month, 1))
        XCTAssertEqual(paid[0], "$1.99 per month.")
        XCTAssertEqual(paid[2], "Cancel at least 24 hours before the period ends to avoid the next charge.")
    }

    func testPriceSuffix() {
        XCTAssertEqual(Length(.year, 1).priceSuffix, "/year")
        XCTAssertEqual(Length(.month, 3).priceSuffix, " every 3 months")
    }

    func testFreeTrialTagIsOnlyForAnEligibleYearlyPlan() {
        func tags(yearly: Length?, monthly: Length?) -> [String?] {
            [("y", yearly), ("m", monthly)].map { id, trial in
                PremiumPlans.trialTag(for: PremiumPlans.Offer(
                    id: id, price: 2, displayPrice: "$1.99", perMonth: nil,
                    period: Length(.month, 1), trial: trial), yearlyID: "y")
            }
        }
        let yearlyTrial = Length(.week, 2), weeks = Length(.week, 2)
        XCTAssertEqual(tags(yearly: yearlyTrial, monthly: nil), ["Free trial", nil])
        // Not offered, or this account already used it.
        XCTAssertEqual(tags(yearly: nil, monthly: nil), [nil, nil])
        // The store has not caught up with the monthly offer's removal.
        XCTAssertEqual(tags(yearly: yearlyTrial, monthly: weeks), ["Free trial", nil])
        XCTAssertEqual(tags(yearly: nil, monthly: weeks), [nil, nil])
    }
}
