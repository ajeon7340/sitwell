import SwiftUI
import Charts

/// Posture totals first, with patterns and individual sessions available on demand.
struct PremiumAnalyticsView: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var premium: PremiumStore
    @EnvironmentObject private var ads: SitwellAds
    @Environment(\.companionTint) private var companionTint
    @State private var showsAllSessions = false
    @State private var selectedFreeDay: Date?
    @State private var showsManagement = false
    @ScaledMetric(relativeTo: .largeTitle) private var metricSize = 58
    var embedded = false
    @State private var showPlan = false
    @State private var confirmResetAnalytics = false
    @State private var selectedRange: AnalyticsRange = .sevenDays
    @State private var usesCustomRange = false
    @State private var customStartDate = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var customEndDate = Date()

    private var hasAnalyticsAccess: Bool {
        ads.canViewAnalytics(with: premium)
    }

    private let cal = Calendar.current
    /// A year keeps the custom chart useful on a phone without creating thousands of
    /// empty bars or a long synchronous aggregation on an old account.
    private var earliestCustomDate: Date {
        cal.date(byAdding: .day, value: -365, to: Date()) ?? Date()
    }

    private var days: [Date] {
        if usesCustomRange {
            let start = cal.startOfDay(for: customStartDate)
            let end = cal.startOfDay(for: customEndDate)
            guard start <= end else { return [end] }
            var result: [Date] = []
            var cursor = start
            while cursor <= end {
                result.append(cursor)
                guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return result
        }
        return PostureStats.lastDays(selectedRange.days, calendar: cal)
    }

    private var activeRangeTitle: String { usesCustomRange ? "Custom dates" : selectedRange.title }

    private var stats: PostureStats.AdvancedSummary {
        PostureStats.advancedSummary(for: days, in: analyticsLog)
    }

    private var analyticsLog: [String: DayRecord] {
        // Never fabricate a posture history. Locked analytics can obscure Premium values,
        // but all visible charts and empty states come from the user's actual sessions.
        #if DEBUG
        // SC_SESSIONS=empty shows the first-run state for screenshots; the simulator
        // starts tracking by itself, so clearing the saved log isn't enough.
        if ProcessInfo.processInfo.environment["SC_SESSIONS"] == "empty" { return [:] }
        #endif
        return store.dailyLog
    }

    private var hasPostureTime: Bool {
        analyticsLog.values.contains { $0.good + $0.bad > 0 }
    }

    private var hasAnyHeadMotion: Bool {
        analyticsLog.values.contains { record in
            record.headMotionSessions.contains(where: \.isVisibleInAnalytics)
        }
    }

    private var hasAnyTracking: Bool { hasPostureTime || hasAnyHeadMotion }

    var body: some View {
        Group {
            if embedded {
                analyticsContent
            } else {
                ZStack {
                    AppBackground()
                    ScrollView {
                        analyticsContent
                            .padding(.horizontal, Theme.screenPadding)
                            .padding(.top, 8)
                            .padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    #if DEBUG
                    // SC_SCROLL=bottom opens scrolled to the end, for screenshots.
                    .defaultScrollAnchor(ProcessInfo.processInfo.environment["SC_SCROLL"] == "bottom" ? .bottom : .top)
                    #endif
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showPlan) {
            PremiumSheet()
                .environmentObject(store)
        }
        .confirmationDialog("Reset Analytics?", isPresented: $confirmResetAnalytics,
                            titleVisibility: .visible) {
            Button("Reset Analytics", role: .destructive) {
                store.resetAnalytics()
                selectedRange = .sevenDays
                usesCustomRange = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes your locally saved posture totals, session graphs, and trends. Your settings, purchases, and Friends data stay unchanged.")
        }
        .sheet(isPresented: $showsAllSessions) { allSessionsSheet }
        #if DEBUG
        .onAppear { applyDebugData() }
        #endif
        .task {
            if premium.products.isEmpty && !premium.isPremiumActive {
                await premium.refresh()
            }
        }
    }

    private var analyticsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "Analytics") {}
            if !hasAnyTracking {
                analyticsEmptyState
            } else if !hasAnalyticsAccess {
                weeklySnapshot.cardStyle(16)
                analyticsAccessCard
            } else {
                if ads.hasAnalyticsPass && !premium.isPremiumActive {
                    Label("Access until midnight", systemImage: "clock")
                        .font(Theme.rounded(.footnote, .semibold))
                        .foregroundStyle(Theme.subText)
                }

                overviewCard
                if stats.trackedSeconds > 0 {
                    // One day is already the summary above; a chart of it adds nothing.
                    if days.count > 1 { trendCard }
                    leanCard
                    insightsCard
                }
                sessionsSection
            }

            if !embedded && hasAnyTracking {
                DisclosureGroup("Manage analytics data", isExpanded: $showsManagement) {
                    analyticsResetSection.padding(.top, 8)
                }
                .font(Theme.rounded(.footnote, .semibold))
                .foregroundStyle(Theme.subText)
                .padding(.horizontal, 4)
            }
        }
        .tint(companionTint)
        .foregroundStyle(Theme.ink)
    }

    private var overviewCard: some View {
        let total = stats.trackedSeconds
        let uprightTime = max(0, total - stats.slouchSeconds)
        let uprightShare = total > 0 ? uprightTime / total : 0

        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    overviewTitle
                    Spacer(minLength: 8)
                    rangeMenu
                }
                VStack(alignment: .leading, spacing: 2) {
                    overviewTitle
                    rangeMenu
                }
            }

            if usesCustomRange {
                customDateRow("From", selection: $customStartDate,
                              range: earliestCustomDate...customEndDate)
                customDateRow("To", selection: $customEndDate,
                              range: customStartDate...Date())
            }

            if total > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    Text(uprightShare, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: metricSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text("of tracked time upright")
                        .font(Theme.rounded(.subheadline, .medium))
                        .foregroundStyle(Theme.subText)
                }
                .accessibilityElement(children: .combine)

                if let change = AnalyticsInsights.uprightChange(days: days, log: analyticsLog, calendar: cal) {
                    changeLabel(change)
                }

                postureShareBar(uprightShare)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { shareKey(uprightTime) }
                    VStack(alignment: .leading, spacing: 4) { shareKey(uprightTime) }
                }
            } else {
                Text("No posture time recorded for these dates.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
            }
        }
        .cardStyle(16)
    }

    @ViewBuilder private func shareKey(_ uprightTime: Double) -> some View {
        keyLabel("\(Self.duration(uprightTime)) upright", tint: Theme.green)
        keyLabel("\(Self.duration(stats.slouchSeconds)) leaning", tint: Theme.warn)
    }

    private func keyLabel(_ text: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).font(Theme.rounded(.footnote, .semibold)).monospacedDigit()
        }
    }

    private func changeLabel(_ points: Int) -> some View {
        let length = days.count == 1 ? "day" : "\(days.count) days"
        let amount = "\(abs(points)) point\(abs(points) == 1 ? "" : "s")"
        let text = points == 0
            ? "Same as the previous \(length)"
            : "\(amount) \(points > 0 ? "higher" : "lower") than the previous \(length)"
        return Label(text, systemImage: points == 0 ? "equal" : points > 0 ? "arrow.up.right" : "arrow.down.right")
            .font(Theme.rounded(.footnote, .bold))
            .foregroundStyle(points > 0 ? Theme.greenText : points < 0 ? Theme.warnText : Theme.subText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func postureShareBar(_ share: Double) -> some View {
        GeometryReader { geometry in
            Capsule().fill(Theme.warnLight)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.green)
                        .frame(width: geometry.size.width * share)
                }
                .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private var overviewTitle: some View {
        Text("Upright time")
            .font(Theme.rounded(.headline, .bold))
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
    }

    private var rangeMenu: some View {
        Menu {
            ForEach(AnalyticsRange.overviewChoices) { range in
                Button {
                    selectedRange = range
                    usesCustomRange = false
                } label: {
                    if !usesCustomRange && selectedRange == range {
                        Label(range.title, systemImage: "checkmark")
                    } else {
                        Text(range.title)
                    }
                }
            }
            Button { usesCustomRange = true } label: {
                Label("Custom dates", systemImage: usesCustomRange ? "checkmark" : "calendar")
            }
        } label: {
            HStack(spacing: 6) {
                Text(activeRangeTitle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(Theme.rounded(.footnote, .semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 8))
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityLabel("Date range")
        .accessibilityValue(activeRangeTitle)
    }

    private func metricRow(_ title: String, value: String, tint: Color? = nil) -> some View {
        let dot = tint.map { Circle().fill($0).frame(width: 8, height: 8).accessibilityHidden(true) }
        let name = Text(title).foregroundStyle(Theme.subText)
        let amount = Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.ink)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                dot
                name.lineLimit(1)
                Spacer(minLength: 6)
                amount.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 1) {
                name
                amount
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.rounded(.subheadline))
        .accessibilityElement(children: .combine)
    }

    private func customDateRow(_ label: String, selection: Binding<Date>, range: ClosedRange<Date>) -> some View {
        HStack {
            Text(label)
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(Theme.subText)
                .frame(width: 36, alignment: .leading)
            Spacer()
            DatePicker(label, selection: selection, in: range, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .tint(Theme.green)
        }
        .padding(.vertical, 2)
    }

    /// The latest sessions in full; the rest are one tap away.
    private var sessionsSection: some View {
        let sessions = AnalyticsInsights.sessions(in: analyticsLog)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Recent sessions")
                .font(Theme.rounded(.headline, .semibold))
                .accessibilityAddTraits(.isHeader)
            if sessions.isEmpty {
                headMotionCaptureHint
            } else {
                ForEach(sessions.prefix(Self.recentSessionCount)) { datedSession($0) }
                if sessions.count > Self.recentSessionCount {
                    Button("Show all \(sessions.count) sessions") { showsAllSessions = true }
                        .buttonStyle(QuietButtonStyle())
                }
            }
        }
        .cardStyle(16)
    }

    private static let recentSessionCount = 2

    private func datedSession(_ session: HeadMotionSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.startedAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(Theme.subText)
            HeadMotionSessionCard(session: session)
        }
    }

    private var allSessionsSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(AnalyticsInsights.sessions(in: analyticsLog)) { datedSession($0) }
                }
                .padding(Theme.screenPadding)
            }
            .background(Theme.paper)
            .navigationTitle("All sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showsAllSessions = false }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }

    private var headMotionCaptureHint: some View {
        Label("Start tracking to see a live head-motion graph.", systemImage: "waveform.slash")
            .font(Theme.rounded(.caption, .medium))
            .foregroundStyle(Theme.subText)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private var analyticsEmptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.xyaxis.line")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.green)
                .frame(width: 52, height: 52)
                .background(Theme.green.opacity(0.12), in: Circle())
            Text("No sessions yet")
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.ink)
            Text("Track with your AirPods to see your posture here.")
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.subText)
                .multilineTextAlignment(.center)
            Button("Start tracking") { store.selectedTab = 0 }
                .buttonStyle(ChunkyButtonStyle(tint: Theme.ink, edge: Theme.ink.opacity(0.72)))
                .accessibilityHint("Opens Today, where you can start a posture session.")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .cardStyle(16)
    }

    // Keep this range independent of paid date filters, including after a day pass expires.
    private var weeklySnapshot: some View {
        let week = PostureStats.lastDays(7, calendar: cal)
        let selected = selectedFreeDay.flatMap { day in week.first { cal.isDate($0, inSameDayAs: day) } }
        let range = selected.map { [$0] } ?? week
        let records = range.compactMap { analyticsLog[DayKey.key(for: $0)] }
        let upright = records.reduce(0) { $0 + $1.good }
        let tracked = upright + records.reduce(0) { $0 + $1.bad }
        return VStack(alignment: .leading, spacing: 16) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout())
            header {
                Text(selected?.formatted(.dateTime.weekday(.wide).month().day()) ?? "Last 7 days")
                    .font(Theme.display(.headline))
                if !typeSize.isAccessibilitySize { Spacer() }
                if selected == nil {
                    Group { Text(week.first.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "") + Text(" – ") + Text(Date.now, format: .dateTime.month(.abbreviated).day()) }.font(Theme.rounded(.caption, .medium)).foregroundStyle(Theme.subText)
                } else {
                    Button("Show week") { selectedFreeDay = nil }
                        .font(Theme.rounded(.subheadline, .semibold))
                        .foregroundStyle(Theme.leafInk)
                }
            }
            .frame(minHeight: 40)
            VStack(alignment: .leading, spacing: 2) {
                if tracked > 0 {
                    Text(upright / tracked, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: metricSize, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(companionTint)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("\(Self.duration(upright)) upright out of \(Self.duration(tracked)) tracked")
                        .font(Theme.rounded(.subheadline, .medium))
                        .foregroundStyle(Theme.subText)
                } else {
                    Text("No tracking in this period")
                        .font(Theme.display(.headline))
                    Text("See earlier days in Calendar.")
                        .font(Theme.rounded(.subheadline))
                        .foregroundStyle(Theme.subText)
                }
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .bottom, spacing: 0) {
                ForEach(week, id: \.self) { date in
                    let record = analyticsLog[DayKey.key(for: date)] ?? DayRecord()
                    let measured = record.good + record.bad > 0
                    let active = date == selected
                    Button {
                        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.18)) { selectedFreeDay = active ? nil : date }
                    } label: {
                        VStack(spacing: 8) {
                            Text(measured ? record.goodShare.formatted(.percent.precision(.fractionLength(0))) : "–")
                                .font(Theme.rounded(.caption2, .semibold).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.65)
                            ZStack(alignment: .bottom) {
                                Capsule().fill(measured ? Theme.warnLight : Theme.hairline)
                                Capsule().fill(companionTint)
                                    .frame(height: 76 * record.goodShare)
                            }
                            .frame(width: 20, height: 76)
                            Text(date, format: .dateTime.weekday(.abbreviated))
                                .font(Theme.rounded(.caption, .semibold))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(active ? companionTint.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.tileRadius))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SitwellPress())
                    .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month().day()))
                    .accessibilityValue(measured ? record.goodShare.formatted(.percent.precision(.fractionLength(0))) + " upright" : "No tracking")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            // Seven columns can't grow with the largest text; each day still has a spoken label.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            HStack(spacing: 16) {
                Label { Text("Upright") } icon: { Circle().fill(companionTint).frame(width: 11, height: 11) }
                Label { Text("Leaning") } icon: { Circle().fill(Theme.warnLight).frame(width: 11, height: 11) }
            }
            .font(Theme.rounded(.caption, .semibold))
            .frame(maxWidth: .infinity)
        }
    }

    private var analyticsAccessCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HStack(spacing: -4) {
                    ForEach([Species.otter, .turtle, .fox]) { species in
                        Image(Avatar(species: species).headImage)
                            .resizable()
                            .scaledToFit()
                            .padding(4)
                            .frame(width: 44, height: 44)
                            .background(Theme.paper, in: Circle())
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                Image(systemName: "lock.fill")
                    .foregroundStyle(Theme.subText)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Detailed analytics")
                    .font(Theme.display(.title3))
                    .accessibilityAddTraits(.isHeader)
                Text("See session graphs, recovery times and longer trends.")
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { showPlan = true } label: {
                Text("Explore Premium")
            }
            .buttonStyle(ChunkyButtonStyle())
            if premium.allowsAds && ads.isRewardConfigured {
                Button {
                    Task { await ads.watchForAnalytics(with: premium) }
                } label: {
                    Label(ads.isLoadingReward || ads.isPreparing ? "Loading video…" : "Watch an ad to unlock today",
                          systemImage: "play.circle.fill")
                        .multilineTextAlignment(.center)
                        .frame(minHeight: 24)
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(ads.isLoadingReward || ads.isPreparing)
                .accessibilityHint("Access lasts until midnight.")
            }
        }
        .cardStyle(16)
    }

    private var analyticsResetSection: some View {
        Button { confirmResetAnalytics = true } label: {
            HStack(spacing: 9) {
                Image(systemName: "trash")
                    .font(.caption.weight(.bold))
                Text("Reset Analytics")
                    .font(Theme.rounded(.caption, .bold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(Theme.danger)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(Theme.danger.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .stroke(Theme.danger.opacity(0.20), lineWidth: 1)
            }
        }
        .buttonStyle(SitwellPress())
        .accessibilityHint("Permanently deletes locally saved posture history after confirmation.")
    }

    @ViewBuilder private var leanCard: some View {
        let typicalLean = stats.averageSlouchRun
        let timeBeforeLean = stats.averageTimeBeforeSlouch
        let resolved = stats.selfCorrections + stats.nudgeRecoverySeconds.count

        VStack(alignment: .leading, spacing: 10) {
            Text("When you tend to lean")
                .font(Theme.rounded(.headline, .semibold))
                .accessibilityAddTraits(.isHeader)
            if typicalLean > 0 {
                if timeBeforeLean > 0 {
                    metricRow("Upright before leaning", value: Self.duration(timeBeforeLean))
                }
                metricRow("A lean lasts", value: Self.duration(typicalLean))
                metricRow("Leans per hour",
                          value: stats.slouchesPerHour.formatted(.number.precision(.fractionLength(1))))
                if !stats.nudgeRecoverySeconds.isEmpty {
                    metricRow("Sitting up after a nudge", value: Self.duration(stats.averageRecoverySeconds))
                }
                if resolved > 0 {
                    metricRow("Fixed without a nudge",
                              value: stats.selfCorrectionRate.formatted(.percent.precision(.fractionLength(0))))
                }
            } else {
                Text("A pattern will appear after Sitwell records longer posture changes.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
            }
        }
        .cardStyle(16)
    }

    @ViewBuilder private var insightsCard: some View {
        let insights = AnalyticsInsights.insights(days: days, log: analyticsLog)
        if !insights.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(insights.indices, id: \.self) { index in
                    switch insights[index] {
                    case .checkIn(let after, let checkIn):
                        insightRow("lightbulb.fill",
                                   "You usually start leaning after about \(Self.duration(after)). A check-in around \(Self.duration(checkIn)) may help.")
                    case .bestDay(let date, let share):
                        insightRow("star.fill",
                                   "Your most upright day was \(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())), at \(share.formatted(.percent.precision(.fractionLength(0)))).")
                    }
                }
            }
            .cardStyle(16)
        }
    }

    private func insightRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.coin)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.rounded(.subheadline, .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Posture by day")
                .font(Theme.rounded(.headline, .semibold))
                .accessibilityAddTraits(.isHeader)
            if trendPoints.contains(where: { $0.minutes > 0 }) {
                Chart(trendPoints) { point in
                    BarMark(
                        x: .value("Day", point.date, unit: .day),
                        y: .value("Minutes", point.minutes)
                    )
                    .foregroundStyle(by: .value("Posture", point.kind))
                    .cornerRadius(2)
                }
                .chartForegroundStyleScale([
                    "Upright": Theme.green,
                    "Leaning": Theme.warn
                ])
                .chartLegend(position: .bottom, alignment: .leading)
                // A few seconds of tracking would otherwise repeat "0 min" up the axis.
                .chartYScale(domain: 0...max(4, trendPeakMinutes * 1.1))
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel {
                            if let minutes = value.as(Double.self) {
                                Text("\(Int(minutes)) min")
                                    .font(Theme.rounded(.caption2).monospacedDigit())
                                    .foregroundStyle(Theme.subText)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: trendAxisDates) { value in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisTick().foregroundStyle(Theme.hairline)
                        // At large text a label may be wider than its day.
                        AxisValueLabel(collisionResolution: typeSize.isAccessibilitySize ? .disabled : .automatic) {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.month(.defaultDigits).day())
                                    .font(Theme.rounded(.caption2).monospacedDigit())
                                    .foregroundStyle(Theme.subText)
                            }
                        }
                    }
                }
                .frame(height: 216)
                // Seven dates can't fit at the largest sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityLabel("Daily minutes upright and leaning")
            } else {
                Text("Your chart will appear after your first tracking sessions.")
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            }

        }
        .cardStyle(16)
    }

    private var trendPeakMinutes: Double {
        Dictionary(grouping: trendPoints, by: \.date).values
            .map { $0.reduce(0) { $0 + $1.minutes } }
            .max() ?? 0
    }

    private var trendPoints: [PatternPoint] {
        dailyTrendPoints(days)
    }

    /// Explicit date-only ticks prevent Charts from falling back to hour labels when a
    /// short analysis window contains only one or two active sessions.
    private var trendAxisDates: [Date] {
        let activeDates = Array(Set(trendPoints.map { cal.startOfDay(for: $0.date) })).sorted()
        let maxLabels = typeSize.isAccessibilitySize ? 3 : days.count <= 7 ? 7 : 5
        guard activeDates.count > maxLabels else { return activeDates }
        let step = Int(ceil(Double(activeDates.count) / Double(maxLabels)))
        var labels = activeDates.enumerated().compactMap { index, date in
            index.isMultiple(of: step) ? date : nil
        }
        if let last = activeDates.last, labels.last != last { labels.append(last) }
        return labels
    }

    private func dailyTrendPoints(_ dates: [Date]) -> [PatternPoint] {
        dates.compactMap { date -> (Date, DayRecord)? in
            guard let record = analyticsLog[DayKey.key(for: date)],
                  record.good + record.bad > 0 else { return nil }
            return (date, record)
        }
        .flatMap { date, record in
            return [
                PatternPoint(date: date, kind: "Upright", minutes: record.good / 60),
                PatternPoint(date: date, kind: "Leaning", minutes: record.bad / 60)
            ]
        }
    }

    private struct PatternPoint: Identifiable {
        let date: Date
        let kind: String
        let minutes: Double
        var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
    }

    #if DEBUG
    /// SC_SESSIONS=1 adds sample session graphs to seeded data, for screenshots.
    private func applyDebugData() {
        switch ProcessInfo.processInfo.environment["SC_SESSIONS"] {
        case "1" where AnalyticsInsights.sessions(in: analyticsLog).count < 3:
            for offset in 0..<3 {
                let start = Date().addingTimeInterval(Double(-offset) * 86_400 - 3_600)
                let points = (0..<90).map { i in
                    HeadMotionSession.Point(elapsed: Double(i) * 10,
                                            forwardDegrees: 6 + 9 * max(0, sin(Double(i + offset * 7) / 9)),
                                            lateralDegrees: 0)
                }
                store.dailyLog[DayKey.key(for: start), default: DayRecord()].headMotionSessions
                    .append(HeadMotionSession(startedAt: start, endedAt: start.addingTimeInterval(900),
                                              points: points))
            }
        default:
            break
        }
    }
    #endif

    private static func duration(_ seconds: Double) -> String {
        if seconds == 0 { return "0 min" }
        if seconds < 1 { return "<1 sec" }
        return CalendarView.duration(seconds)
    }
}

private enum AnalyticsRange: String, CaseIterable, Identifiable {
    case oneDay, sevenDays, oneMonth, threeMonths

    var id: Self { self }
    static let overviewChoices = allCases

    var days: Int {
        switch self {
        case .oneDay: return 1
        case .sevenDays: return 7
        case .oneMonth: return 30
        case .threeMonths: return 90
        }
    }

    var title: String {
        switch self {
        case .oneDay: return "Today"
        case .sevenDays: return "Last 7 days"
        case .oneMonth: return "Last 30 days"
        case .threeMonths: return "Last 90 days"
        }
    }
}
