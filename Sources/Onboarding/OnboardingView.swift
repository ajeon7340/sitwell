import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var nameFocused: Bool
    @State private var step: Step = .access
    @State private var access = DeviceAccess.current
    @State private var name = ""
    @State private var nudges = OnboardingNudges()
    @State private var wakeStart: Date?

    private enum Step {
        case access, wake, name, nudges

        var title: String {
            switch self {
            case .access: "Get ready to track"
            case .wake: "Meet your turtle"
            case .name: "Name your turtle"
            case .nudges: "Set your reminders"
            }
        }

        var subtitle: String {
            switch self {
            case .access: "Connect your AirPods and choose what to allow."
            case .wake: "Your turtle moves with you. Sit tall to help it stand up straight."
            case .name: "Pick a nickname or keep Moss. You can change it in Settings."
            case .nudges: "Choose how far you lean before a nudge and how often it repeats."
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var accessReady: Bool {
        access.isReady(notifications: store.notificationsAuthorized)
    }
    private var canAdvance: Bool { step != .access || accessReady }
    private var stepNumber: Int {
        switch step {
        case .access: 1
        case .wake: 2
        case .name: 3
        case .nudges: 4
        }
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                navigation
                GeometryReader { viewport in
                    let compact = viewport.size.height < 575
                    ScrollViewReader { reader in
                        ScrollView {
                            VStack(spacing: compact ? 12 : 20) {
                                heading
                                illustration(height: viewport.size.height, width: viewport.size.width)
                                switch step {
                                case .access:
                                    DeviceAccessControls(access: $access, inSettings: false)
                                case .wake:
                                    Label("Daily goal · 60 min upright", systemImage: "target")
                                        .font(Theme.rounded(.subheadline, .semibold))
                                        .foregroundStyle(Theme.leafInk)
                                        .padding(.horizontal, 16).padding(.vertical, 10)
                                        .background(Theme.greenLight, in: Capsule())
                                case .name:
                                    nameField.id("nickname")
                                case .nudges:
                                    nudgeSettings
                                }
                            }
                            .padding(.vertical, compact ? 6 : 14)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.interactively)
                        .onChange(of: viewport.size.height) { _, _ in
                            if nameFocused { reader.scrollTo("nickname", anchor: .bottom) }
                        }
                        .id(step)
                        .transition(.opacity)
                    }
                }
                Button(action: advance) {
                    Text(step == .nudges ? "Start using Sitwell" : step == .wake ? "Name my turtle" : "Continue")
                        .font(Theme.display(.headline))
                        .foregroundStyle(canAdvance ? Theme.card : Theme.subText)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(canAdvance ? Theme.ink : Theme.ink.opacity(0.09), in: tile)
                }
                .disabled(!canAdvance)
                .padding(.top, 12)
            }
            .padding(.horizontal, geometry.size.width < 390 ? 18 : 24)
            .padding(.bottom, geometry.safeAreaInsets.bottom > 0 ? 6 : 14)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .buttonStyle(OnboardingButtonStyle())
        #if DEBUG
        .task {
            switch ProcessInfo.processInfo.environment["SC_ONBOARD"] {
            case "wake": go(.wake)
            case "name", "companion", "otter": step = .name
            case "threshold", "nudges": name = "Alex"; step = .nudges
            default: break
            }
        }
        #endif
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    private func advance() {
        switch step {
        case .access:
            access = .current
            if accessReady { go(.wake) }
        case .wake: go(.name)
        case .name: go(.nudges)
        case .nudges:
            store.notificationsDeclined = store.notificationsAuthorized != true
            store.updateSettings(nudges.applying(to: store.settings))
            store.completeOnboarding(name: trimmedName)
        }
    }

    private func go(_ next: Step) {
        nameFocused = false
        if next == .wake { wakeStart = .now }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { step = next }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            if step != .access {
                Button {
                    go(step == .nudges ? .name : step == .name ? .wake : .access)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 52, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")
            } else {
                Color.clear.frame(width: 52, height: 44)
            }
            HStack(spacing: 5) {
                ForEach(1...4, id: \.self) { index in
                    Capsule().fill(index <= stepNumber ? Theme.green : Theme.ink.opacity(0.12))
                        .frame(height: 6)
                }
            }
            .frame(maxWidth: 222)
            .accessibilityElement()
            .accessibilityLabel("Step \(stepNumber) of 4")
            if step == .access && !accessReady {
                Button { go(.wake) } label: {
                    Text("Skip").font(Theme.rounded(.subheadline, .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .accessibilityHint("Finish setup later in Settings under Access & devices.")
            } else {
                Color.clear.frame(width: 52, height: 44)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var heading: some View {
        VStack(spacing: 6) {
            Text(step.title)
                .font(Theme.display(.title))
                .accessibilityAddTraits(.isHeader)
            Text(step.subtitle)
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.subText)
                .frame(maxWidth: 320)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    // Full, uncropped 800 × 720 sprites. The colored disc is a backdrop, never a mask.
    @ViewBuilder
    private func illustration(height: CGFloat, width: CGFloat) -> some View {
        let maximum = min(width * 0.90, 310)
        let reserved: CGFloat = step == .access ? 350 : step == .nudges ? 363 : 225
        let side = min(maximum, max(126, height - reserved))
        if !(step == .name && nameFocused && height < 380) {
            ZStack {
                Circle().fill(Theme.greenLight)
                switch step {
                case .access:
                    OtterView(pose: .resting, blinks: !reduceMotion)
                        .frame(width: side, height: side * 0.9)
                        .offset(y: -side * 0.073)
                case .wake, .name:
                    OtterView(pose: .upright, blinks: !reduceMotion,
                              action: step == .wake && wakeStart != nil ? .wake : nil,
                              actionStart: wakeStart ?? .distantPast)
                        .frame(width: side * 0.98, height: side * 0.882)
                        .task(id: wakeStart) {
                            guard step == .wake, wakeStart != nil else { return }
                            try? await Task.sleep(for: .seconds(OtterAction.wake.duration))
                            if !Task.isCancelled { wakeStart = nil }
                        }
                case .nudges:
                    let pose = nudges.angle.preview
                    Image(OtterSprite.name(Avatar(), "Posture", pose.frame))
                        .resizable()
                        .scaledToFit()
                        .frame(width: side, height: side * 0.9)
                        .offset(x: pose.x * side, y: pose.y * side)
                        .transaction { $0.animation = nil }
                }
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var nameField: some View {
        TextField("Moss", text: $name)
            .font(Theme.display(.title3))
            .focused($nameFocused)
            .textContentType(.nickname)
            .multilineTextAlignment(.center)
            .accessibilityLabel("Your turtle’s name (optional)")
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .onSubmit { go(.nudges) }
            .onChange(of: name) { _, value in
                if value.count > 20 { name = String(value.prefix(20)) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .background(Theme.card, in: tile)
            .overlay(tile.strokeBorder(nameFocused ? Theme.green : Theme.hairline, lineWidth: 1.5))
    }

    private var nudgeSettings: some View {
        VStack(spacing: 12) {
            options("Lean angle", OnboardingNudges.Angle.allCases,
                    selection: $nudges.angle) { ($0.label, "\($0.rawValue)°") }
            options("Repeat after", OnboardingNudges.Frequency.allCases,
                    selection: $nudges.frequency) { ($0.label, $0 == .grandma ? "1 min" : "\($0.rawValue) sec") }
        }
    }

    private func options<Option: Hashable>(_ title: String, _ choices: [Option], selection: Binding<Option>,
                                            labels: @escaping (Option) -> (String, String)) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.display(.subheadline)).accessibilityAddTraits(.isHeader)
            layout {
                ForEach(choices, id: \.self) { choice in
                    let selected = selection.wrappedValue == choice
                    let (label, value) = labels(choice)
                    Button {
                        if !selected { Haptics.tap() }
                        selection.wrappedValue = choice
                    } label: {
                        VStack(spacing: 3) {
                            Text(value).font(Theme.display(.headline)).monospacedDigit()
                            Text(label).font(Theme.rounded(.caption, .medium))
                        }
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selected ? Theme.leafInk : Theme.ink)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(selected ? Theme.greenLight : Theme.card, in: tile)
                        .overlay(tile.strokeBorder(selected ? Theme.green : Theme.hairline, lineWidth: selected ? 2 : 1))
                    }
                    .accessibilityLabel("\(label), \(value)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

private struct OnboardingButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
