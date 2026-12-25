import SwiftUI
import Charts

/// Posture totals first, with patterns and individual sessions available on demand.
struct PremiumAnalyticsView: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var premium: PremiumStore
    @EnvironmentObject private var ads: SitwellAds
    @Environment(\.companionTint) private var companionTint
    @State private var showsTodayDetails = false
    @State private var showsSessions = false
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
    /// An explicit day selector keeps the high-level trend simple while letting people
    /// inspect every session that made up a particular day.
    @State private var selectedDetailDay = Date()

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
        store.dailyLog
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
                selectedDetailDay = Date()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes your locally saved posture totals, session graphs, and trends. Your settings, purchases, and Friends data stay unchanged.")
        }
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

                if hasAnyTracking {
                    overviewCard
                    if stats.trackedSeconds > 0 {
                        trendCard
                        patternAndRecoveryCard
                    }
                    if !embedded {
                        DisclosureGroup(isExpanded: $showsTodayDetails) {
                            todayDetails
                        } label: {
                            Text("Today's details")
                                .font(Theme.rounded(.subheadline, .bold))
                                .foregroundStyle(Theme.ink)
                        }
                        .cardStyle(14)
                    }
                    DisclosureGroup(isExpanded: $showsSessions) {
                        selectedDayDetails
                            .padding(.top, 10)
                    } label: {
                        Text("Sessions by date")
                            .font(Theme.rounded(.subheadline, .bold))
                            .foregroundStyle(Theme.ink)
                    }
                    .cardStyle(14)
                }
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

                postureShareBar(uprightShare)

                VStack(spacing: 7) {
                    metricRow("Upright", value: Self.duration(uprightTime), tint: Theme.green)
                    metricRow("Leaning", value: Self.duration(stats.slouchSeconds), tint: Theme.warn)
                    Divider()
                    metricRow("Total tracked", value: Self.duration(total))
                }
            } else {
                Text("No posture time recorded for these dates.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
            }
        }
        .cardStyle(16)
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

    private var todayDetails: some View {
        let today = PostureStats.advancedSummary(for: PostureStats.lastDays(1, calendar: cal), in: analyticsLog)
        let corrections = today.selfCorrections + today.nudgeRecoverySeconds.count

        return VStack(spacing: 10) {
            if today.trackedSeconds > 0 {
                if today.averageSlouchRun > 0 && today.averageTimeBeforeSlouch > 0 {
                    metricRow("Upright before leaning", value: Self.duration(today.averageTimeBeforeSlouch))
                    if today.averageTimeBeforeSlouch >= 120 {
                        metricRow("Try checking in after",
                                  value: Self.duration(max(60, today.averageTimeBeforeSlouch - 180)))
                    }
                }
                metricRow("Leans per hour", value: today.slouchesPerHour.formatted(.number.precision(.fractionLength(1))))
                metricRow("Typical lean", value: today.averageSlouchRun > 0 ? Self.duration(today.averageSlouchRun) : "—")
                metricRow("Time to sit upright after a nudge",
                          value: today.nudgeRecoverySeconds.isEmpty ? "—" : Self.duration(today.averageRecoverySeconds))
                metricRow("Corrected without a nudge",
                          value: corrections == 0 ? "—" : today.selfCorrectionRate.formatted(.percent.precision(.fractionLength(0))))
            } else {
                Text("No posture time recorded today.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 12)
    }

    private func metricRow(_ title: String, value: String, tint: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let tint {
                Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            Text(title)
                .foregroundStyle(Theme.subText)
            Spacer(minLength: 6)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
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

    private var selectedDayDetails: some View {
        let record = analyticsLog[DayKey.key(for: selectedDetailDay)]
        let hasPostureData = (record?.good ?? 0) + (record?.bad ?? 0) > 0
        // A running trace appears immediately; short traces are removed when they end.
        // Newest first keeps the active or most recent session in front.
        let sessions = record?.headMotionSessions
            .filter(\.isVisibleInAnalytics)
            .sorted { $0.startedAt > $1.startedAt } ?? []
        let savedSessionCount = sessions.filter(\.qualifiesForSavedSession).count
        let liveSessionCount = sessions.filter { $0.endedAt == nil }.count

        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Text("Day")
                    .font(Theme.rounded(.caption, .bold))
                    .foregroundStyle(Theme.subText)
                DatePicker("Tracking day", selection: $selectedDetailDay,
                           in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .tint(Theme.green)
                Spacer(minLength: 4)
                Text(liveSessionCount > 0
                     ? "Tracking live"
                     : "\(savedSessionCount) session\(savedSessionCount == 1 ? "" : "s")")
                    .font(Theme.rounded(.caption2, .heavy))
                    .foregroundStyle(Theme.greenText)
            }

            if (hasPostureData || !sessions.isEmpty), let record {
                if hasPostureData {
                    metricRow("Upright", value: record.goodShare.formatted(.percent.precision(.fractionLength(0))), tint: Theme.green)
                    metricRow("Tracked", value: Self.duration(record.good + record.bad))
                    metricRow("Nudges", value: record.nudgeCount.formatted())
                }
                if sessions.isEmpty {
                    headMotionCaptureHint
                } else {
                    HeadMotionSessionPager(sessions: sessions)
                }
            } else {
                selectedDayEmptyState
            }
        }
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

    private var selectedDayEmptyState: some View {
        VStack(spacing: 7) {
            Image(systemName: "calendar")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.subText)
            Text("No session on this day")
                .font(Theme.rounded(.subheadline, .semibold))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 112)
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
            HStack {
                Text(selected?.formatted(.dateTime.weekday(.wide).month().day()) ?? "Last 7 days")
                    .font(Theme.display(.headline))
                Spacer()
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
                HStack(spacing: -12) {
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

    private var patternAndRecoveryCard: some View {
        let typicalLean = stats.averageSlouchRun
        let timeBeforeLean = stats.averageTimeBeforeSlouch

        return VStack(alignment: .leading, spacing: 10) {
            Text("When you tend to lean")
                .font(Theme.rounded(.headline, .semibold))
                .accessibilityAddTraits(.isHeader)
            if typicalLean > 0 {
                if timeBeforeLean > 0 {
                    metricRow("Before you start leaning", value: Self.duration(timeBeforeLean))
                }
                metricRow("How long a lean lasts", value: Self.duration(typicalLean))
                if timeBeforeLean >= 120 {
                    Divider()
                    Label("Try an upright check-in after \(Self.duration(max(60, timeBeforeLean - 180))).",
                          systemImage: "lightbulb")
                        .font(Theme.rounded(.footnote, .medium))
                        .foregroundStyle(Theme.subText)
                }
            } else {
                Text("A pattern will appear after Sitwell records longer posture changes.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
            }
        }
        .cardStyle(16)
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
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.month(.defaultDigits).day())
                                    .font(Theme.rounded(.caption2).monospacedDigit())
                                    .foregroundStyle(Theme.subText)
                            }
                        }
                    }
                }
                .frame(height: 216)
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

    private var trendPoints: [PatternPoint] {
        dailyTrendPoints(days)
    }

    /// Explicit date-only ticks prevent Charts from falling back to hour labels when a
    /// short analysis window contains only one or two active sessions.
    private var trendAxisDates: [Date] {
        let activeDates = Array(Set(trendPoints.map { cal.startOfDay(for: $0.date) })).sorted()
        let maxLabels = days.count <= 7 ? 7 : 5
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
