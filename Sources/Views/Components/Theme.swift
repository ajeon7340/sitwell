import SwiftUI

/// Sitwell's visual language, taken from the otter pack: warm cream paper, otter browns,
/// sage, and soft shading. The illustrations do the talking; the chrome stays quiet.
///
/// Rules:
///  1. INK (deep otter brown) is the interactive color: buttons, selection, tabs.
///  2. SAGE means good posture; CLAY means slouching. Nothing else uses them.
///  3. HONEY means stars (the currency). LAKE BLUE means friends.
///  4. Text is SF Rounded at Dynamic Type sizes — no fixed point sizes for reading text.
///  5. Cards are flat cream, with light borders.
enum Theme {
    // MARK: Layout tokens
    // Cards, tiles, and controls share these values so each screen feels like one app.
    static let screenPadding: CGFloat = 16
    static let cardRadius: CGFloat = 18
    static let tileRadius: CGFloat = 12
    static let controlRadius: CGFloat = 12
    static let controlSize: CGFloat = 44

    /// Deep otter brown: primary text and interactive elements.
    static let ink = Color(hex: "4A382E")
    static let accent = ink
    /// Secondary text; 4.8:1 on paper.
    static let subText = Color(hex: "7A6657")
    /// Good posture (deepened from the pack's sage so it reads on cream).
    static let green = Color(hex: "6E8A5C")
    static let leafInk = Color(hex: "405C35")
    static let greenLight = Color(hex: "DCE4CF")
    /// Slouching: clay, from the pack's posture-warning squiggle.
    static let warn = Color(hex: "B8694B")
    static let warnLight = Color(hex: "F2DACD")
    static let danger = Color(hex: "B04F3E")
    /// Stars.
    static let coin = Color(hex: "B9822F")
    /// Darker shades for small text (WCAG 4.5:1 on paper and card). The base colors
    /// stay for icons, fills and bold headings, where 3:1 is enough.
    static let greenText = Color(hex: "566F47")
    static let coinText = Color(hex: "8C5A12")
    static let warnText = Color(hex: "9A5236")
    static let coinLight = Color(hex: "F3E2C2")
    /// Friends accent color.
    static let friend = Color(hex: "5F7E98")
    static let friendLight = Color(hex: "DDE6EE")
    static let friendEdge = Color(hex: "456279")
    static let warnEdge = Color(hex: "8E4E36")

    static let paper = Color(hex: "F6EFE4")
    static let card = Color(hex: "FFFBF5")
    static let hairline = Color(hex: "4A382E").opacity(0.08)

    static let bgGradient = LinearGradient(colors: [paper, paper], startPoint: .top, endPoint: .bottom)

    /// Character-specific tint used in onboarding while keeping Sitwell's shared palette.
    static func companionAccent(_ species: Species) -> Color {
        switch species {
        case .turtle: return green
        case .otter: return friend
        case .fox: return warn
        }
    }

    static func companionWash(_ species: Species) -> Color {
        companionAccent(species).opacity(0.10)
    }

    static func statusColor(_ s: LiveStatus) -> Color {
        switch s {
        case .good: return green
        case .slouching: return warn
        case .away: return subText
        }
    }

    // MARK: Type

    /// Titles and big numbers.
    static func display(_ style: Font.TextStyle = .title) -> Font {
        .system(style, design: .rounded).weight(.bold)
    }

    static func rounded(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .rounded).weight(weight)
    }
}

private struct CompanionTintKey: EnvironmentKey {
    static let defaultValue = Theme.green
}

extension EnvironmentValues {
    var companionTint: Color {
        get { self[CompanionTintKey.self] }
        set { self[CompanionTintKey.self] = newValue }
    }
}

/// Full-screen paper background used on every tab.  The companion drawings are softly
/// hand-painted, so the app surface carries a nearly invisible fixed paper grain rather
/// than a clinical flat white field.
struct AppBackground: View {
    @Environment(\.companionTint) private var companionTint

    var body: some View {
        ZStack {
            Theme.bgGradient
            LinearGradient(colors: [companionTint.opacity(0.10), .clear],
                           startPoint: .top, endPoint: .center)
            PaperGrain()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Deterministic, extremely low-contrast fibers: texture without animation, noise, or
/// a performance cost during live posture updates.
private struct PaperGrain: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 24
            let columns = Int(size.width / spacing) + 2
            let rows = Int(size.height / spacing) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    let seed = (row * 37 + column * 61) % 17
                    let x = CGFloat(column) * spacing + CGFloat(seed % 5) * 2 - 4
                    let y = CGFloat(row) * spacing + CGFloat(seed % 7) * 1.5 - 4
                    let length = CGFloat(3 + seed % 5)
                    var fiber = Path()
                    fiber.move(to: CGPoint(x: x, y: y))
                    fiber.addLine(to: CGPoint(x: x + length, y: y + CGFloat(seed % 3) - 1))
                    context.stroke(fiber,
                                   with: .color(Theme.ink.opacity(seed.isMultiple(of: 3) ? 0.022 : 0.012)),
                                   lineWidth: 0.55)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Flat cream card with a hairline border.
    func cardStyle(_ padding: CGFloat = 16, cornerRadius: CGFloat = Theme.cardRadius) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Theme.ink.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: Theme.ink.opacity(0.035), radius: 0, x: 0, y: 1)
    }
}

/// Screen title with a quiet subtitle.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.rounded(.subheadline, .medium))
                        .foregroundStyle(Theme.subText)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.top, 6)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Stars balance chip.
struct CurrencyChip: View {
    let value: Int

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "star.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.coin)
            Text("\(value)")
                .font(Theme.rounded(.subheadline, .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) stars")
    }
}

/// Soft, fully rounded progress track.
struct XPBar: View {
    var value: Double
    var tint: Color = Theme.green
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ink.opacity(0.07))
                Capsule().fill(tint)
                    .frame(width: max(height, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int(min(1, max(0, value)) * 100)) percent")
    }
}

/// The primary action: a soft, pillowy button that sinks a little when pressed.
struct ChunkyButtonStyle: ButtonStyle {
    var tint: Color = Theme.ink
    var foreground: Color = Theme.card
    var edge: Color = Color(hex: "2E221B")

    func makeBody(configuration: Configuration) -> some View {
        let depth: CGFloat = configuration.isPressed ? 1 : 3
        configuration.label
            .font(Theme.rounded(.headline, .bold))
            .foregroundStyle(foreground)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(edge).offset(y: depth)
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint)
                }
            )
            .offset(y: configuration.isPressed ? 2 : 0)
            .padding(.bottom, 3)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Quiet secondary action: cream with a hairline.
struct QuietButtonStyle: ButtonStyle {
    var tint: Color = Theme.ink

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(.subheadline, .bold))
            .foregroundStyle(tint)
            .padding(.vertical, 12).padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Small status pill: a dot plus a word.
struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Theme.card.opacity(0.92), in: Capsule())
    }
}

/// Lets one button pick between two styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
