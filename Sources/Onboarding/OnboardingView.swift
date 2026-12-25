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
        case access, wake, name, nudges, posture

        var title: String {
            switch self {
            case .access: "Get ready to track"
            case .wake: "Meet your turtle"
            case .name: "Name your turtle"
            case .nudges: "Set your reminders"
            case .posture: "Set your upright posture"
            }
        }

        var subtitle: String {
            switch self {
            case .access: "Connect your AirPods and choose what to allow."
            case .wake: "Your turtle moves with you. Sit tall to help it stand up straight."
            case .name: "Pick a nickname or keep Moss. You can change it in Settings."
            case .nudges: "Choose how far you lean before a reminder and how often it repeats."
            case .posture: "Sitwell measures leaning from your own upright baseline. Sit comfortably tall and look ahead."
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var accessReady: Bool {
        access.isReady(notifications: store.notificationsAuthorized)
    }
    private var canAdvance: Bool { step != .access || accessReady }
    private var canStartGuidedBaseline: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return access.motion == .authorized && access.bluetoothDevice != nil
        #endif
    }
    private var stepNumber: Int {
        switch step {
        case .access: 1
        case .wake: 2
        case .name: 3
        case .nudges: 4
        case .posture: 5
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
                                    Label("Daily goal · \(Int(store.settings.dailyUprightGoalMinutes)) min upright", systemImage: "target")
                                        .font(Theme.rounded(.subheadline, .semibold))
                                        .foregroundStyle(Theme.leafInk)
                                        .padding(.horizontal, 16).padding(.vertical, 10)
                                        .background(Theme.greenLight, in: Capsule())
                                case .name:
                                    nameField.id("nickname")
                                case .nudges:
                                    nudgeSettings
                                case .posture:
                                    postureChecklist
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
                VStack(spacing: 6) {
                    Button(action: advance) {
                        Text(primaryButtonTitle)
                            .font(Theme.display(.headline))
                            .foregroundStyle(canAdvance ? Theme.card : Theme.subText)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(canAdvance ? Theme.ink : Theme.ink.opacity(0.09), in: tile)
                    }
                    .disabled(!canAdvance)
                    if step == .posture && canStartGuidedBaseline {
                        Button("Skip baseline for now") {
                            finishOnboarding(promptInitialCalibration: false)
                        }
                        .font(Theme.rounded(.subheadline, .semibold))
                        .foregroundStyle(Theme.subText)
                        .frame(minHeight: 38)
                    }
                }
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
        .task {
            await store.refreshNotificationState()
            access = .current
            #if DEBUG
            switch ProcessInfo.processInfo.environment["SC_ONBOARD"] {
            case "wake": go(.wake)
            case "name", "companion", "otter": step = .name
            case "threshold", "nudges": name = "Alex"; step = .nudges
            case "posture", "baseline": name = "Alex"; step = .posture
            default: break
            }
            #endif
        }
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    private var primaryButtonTitle: String {
        switch step {
        case .access: "Continue"
        case .wake: "Name my turtle"
        case .name: "Continue"
        case .nudges: "Continue"
        case .posture: canStartGuidedBaseline ? "Sit tall & set upright" : "Start using Sitwell"
        }
    }

    private func advance() {
        switch step {
        case .access:
            access = .current
            if accessReady { go(.wake) }
        case .wake: go(.name)
        case .name: go(.nudges)
        case .nudges:
            access = .current
            go(.posture)
        case .posture:
            finishOnboarding(promptInitialCalibration: canStartGuidedBaseline)
        }
    }

    private func finishOnboarding(promptInitialCalibration: Bool) {
        store.notificationsDeclined = store.notificationsAuthorized != true
        store.updateSettings(nudges.applying(to: store.settings))
        store.completeOnboarding(name: trimmedName, promptInitialCalibration: promptInitialCalibration)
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
                    let previous: Step = switch step {
                    case .posture: .nudges
                    case .nudges: .name
                    case .name: .wake
                    case .wake, .access: .access
                    }
                    go(previous)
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
                ForEach(1...5, id: \.self) { index in
                    Capsule().fill(index <= stepNumber ? Theme.green : Theme.ink.opacity(0.12))
                        .frame(height: 6)
                }
            }
            .frame(maxWidth: 222)
            .accessibilityElement()
            .accessibilityLabel("Step \(stepNumber) of 5")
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
        let reserved: CGFloat = switch step {
        case .access: 400
        case .nudges: 386
        case .posture: 350
        case .wake, .name: 225
        }
        let side = min(maximum, max(126, height - reserved))
        if !(step == .name && nameFocused && height < 380) {
            ZStack {
                Circle().fill(Theme.greenLight)
                switch step {
                case .access:
                    OtterView(pose: .resting, blinks: !reduceMotion)
                        .frame(width: side, height: side * 0.9)
                        .offset(y: -side * 0.073)
                case .wake, .name, .posture:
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
                    selection: $nudges.angle,
                    badge: { $0.isRecommended ? "Default" : nil }) { ($0.label, "\($0.rawValue)°") }
            options("Repeat after", OnboardingNudges.Frequency.allCases,
                    selection: $nudges.frequency) { ($0.label, $0 == .grandma ? "1 min" : "\($0.rawValue) sec") }
            Text("You can change reminders and your daily goal anytime in Settings.")
                .font(Theme.rounded(.footnote, .medium))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }

    private var postureChecklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            postureStepRow(
                icon: canStartGuidedBaseline ? "checkmark.circle.fill" : "airpods",
                tint: canStartGuidedBaseline ? Theme.green : Theme.leafInk,
                title: canStartGuidedBaseline ? "AirPods ready" : "Put in both AirPods",
                detail: canStartGuidedBaseline
                    ? "We'll run a quick 3-second countdown next."
                    : "Head motion starts as soon as both earbuds are in your ears."
            )
            postureStepRow(
                icon: "figure.stand",
                tint: Theme.leafInk,
                title: "Sit comfortably tall",
                detail: "Relax your shoulders and look straight ahead at your usual screen height."
            )
            postureStepRow(
                icon: "scope",
                tint: Theme.leafInk,
                title: "Update anytime",
                detail: "Changed chairs or desks? Tap Set upright on the Today screen."
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: tile)
        .overlay(tile.strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func postureStepRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(Theme.greenLight.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func options<Option: Hashable>(_ title: String, _ choices: [Option], selection: Binding<Option>,
                                           badge: @escaping (Option) -> String? = { _ in nil },
                                           labels: @escaping (Option) -> (String, String)) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.display(.subheadline)).accessibilityAddTraits(.isHeader)
            layout {
                ForEach(choices, id: \.self) { choice in
                    let selected = selection.wrappedValue == choice
                    let (label, value) = labels(choice)
                    let tag = badge(choice)
                    Button {
                        if !selected { Haptics.tap() }
                        selection.wrappedValue = choice
                    } label: {
                        VStack(spacing: 3) {
                            Text(value).font(Theme.display(.headline)).monospacedDigit()
                            Text(label).font(Theme.rounded(.caption, .medium))
                            if let tag {
                                Text(tag)
                                    .font(Theme.rounded(.caption2, .bold))
                                    .foregroundStyle(selected ? Theme.leafInk : Theme.subText)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selected ? Theme.leafInk : Theme.ink)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 68, maxHeight: .infinity)
                        .background(selected ? Theme.greenLight : Theme.card, in: tile)
                        .overlay(tile.strokeBorder(selected ? Theme.green : Theme.hairline, lineWidth: selected ? 2 : 1))
                    }
                    .accessibilityLabel("\(label), \(value)\(tag.map { ", \($0)" } ?? "")")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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
