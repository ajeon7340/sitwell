import SwiftUI
import Foundation

/// The active companion and the companions who completed an upright hour.
struct TurtleGardenView: View {
    @EnvironmentObject private var store: AppStore
    @State private var nextName = ""
    @State private var selectedTurtle: GrownTurtle?
    @FocusState private var nameFocused: Bool

    private var activeName: String { store.game.activeTurtleName }
    private var todayGoodSeconds: TimeInterval { store.dailyLog[DayKey.key(for: Date())]?.good ?? 0 }
    private var activeProgress: Double {
        min(1, max(0, todayGoodSeconds / GameState.secondsPerTurtleCarePledge))
    }
    private var activeProgressText: String {
        let seconds = Int(todayGoodSeconds.rounded(.down))
        return "\(seconds / 60)m \(seconds % 60)s / 1h"
    }
    private var activeTurtleStatus: (text: String, color: Color) {
        guard store.isTrackingSession else { return ("Waiting for AirPods", Theme.subText) }
        switch store.status {
        case .good: return ("Sitting tall", Theme.green)
        case .slouching: return ("Time for a reset", Theme.warn)
        case .calibrating: return ("Calibrating", Theme.subText)
        case .unavailable: return ("Waiting for AirPods", Theme.subText)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ScreenHeader(title: "Companion Garden",
                                     subtitle: "\(store.game.grownTurtles.count) collected") { EmptyView() }

                        activeTurtleCard

                        if !activeName.isEmpty {
                            Text("Complete one measured upright hour today to graduate \(activeName).")
                                .font(Theme.rounded(.subheadline, .medium))
                                .foregroundStyle(Theme.subText)
                                .padding(.horizontal, 4)
                        }

                        if store.game.grownTurtles.isEmpty {
                            firstTurtlePlaceholder
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Collection")
                                    .font(Theme.display(.title2))
                                    .foregroundStyle(Theme.ink)
                                LazyVGrid(columns: [
                                    GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)
                                ], spacing: 12) {
                                    ForEach(Array(store.game.grownTurtles.enumerated()), id: \.element.id) { index, turtle in
                                        grownTurtleCard(turtle, number: store.game.grownTurtles.count - index)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 8)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { nextName = activeName.isEmpty ? suggestedName : activeName }
        .sheet(item: $selectedTurtle) { turtle in
            TurtleGraduationSheet(turtle: turtle)
                .environmentObject(store)
                .presentationDetents([.medium])
        }
    }

    private var suggestedName: String { store.displayName.isEmpty ? "Moss" : store.displayName }

    @ViewBuilder
    private var activeTurtleCard: some View {
        if activeName.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 14) {
                    companionPreview(avatar: store.look.avatar, size: 82)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Name your companion")
                            .font(Theme.display(.title3))
                            .foregroundStyle(Theme.ink)
                        Text("One upright hour graduates them.")
                            .font(Theme.rounded(.subheadline))
                            .foregroundStyle(Theme.subText)
                    }
                }
                HStack(spacing: 10) {
                    TextField("Companion name", text: $nextName)
                        .font(Theme.rounded(.body, .semibold))
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit(startNextTurtle)
                        .onChange(of: nextName) { _, value in
                            if value.count > 20 { nextName = String(value.prefix(20)) }
                        }
                        .padding(.horizontal, 13)
                        .frame(height: Theme.controlSize)
                        .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                    Button("Start") { startNextTurtle() }
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.card)
                        .frame(height: Theme.controlSize)
                        .padding(.horizontal, 16)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                        .disabled(nextName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .cardStyle(16)
        } else {
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 14) {
                    companionPreview(avatar: store.look.avatar, size: 96, live: true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(activeName)
                            .font(Theme.display(.title2))
                            .foregroundStyle(Theme.ink)
                        HStack(spacing: 5) {
                            Circle().fill(activeTurtleStatus.color).frame(width: 7, height: 7)
                            Text(activeTurtleStatus.text)
                                .font(Theme.rounded(.caption, .semibold))
                                .foregroundStyle(Theme.subText)
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.ink.opacity(0.08))
                                Capsule().fill(Theme.green)
                                    .frame(width: proxy.size.width * activeProgress)
                            }
                        }
                        .frame(height: 7)
                        .animation(.easeOut(duration: 0.15), value: activeProgress)
                        Text(activeProgressText)
                            .font(Theme.rounded(.caption2, .medium))
                            .foregroundStyle(Theme.subText)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
            }
            .cardStyle(16)
        }
    }

    private var firstTurtlePlaceholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your first companion")
                .font(Theme.display(.title3))
                .foregroundStyle(Theme.ink)
            Text("One measured upright hour graduates it.")
                .font(Theme.rounded(.subheadline))
                .foregroundStyle(Theme.subText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle(16)
    }

    private func grownTurtleCard(_ turtle: GrownTurtle, number: Int) -> some View {
        Button { selectedTurtle = turtle } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(String(format: "NO. %03d", number))
                        .font(Theme.rounded(.caption2, .heavy))
                        .tracking(0.6)
                        .foregroundStyle(Theme.green)
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.green)
                }
                companionPreview(avatar: turtle.avatar, size: 94)
                    .frame(maxWidth: .infinity)
                Text(turtle.name)
                    .font(Theme.display(.title3))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("Graduated in \(turtle.daysToGrow) \(turtle.daysToGrow == 1 ? "day" : "days")")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.green)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 194, alignment: .leading)
        .cardStyle(14)
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(turtle.avatar.species.name) number \(number), \(turtle.name), graduated in \(turtle.daysToGrow) days")
        .accessibilityHint("Shows \(turtle.name)'s graduation")
    }

    private func startNextTurtle() {
        store.nameNextTurtle(nextName)
        nextName = store.game.activeTurtleName
        nameFocused = false
    }

    private func companionPreview(avatar: Avatar, size: CGFloat, live: Bool = false) -> some View {
        let sleep = live ? store.connectionSleepStart : nil
        let wake = live ? store.connectionWakeStart : nil
        let action: OtterAction? = sleep != nil ? .sleep : (wake != nil ? .wake : nil)
        return ZStack(alignment: .bottom) {
            Circle().fill(Theme.greenLight)
            OtterView(avatar: avatar, pose: live ? store.otterPose : .upright, blinks: live,
                      action: action, actionStart: sleep ?? wake ?? .distantPast)
                .frame(width: size * 0.92, height: size * 0.82)
                .padding(.bottom, size * 0.04)
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

private struct TurtleGraduationSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let turtle: GrownTurtle
    @State private var name: String
    @State private var showPremium = false
    @FocusState private var nameFocused: Bool

    init(turtle: GrownTurtle) {
        self.turtle = turtle
        _name = State(initialValue: turtle.name)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shareText: String {
        "I graduated \(trimmedName.isEmpty ? turtle.name : trimmedName) in Sitwell in \(turtle.daysToGrow) \(turtle.daysToGrow == 1 ? "day" : "days")"
    }

    var body: some View {
        VStack(spacing: 14) {
            turtleBadge

            HStack(spacing: 8) {
                TextField("Companion name", text: $name)
                    .font(Theme.display(.title2))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit(saveName)
                    .frame(maxWidth: 220)
                Button(action: saveName) {
                    Image(systemName: "pencil")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.green)
                        .frame(width: 30, height: 30)
                        .background(Theme.greenLight, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(trimmedName.isEmpty || trimmedName == turtle.name)
                .accessibilityLabel("Save turtle name")
            }

            Text("Graduated in \(turtle.daysToGrow) \(turtle.daysToGrow == 1 ? "day" : "days")")
                .font(Theme.rounded(.subheadline, .semibold))
                .foregroundStyle(Theme.green)

            if store.premium.isPremiumActive {
                VStack(spacing: 5) {
                    Text("Your membership helps real turtles.")
                        .font(Theme.rounded(.headline, .bold))
                        .foregroundStyle(Theme.ink)
                    Text("Sitwell donates 10% of revenue to help save turtles.")
                        .font(Theme.rounded(.footnote, .medium))
                        .foregroundStyle(Theme.subText)
                        .multilineTextAlignment(.center)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Theme.greenLight, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            } else {
                VStack(spacing: 10) {
                    ShareLink(item: shareText, subject: Text("I graduated \(trimmedName.isEmpty ? turtle.name : trimmedName)!")) {
                        Label("Send to a friend", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ChunkyButtonStyle())

                    Button { showPremium = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "heart.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.green)
                                .frame(width: 34, height: 34)
                                .background(Theme.greenLight, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your good posture can reach the sea.")
                                    .font(Theme.rounded(.subheadline, .bold))
                                    .foregroundStyle(Theme.ink)
                                Text("Go Premium. 10% of revenue helps save turtles.")
                                    .font(Theme.rounded(.caption, .medium))
                                    .foregroundStyle(Theme.subText)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "water.waves")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Theme.coin)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                            .stroke(Theme.coin.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            Button("Done") { dismiss() }
                .font(Theme.rounded(.subheadline, .semibold))
                .foregroundStyle(Theme.subText)
                .frame(minHeight: 34)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(AppBackground())
        .sheet(isPresented: $showPremium) {
            PremiumSheet()
                .environmentObject(store)
                .presentationDetents([.large])
        }
    }

    private var turtleBadge: some View {
        ZStack {
            Circle().fill(Theme.greenLight).frame(width: 112, height: 112)
            OtterView(avatar: turtle.avatar, pose: .upright, blinks: false)
                .frame(width: 100, height: 90)
        }
        .accessibilityHidden(true)
    }

    private func saveName() {
        guard !trimmedName.isEmpty else { return }
        store.renameGraduatedTurtle(id: turtle.id, to: trimmedName)
        name = trimmedName
        nameFocused = false
    }
}
