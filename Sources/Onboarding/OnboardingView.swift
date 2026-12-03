import SwiftUI

/// First launch has only two choices: name the turtle, then pick a nudge point.
struct OnboardingView: View {
    @EnvironmentObject var store: AppStore

    enum Step: Int, Comparable {
        case name, nudgePoint
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    @State private var step: Step = .name
    @State private var forward = true
    @State private var name = ""
    @State private var thresholdDegrees = PostureSettings().thresholdDegrees
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let turtleAccent = Theme.green

    var body: some View {
        ZStack {
            OnboardingBackground()
            Group {
                switch step {
                case .name: nameStep
                case .nudgePoint: nudgePointStep
                }
            }
            .transition(.asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
        }
        #if DEBUG
        .task { debugJump() }
        #endif
    }

    private func go(_ next: Step) {
        forward = next > step
        nameFocused = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
            step = next
        }
    }

    private func finish(requestNotifications: Bool) {
        var settings = store.settings
        settings.thresholdDegrees = thresholdDegrees
        store.updateSettings(settings)

        if requestNotifications {
            Task {
                _ = await NotificationManager.shared.requestAuthorization()
                store.completeOnboarding(name: trimmedName)
            }
        } else {
            store.notificationsDeclined = true
            store.completeOnboarding(name: trimmedName)
        }
    }

    // MARK: Chrome

    private func stepBar(_ index: Int, back: Step?) -> some View {
        HStack(spacing: 12) {
            if let back {
                Button { go(back) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: Theme.controlSize, height: Theme.controlSize)
                }
                .accessibilityLabel("Back")
            } else {
                Color.clear.frame(width: Theme.controlSize, height: Theme.controlSize)
            }

            HStack(spacing: 5) {
                ForEach(0..<2) { item in
                    Capsule()
                        .fill(item <= index ? turtleAccent : Theme.ink.opacity(0.12))
                        .frame(height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(index + 1) of 2")
            Color.clear.frame(width: Theme.controlSize, height: Theme.controlSize)
        }
        .padding(.horizontal, 8)
    }

    private func title(_ text: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SITWELL")
                .font(Theme.rounded(.caption, .heavy))
                .tracking(1.2)
                .foregroundStyle(turtleAccent)
            Text(text)
                .font(Theme.display(.largeTitle))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(Theme.rounded(.body))
                .foregroundStyle(Theme.subText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func continueButton(_ text: String, disabled: Bool = false,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text) }
            .buttonStyle(ChunkyButtonStyle())
            .disabled(disabled)
            .opacity(disabled ? 0.48 : 1)
            .padding(.horizontal, 20)
    }

    // MARK: 1. Name

    private var nameStep: some View {
        VStack(spacing: 0) {
            stepBar(0, back: nil)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    title("Name your turtle", "One upright hour graduates them.")

                    OtterView(avatar: Avatar(species: .turtle), pose: .upright)
                        .frame(width: 190, height: 190)
                        .frame(maxWidth: .infinity)
                        .background(Circle().fill(Theme.greenLight).frame(width: 212, height: 212))
                        .padding(.vertical, 8)

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("e.g. Moss", text: $name)
                            .font(Theme.rounded(.body, .medium))
                            .focused($nameFocused)
                            .textContentType(.nickname)
                            .accessibilityLabel("Your turtle's name")
                            .autocorrectionDisabled()
                            .submitLabel(.continue)
                            .onSubmit {
                                guard !trimmedName.isEmpty else { return }
                                go(.nudgePoint)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 50)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                                .stroke(Theme.hairline, lineWidth: 1))

                        Label("10% of Sitwell revenue is donated to help save turtles.", systemImage: "heart.fill")
                            .font(Theme.rounded(.caption, .semibold))
                            .foregroundStyle(Theme.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            continueButton("Continue", disabled: trimmedName.isEmpty) { go(.nudgePoint) }
                .padding(.bottom, 8)
        }
    }

    // MARK: 2. The one useful control

    private var nudgePointStep: some View {
        VStack(spacing: 0) {
            stepBar(1, back: .name)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    title("Set your nudge", "Wear AirPods, sit tall, then lean to test.")

                    OtterView(avatar: Avatar(species: .turtle), pose: .upright)
                        .frame(width: 150, height: 150)
                        .frame(maxWidth: .infinity)
                        .background(Circle().fill(Theme.greenLight).frame(width: 172, height: 172))
                        .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Label("Nudge at", systemImage: "bell.badge")
                                .font(Theme.rounded(.subheadline, .bold))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text("\(Int(thresholdDegrees))°")
                                .font(Theme.rounded(.headline, .heavy))
                                .foregroundStyle(turtleAccent)
                        }
                        Slider(value: $thresholdDegrees, in: 8...30, step: 1)
                            .tint(turtleAccent)
                        HStack {
                            Text("Sooner")
                            Spacer()
                            Text("Later")
                        }
                        .font(Theme.rounded(.caption2, .semibold))
                        .foregroundStyle(Theme.subText)
                    }
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1))

                    Text("Adjust anytime in Settings.")
                        .font(Theme.rounded(.footnote, .medium))
                        .foregroundStyle(Theme.subText)
                }
                .padding(20)
            }
            VStack(spacing: 5) {
                continueButton("Start") { finish(requestNotifications: true) }
                Button("Not now") { finish(requestNotifications: false) }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)
                    .frame(minHeight: 44)
            }
            .padding(.bottom, 8)
        }
    }

    #if DEBUG
    /// Screenshot affordance: SC_ONBOARD=name|threshold jumps to the requested step.
    private func debugJump() {
        switch ProcessInfo.processInfo.environment["SC_ONBOARD"] {
        case "threshold", "nudges": name = "Alex"; step = .nudgePoint
        case "name", "companion": step = .name
        default: break
        }
    }
    #endif
}

private struct OnboardingBackground: View {
    var body: some View {
        Theme.paper
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}
