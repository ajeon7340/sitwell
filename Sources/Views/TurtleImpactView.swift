import SwiftUI

/// Turtle Time records a personal milestone; Sitwell separately gives a share of revenue
/// to turtle conservation.
struct TurtleImpactView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var todayGoodSeconds: TimeInterval { store.todayGoodSeconds }
    private var progress: Double {
        min(1, max(0, todayGoodSeconds / GameState.secondsPerTurtleCarePledge))
    }
    private var completedToday: Bool {
        store.game.hasTurtleCarePledge(for: DayKey.key(for: Date()))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        hero
                        howItWorks
                        transparency
                    }
                    .padding(Theme.screenPadding)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Turtle Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Theme.greenLight.opacity(0.72))
                    .frame(width: 104, height: 104)
                Image(systemName: completedToday ? "checkmark.seal.fill" : "tortoise.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(Theme.green)
            }

            VStack(spacing: 5) {
                Text(completedToday ? "One companion graduated" : "Sit tall with your companion")
                    .font(Theme.display(.title2))
                    .foregroundStyle(Theme.ink)
                Text(completedToday
                     ? "You reached one measured upright hour today."
                     : "One measured upright hour graduates your companion.")
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(Theme.subText)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 7) {
                HStack {
                    Text("Today")
                        .font(Theme.rounded(.caption, .bold))
                        .foregroundStyle(Theme.subText)
                    Spacer()
                    Text(duration(todayGoodSeconds) + " / 1h")
                        .font(Theme.rounded(.caption, .heavy))
                        .monospacedDigit()
                        .foregroundStyle(completedToday ? Theme.green : Theme.ink)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.ink.opacity(0.08))
                        Capsule().fill(Theme.green)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 9)
                .accessibilityHidden(true)
            }
            .padding(12)
            .background(Theme.green.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        }
        .cardStyle(18)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Turtle Time. \(duration(todayGoodSeconds)) of one hour upright today.")
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One calm loop")
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.ink)
            impactStep(icon: "earbuds", title: "Track naturally",
                       detail: "Only measured upright time while tracking counts.")
            impactStep(icon: "clock.badge.checkmark", title: "One good hour",
                       detail: "One hour graduates your named companion.")
            impactStep(icon: "leaf.fill", title: "Meet them in your Garden",
                       detail: "The Garden keeps each companion’s name and graduation time.")
        }
        .cardStyle(16)
    }

    private var transparency: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.friend)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text("10% for turtle conservation")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text("Sitwell donates 10% of revenue. Turtle Time is your personal progress, not an individual donation receipt.")
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardStyle(14)
    }

    private func impactStep(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.green)
                .frame(width: 28, height: 28)
                .background(Theme.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
            }
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded(.down)))
        return "\(whole / 60)m \(whole % 60)s"
    }
}
