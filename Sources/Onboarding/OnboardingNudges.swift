import Foundation

struct OnboardingNudges {
    enum Angle: Int, CaseIterable {
        case human = 8, almostTurtle = 15, turtle = 30

        var label: String {
            switch self {
            case .human: "Slight"
            case .almostTurtle: "Balanced"
            case .turtle: "Deep"
            }
        }

        var isRecommended: Bool { self == .almostTurtle }

        // Center the visible silhouette, accounting for each drawing's transparent margins.
        var preview: (frame: Int, x: CGFloat, y: CGFloat) {
            switch self {
            case .human: (8, -0.011, -0.008)
            case .almostTurtle: (21, -0.046, -0.059)
            case .turtle: (40, -0.089, -0.146)
            }
        }
    }

    enum Frequency: Int, CaseIterable {
        case grandma = 60, partner = 30, mom = 5

        var label: String {
            switch self {
            case .grandma: "Gentle"
            case .partner: "Regular"
            case .mom: "Frequent"
            }
        }
    }

    /// Defaults to 15° (matching PostureSettings) so first-run alerts feel calm and reliable.
    var angle: Angle = .almostTurtle
    var frequency: Frequency = .partner

    func applying(to settings: PostureSettings) -> PostureSettings {
        var result = settings
        result.thresholdDegrees = Double(angle.rawValue)
        // Frequency controls repeat alerts. The hold before the first nudge stays independent.
        result.cooldownSeconds = TimeInterval(frequency.rawValue)
        return result
    }
}
