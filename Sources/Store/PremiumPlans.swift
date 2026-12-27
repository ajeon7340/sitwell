import Foundation

/// The pure parts of the Premium page: which plan is selected, what yearly saves,
/// and how the trial and price are worded. Kept free of StoreKit types so they can be tested.
enum PremiumPlans {
    /// A length of time as the store describes it: a trial or a billing period.
    struct Length: Equatable {
        enum Unit: String { case day, week, month, year }
        var unit: Unit
        var count: Int

        init(_ unit: Unit, _ count: Int) {
            // The store may describe two weeks as 14 days.
            if unit == .day && count >= 7 && count % 7 == 0 {
                self.unit = .week
                self.count = count / 7
            } else {
                self.unit = unit
                self.count = count
            }
        }

        /// "2 weeks", "1 month".
        var text: String { "\(count) \(unit.rawValue)\(count == 1 ? "" : "s")" }
        /// "per year", "every 3 months".
        var perText: String { count == 1 ? "per \(unit.rawValue)" : "every \(text)" }
        /// The period written after a price: "/year", " every 3 months".
        var priceSuffix: String { count == 1 ? "/\(unit.rawValue)" : " every \(text)" }
    }

    /// One plan as the page shows it.
    struct Offer: Identifiable, Equatable {
        var id: String
        /// The billed amount, for comparing plans.
        var price: Decimal
        var displayPrice: String
        /// The same price split by twelve, for the yearly plan only.
        var perMonth: String?
        var period: Length
        /// The free trial this account can still start; nil means none is offered or it was used.
        var trial: Length?
    }

    /// Whole percent saved by paying yearly instead of twelve times monthly, rounded down
    /// so it is never overstated. Nil when a price is missing or there is no saving.
    static func savingPercent(monthly: Decimal?, yearly: Decimal?) -> Int? {
        guard let monthly, let yearly, monthly > 0, yearly > 0 else { return nil }
        let fullYear = monthly * 12
        var percent = (fullYear - yearly) / fullYear * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &percent, 0, .down)
        let value = NSDecimalNumber(decimal: rounded).intValue
        return value >= 1 ? value : nil
    }

    /// The person's choice if that plan is available, otherwise yearly, otherwise whatever loaded.
    static func selection(choice: String?, available: [String], preferred: String) -> String? {
        if let choice, available.contains(choice) { return choice }
        return available.contains(preferred) ? preferred : available.first
    }

    static func buttonTitle(trial: Length?, price: String, period: Length) -> String {
        trial == nil ? "Subscribe for \(price) \(period.perText)" : "Start free trial"
    }

    /// The one line under the button: the trial, what is billed, how often, and that it renews.
    static func terms(trial: Length?, price: String, period: Length) -> String {
        let billed = "\(price)\(period.priceSuffix) · Auto-renews"
        guard let trial else { return billed }
        return "\(trial.text) free, then \(billed)"
    }

    /// The same line for VoiceOver, without the slash and the dot.
    static func spokenTerms(trial: Length?, price: String, period: Length) -> String {
        let billed = "\(price) \(period.perText). Renews automatically."
        guard let trial else { return billed }
        return "\(trial.text) free, then \(billed)"
    }

    /// The full conditions behind the info button.
    static func details(trial: Length?, price: String, period: Length) -> [String] {
        let billed = "\(price) \(period.perText)"
        return [
            trial.map { "Free for \($0.text), then \(billed)." } ?? "\(billed).",
            "Renews automatically until you cancel.",
            "Cancel at least 24 hours before the \(trial == nil ? "period" : "trial or period") ends to avoid the next charge.",
            "To cancel, open Settings, tap your name, then Subscriptions.",
            "Payment is charged to your Apple Account.",
        ]
    }

    /// The tag on a plan card. Only yearly is offered with a trial, so only it is tagged,
    /// and only while this account can still start it. A monthly trial the store may still
    /// report is left untagged; the button and small print keep describing it.
    static func trialTag(for offer: Offer, yearlyID: String) -> String? {
        offer.id == yearlyID && offer.trial != nil ? "Free trial" : nil
    }
}
