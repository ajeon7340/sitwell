import SwiftUI
import Charts

/// The full Premium destination. Today and Analytics use this page as the single place to
/// explain, sell, and display the deeper posture patterns collected from tracking sessions.
struct PremiumAnalyticsView: View {
    @EnvironmentObject var store: AppStore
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

    private var activeRangeTitle: String { usesCustomRange ? "Custom" : selectedRange.title }

    private var stats: PostureStats.AdvancedSummary {
        PostureStats.advancedSummary(for: days, in: analyticsLog)
    }

    private var analyticsLog: [String: DayRecord] {
        // Never fabricate a posture history. Locked analytics can obscure Premium values,
        // but all visible charts and empty states come from the user's actual sessions.
        store.dailyLog
    }

    private var sessionsInRange: Int {
        days.reduce(0) { total, date in
            total + (analyticsLog[DayKey.key(for: date)]?.headMotionSessions.filter(\.qualifiesForSavedSession).count ?? 0)
        }
    }

    private var trackedDayCount: Int {
        analyticsLog.values.reduce(into: 0) { count, record in
            if record.good + record.bad > 0 { count += 1 }
        }
    }

    private var hasAnyHeadMotion: Bool {
        analyticsLog.values.contains { record in
            record.headMotionSessions.contains(where: \.isVisibleInAnalytics)
        }
    }

    private var hasAnyTracking: Bool { trackedDayCount > 0 || hasAnyHeadMotion }

    /// A saved trace can only exist after Premium tracking has been active.  It lets an
    /// expired subscriber know that their history is safe without showing its values.
    private var hasSavedHeadMotion: Bool {
        analyticsLog.values.contains { record in
            record.headMotionSessions.contains(where: \.qualifiesForSavedSession)
        }
    }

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
                .presentationDetents([.large])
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
            if store.premium.products.isEmpty && !store.premium.isPremiumActive {
                await store.premium.refresh()
            }
        }
    }

    private var analyticsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if embedded {
                HStack(spacing: 8) {
                    Text("Premium analytics")
                        .font(Theme.rounded(.headline, .bold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Text(store.premium.isPremiumActive ? "PREMIUM" : "LOCKED")
                        .font(Theme.rounded(.caption2, .heavy))
                        .tracking(0.5)
                        .foregroundStyle(store.premium.isPremiumActive ? Theme.coin : Theme.subText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            (store.premium.isPremiumActive ? Theme.coinLight : Theme.ink.opacity(0.07)),
                            in: Capsule()
                        )
                }
                .padding(.horizontal, 2)
            }

            if !hasAnyTracking {
                analyticsEmptyState
            } else {
                if !store.premium.isPremiumActive && hasSavedHeadMotion {
                    unlockCard
                }

                VStack(alignment: .leading, spacing: 16) {
                    // Start with the thing a person can act on immediately: what happened in
                    // their most recent chosen session. Broader trends follow below.
                    selectedDayDetails
                    overviewPeriodPicker
                    atAGlanceCard
                    if trackedDayCount == 1 {
                        buildingHistoryCard
                    } else {
                        patternAndRecoveryCard
                        trendCard
                    }
                }
            }

            if !embedded {
                analyticsResetSection
            }
        }
    }

    /// Trends only need three familiar time choices; the per-day picker belongs with
    /// head tracking above, rather than competing as a second kind of filter.
    private var overviewPeriodPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(usesCustomRange ? "Custom overview" : "Overview")
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(Theme.subText)
            Picker("Overview period", selection: $selectedRange) {
                ForEach(AnalyticsRange.overviewChoices) { range in
                    Text(range.shortTitle).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .tint(Theme.ink)
            .onChange(of: selectedRange) { _, _ in usesCustomRange = false }
            Button { usesCustomRange = true } label: {
                HStack {
                    Text("Custom range")
                    Spacer()
                    Image(systemName: "calendar")
                }
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(usesCustomRange ? Theme.card : Theme.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(usesCustomRange ? Theme.ink : Theme.paper,
                            in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(usesCustomRange ? .isSelected : [])
            if usesCustomRange {
                Divider()
                VStack(spacing: 8) {
                    customDateRow("From", selection: $customStartDate,
                                  range: earliestCustomDate...customEndDate)
                    customDateRow("To", selection: $customEndDate,
                                  range: customStartDate...Date())
                }
            }
        }
        .cardStyle(14)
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
            sectionTitle("Head tracking", icon: "waveform.path.ecg")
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
                    .foregroundStyle(Theme.green)
            }

            if (hasPostureData || !sessions.isEmpty), let record {
                if hasPostureData {
                    HStack(spacing: 8) {
                        metricTile("\(Int((record.goodShare * 100).rounded()))%", "Upright", Theme.green)
                        metricTile(Self.duration(record.good + record.bad), "Tracked", Theme.friend)
                        metricTile("\(record.nudgeCount)", "Nudges", Theme.coin)
                    }
                }
                if store.premium.isPremiumActive {
                    if sessions.isEmpty {
                        headMotionCaptureHint
                    } else {
                        HeadMotionSessionPager(sessions: sessions)
                    }
                } else {
                    Button { showPlan = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.body.weight(.bold))
                                .foregroundStyle(Theme.coin)
                            Text("Unlock saved head motion")
                                .font(Theme.rounded(.caption, .bold))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Image(systemName: "lock.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.coin)
                        }
                        .padding(12)
                        .background(Theme.coin.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens Premium subscription plans.")
                }
            } else {
                selectedDayEmptyState
            }
        }
        .cardStyle(16)
        .overlay { sampleMarkIfNeeded }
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
            Text("Your first session starts the story")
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

    private var buildingHistoryCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.bold))
                .foregroundStyle(Theme.coin)
                .frame(width: 42, height: 42)
                .background(Theme.coin.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("One day logged")
                    .font(Theme.rounded(.subheadline, .bold))
                    .foregroundStyle(Theme.ink)
                Text("Track another day to reveal your trend.")
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.coin.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        }
    }

    private var unlockCard: some View {
        Button { showPlan = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Theme.coin)
                    .frame(width: 42, height: 42)
                    .background(Theme.coin.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your posture story is saved")
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.ink)
                    Text("Unlock session replay and the patterns behind your resets.")
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(Theme.subText)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.subText)
            }
            .padding(14)
            .background(Theme.coin.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Premium subscription plans.")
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
        .buttonStyle(.plain)
        .accessibilityHint("Permanently deletes locally saved posture history after confirmation.")
    }

    private var patternAndRecoveryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("When you tend to lean", icon: "waveform.path.ecg")
            HStack(spacing: 8) {
                metricTile(displayStats.averageTimeBeforeSlouch > 0
                           ? Self.duration(displayStats.averageTimeBeforeSlouch) : "—",
                           "Before a lean", Theme.green)
                metricTile(displayStats.averageSlouchRun > 0
                           ? Self.duration(displayStats.averageSlouchRun) : "—",
                           "Typical lean", Theme.warn)
            }
        }
        .cardStyle(16)
        .overlay { sampleMarkIfNeeded }
    }

    private var atAGlanceCard: some View {
        let percentage = uprightPercent
        let tint = percentage >= 70 ? Theme.green : (percentage >= 45 ? Theme.coin : Theme.warn)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your posture, at a glance")
                        .font(Theme.rounded(.headline, .bold))
                        .foregroundStyle(Theme.ink)
                    Text("\(activeRangeTitle) of tracked time")
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(Theme.subText)
                }
                Spacer()
                Image(systemName: percentage >= 70 ? "checkmark.circle.fill" : "figure.seated.side")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(tint)
            }
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text("\(percentage)%")
                    .font(Theme.display(.largeTitle))
                    .foregroundStyle(Theme.ink)
                    .premiumValueMasked(!store.premium.isPremiumActive)
                Text("upright")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(tint)
                    .premiumValueMasked(!store.premium.isPremiumActive)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Self.duration(displayStats.trackedSeconds))
                    Text("\(sessionsInRange) session\(sessionsInRange == 1 ? "" : "s")")
                        .foregroundStyle(Theme.green)
                }
                .font(Theme.rounded(.caption, .semibold))
                .foregroundStyle(Theme.subText)
                .premiumValueMasked(!store.premium.isPremiumActive)
            }
            ProgressView(value: Double(percentage), total: 100)
                .tint(tint)
                .scaleEffect(x: 1, y: 1.8, anchor: .center)
                .padding(.vertical, 3)
        }
        .cardStyle(16)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { sampleMarkIfNeeded }
    }

    private var atAGlanceCopy: String {
        guard displayStats.trackedSeconds > 0 else {
            return "Start a session with your AirPods to build your first picture."
        }
        if uprightPercent >= 75 { return "Nice work—most of your tracked time was comfortably upright." }
        if uprightPercent >= 50 { return "You were upright more often than not. A quick reset can lift the next session." }
        return "Your sessions had more leaning than upright time. Try recalibrating before your next work block."
    }

    private var nextStepCopy: String {
        guard displayStats.averageTimeBeforeSlouch > 0 else {
            return "Keep tracking—Sitwell will spot your easiest reset moment."
        }
        return "Try a 10-second reset around \(minuteCount(displayStats.averageTimeBeforeSlouch)) minutes into your next session."
    }

    private var patternSummaryText: String {
        guard displayStats.hasEnoughRunData else { return "Keep tracking" }
        return "After \(Self.duration(displayStats.averageTimeBeforeSlouch)) · lasts \(Self.duration(displayStats.averageSlouchRun))"
    }

    private var recoverySummaryText: String {
        guard displayStats.averageRecoverySeconds > 0 else { return "Waiting for a correction" }
        let corrected = Int((displayStats.selfCorrectionRate * 100).rounded())
        return "\(Self.duration(displayStats.averageRecoverySeconds)) · \(corrected)% self-corrected"
    }

    private func patternSummaryRow(icon: String, title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.11), in: Circle())
            Text(title)
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(Theme.subText)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(Theme.rounded(.subheadline, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .premiumValueMasked(!store.premium.isPremiumActive)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 42)
        .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private var coachingInsightCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.coin)
                .frame(width: 40, height: 40)
                .background(Theme.coin.opacity(0.13), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(activeRangeTitle.uppercased()) INSIGHT")
                    .font(Theme.rounded(.caption2, .heavy))
                    .tracking(0.7)
                    .foregroundStyle(Theme.coin)
                Text(coachingInsight.title)
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .premiumValueMasked(!store.premium.isPremiumActive)
                Text(coachingInsight.detail)
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(selectedRange)
                    .transition(.opacity)
                    .premiumValueMasked(!store.premium.isPremiumActive)
            }
            Spacer(minLength: 0)
        }
    }

    private var focusExplanation: some View {
        let focus = focusPlan
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                sectionTitle("Analysis", icon: "chart.line.uptrend.xyaxis")
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: focus.trend.symbol)
                    Text(focus.trend.label)
                        .premiumValueMasked(!store.premium.isPremiumActive)
                }
                .font(Theme.rounded(.caption2, .heavy))
                .foregroundStyle(focus.trend.tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(focus.trend.tint.opacity(0.10), in: Capsule())
            }
            Text(focus.analysis)
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .premiumValueMasked(!store.premium.isPremiumActive)
            HStack(spacing: 8) {
                focusValue("Previous", focus.previous, Theme.subText)
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.subText)
                focusValue("Current", focus.current, focus.tint)
            }
            Text(focus.title + " · " + focus.comparison)
                .font(Theme.rounded(.caption, .semibold))
                .foregroundStyle(Theme.subText)
        }
    }

    private func focusValue(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(Theme.rounded(.caption2, .bold))
                .foregroundStyle(Theme.subText)
            Text(value)
                .font(Theme.rounded(.headline, .heavy))
                .foregroundStyle(tint)
                .premiumValueMasked(!store.premium.isPremiumActive)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private var patternCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Slouch pattern", icon: "arrow.down.right")
            HStack(spacing: 8) {
                metricTile("\(displayStats.slouchEvents)", "Slouch events", Theme.warn)
                metricTile(rateText, "Per hour", Theme.warn)
            }
            HStack(spacing: 8) {
                metricTile("\(Int((displayStats.slouchShare * 100).rounded()))%", "Time slouching", Theme.warn)
                metricTile(Self.duration(displayStats.trackedSeconds), "Tracked", Theme.friend)
            }
        }
        .cardStyle(16)
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Your days", icon: "chart.bar.xaxis")
            Text("More green means more time upright. Orange is time spent leaning.")
                .font(Theme.rounded(.caption, .medium))
                .foregroundStyle(Theme.subText)

            if trendPoints.contains(where: { $0.minutes > 0 }) {
                Chart(trendPoints) { point in
                    BarMark(
                        x: .value("Day", point.date, unit: .day),
                        y: .value("Minutes", point.minutes)
                    )
                    .foregroundStyle(by: .value("Posture", point.kind))
                    .cornerRadius(4)
                }
                .chartForegroundStyleScale([
                    "Good posture": Theme.green,
                    "Slouching": Theme.warn
                ])
                .chartLegend(position: .bottom, alignment: .leading)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel {
                            if let minutes = value.as(Double.self) {
                                Text("\(Int(minutes))m")
                                    .premiumValueMasked(!store.premium.isPremiumActive)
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
                            }
                        }
                    }
                }
                .frame(height: 180)
                .premiumValueMasked(!store.premium.isPremiumActive)
                .accessibilityLabel("\(activeRangeTitle) chart comparing good posture and slouching minutes")
            } else {
                Text("Your chart will appear after your first tracking sessions.")
                    .font(Theme.rounded(.subheadline, .medium))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            }

        }
        .cardStyle(16)
        .overlay { sampleMarkIfNeeded }
        .id(selectedRange)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.18), value: selectedRange)
    }

    private var improvementCard: some View {
        let windows = comparisonWindows
        let recent = windows.recent
        let prior = windows.prior
        let recentShare = displayedRecentShare
        let delta = displayedWeekDelta

        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Improvement", icon: "chart.line.uptrend.xyaxis")
            HStack(spacing: 8) {
                metricTile(improvementDeltaText, "vs prior window", improvementTint)
                metricTile("\(Int((recentShare * 100).rounded()))%", "Recent upright", Theme.green)
            }
            Text(improvementCopy(recent: recent, prior: prior, delta: delta))
                .font(Theme.rounded(.subheadline, .medium))
                .foregroundStyle(Theme.subText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle(16)
    }

    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("Try this next", icon: "lightbulb.fill")
            if displayStats.averageTimeBeforeSlouch > 0 {
                Text("Reset just before \(Self.duration(displayStats.averageTimeBeforeSlouch))—when your posture usually slips.")
            } else {
                Text("Keep tracking to reveal your best reset window.")
            }
        }
        .font(Theme.rounded(.subheadline, .medium))
        .foregroundStyle(Theme.subText)
        .fixedSize(horizontal: false, vertical: true)
        .cardStyle(16)
    }

    private var rateText: String {
        guard displayStats.trackedSeconds > 0 else { return "—" }
        return String(format: "%.1f", displayStats.slouchesPerHour)
    }

    private var uprightPercent: Int {
        Int(((1 - displayStats.slouchShare) * 100).rounded())
    }

    private struct CoachingInsight {
        let title: String
        let detail: String
    }

    private var coachingInsight: CoachingInsight {
        guard displayStats.hasEnoughRunData, displayStats.averageTimeBeforeSlouch > 0 else {
            return CoachingInsight(title: "Track a few posture changes",
                                   detail: "Sitwell will find your best reset time.")
        }
        let resetAt = max(60, displayStats.averageTimeBeforeSlouch - 180)
        if displayStats.averageSlouchRun >= 120 {
            return CoachingInsight(title: "Respond to the first nudge",
                                   detail: "A typical slouch lasts \(Self.duration(displayStats.averageSlouchRun)).")
        }
        return CoachingInsight(title: "Reset around \(minuteCount(resetAt)) min",
                               detail: "Posture usually slips after \(minuteCount(displayStats.averageTimeBeforeSlouch)) min.")
    }

    private func minuteCount(_ seconds: Double) -> Int {
        max(1, Int((seconds / 60).rounded()))
    }

    private struct FocusPlan {
        let title: String
        let previous: String
        let current: String
        let tint: Color
        let trend: FocusTrend
        let comparison: String
        let analysis: String
    }

    private struct FocusTrend {
        let label: String
        let symbol: String
        let tint: Color
    }

    private var focusPlan: FocusPlan {
        let recentDays = activeDates(in: days)
        let priorDays = previousActiveDates(
            before: days.first ?? Date(),
            count: max(1, recentDays.count)
        )
        let recent = PostureStats.advancedSummary(for: recentDays, in: analyticsLog)
        let prior = PostureStats.advancedSummary(for: priorDays, in: analyticsLog)
        let hasPrior = prior.trackedSeconds > 0
        let comparison: String
        if recentDays.isEmpty {
            comparison = "Start tracking to compare"
        } else if !hasPrior {
            comparison = "No previous active session"
        } else {
            comparison = days.count == 1
                ? "vs previous active session"
                : "vs previous active window"
        }

        guard recent.trackedSeconds > 0 else {
            let previousShare = hasPrior ? "\(Int(((1 - prior.slouchShare) * 100).rounded()))%" : "—"
            return FocusPlan(title: "Upright share", previous: previousShare, current: "—",
                             tint: Theme.friend,
                             trend: focusTrend(improvement: nil),
                             comparison: comparison,
                             analysis: "Complete an active session to establish this window's baseline.")
        }

        if recent.slouchShare >= 0.25 {
            let current = (1 - recent.slouchShare) * 100
            let baseline = prior.trackedSeconds > 0 ? (1 - prior.slouchShare) * 100 : current
            let improvement = hasPrior ? current - baseline : nil
            return FocusPlan(title: "Upright share",
                             previous: hasPrior ? "\(Int(baseline.rounded()))%" : "—",
                             current: "\(Int(current.rounded()))%",
                             tint: Theme.green,
                             trend: focusTrend(improvement: improvement),
                             comparison: comparison,
                             analysis: hasPrior
                                ? "Upright time is \(Int(current.rounded()))%, compared with \(Int(baseline.rounded()))% previously."
                                : "Upright time is \(Int(current.rounded()))%. Another active window will reveal the trend.")
        }

        if recent.averageSlouchRun >= 90 {
            let current = recent.averageSlouchRun
            let hasComparablePrior = prior.averageSlouchRun > 0
            let baseline = hasComparablePrior ? prior.averageSlouchRun : current
            let improvement = hasComparablePrior ? (baseline - current) / baseline * 100 : nil
            return FocusPlan(title: "Slouch duration",
                             previous: hasComparablePrior ? Self.duration(baseline) : "—",
                             current: Self.duration(current),
                             tint: Theme.warn,
                             trend: focusTrend(improvement: improvement),
                             comparison: hasComparablePrior ? comparison : "No previous slouch pattern",
                             analysis: hasComparablePrior
                                ? "A typical slouch is \(Self.duration(current)), compared with \(Self.duration(baseline)) previously."
                                : "A typical slouch is \(Self.duration(current)). Another active window will reveal the trend.")
        }

        let current = recent.averageTimeBeforeSlouch
        let hasComparablePrior = prior.averageTimeBeforeSlouch > 0
        let baseline = hasComparablePrior ? prior.averageTimeBeforeSlouch : current
        let improvement = hasComparablePrior ? (current - baseline) / baseline * 100 : nil
        return FocusPlan(title: "Time before slouch",
                         previous: hasComparablePrior ? Self.duration(baseline) : "—",
                         current: Self.duration(current),
                         tint: Theme.friend,
                         trend: focusTrend(improvement: improvement),
                         comparison: hasComparablePrior ? comparison : "No previous timing pattern",
                         analysis: hasComparablePrior
                            ? "You stay upright for \(Self.duration(current)), compared with \(Self.duration(baseline)) previously."
                            : "You stay upright for \(Self.duration(current)). Another active window will reveal the trend.")
    }

    private func activeDates(in dates: [Date]) -> [Date] {
        dates.filter { date in
            guard let record = analyticsLog[DayKey.key(for: date)] else { return false }
            return record.good + record.bad > 0
        }
    }

    /// Walk backward from the selected window and collect actual tracking days. This
    /// makes a one-day view compare with yesterday when possible, otherwise with the
    /// most recent active session instead of an empty calendar day.
    private func previousActiveDates(before start: Date, count: Int) -> [Date] {
        guard count > 0 else { return [] }
        var result: [Date] = []
        var cursor = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: start))
        var checked = 0
        while let date = cursor, result.count < count, checked < 730 {
            if let record = analyticsLog[DayKey.key(for: date)], record.good + record.bad > 0 {
                result.append(date)
            }
            cursor = cal.date(byAdding: .day, value: -1, to: date)
            checked += 1
        }
        return result.reversed()
    }

    private func focusTrend(improvement: Double?) -> FocusTrend {
        guard let improvement else {
            return FocusTrend(label: "BASELINE", symbol: "circle.fill", tint: Theme.subText)
        }
        let amount = Int(abs(improvement).rounded())
        if improvement >= 3 {
            return FocusTrend(label: "IMPROVING +\(amount)%",
                              symbol: "arrow.up.right", tint: Theme.green)
        }
        if improvement <= -3 {
            return FocusTrend(label: "DECLINING \(amount)%",
                              symbol: "arrow.down.right", tint: Theme.warn)
        }
        return FocusTrend(label: "STEADY", symbol: "arrow.right", tint: Theme.subText)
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
                PatternPoint(date: date, kind: "Good posture", minutes: record.good / 60),
                PatternPoint(date: date, kind: "Slouching", minutes: record.bad / 60)
            ]
        }
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(Theme.rounded(.headline, .bold))
            .foregroundStyle(Theme.ink)
    }

    /// Analytics never substitutes sample values for an empty real history.
    private var sampleMarkIfNeeded: some View { EmptyView() }

    private func metricTile(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(Theme.display(.headline))
                .foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .premiumValueMasked(!store.premium.isPremiumActive)
            Text(label)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private func premiumBenefitRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.coin)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.coin.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private func postureShare(_ dates: [Date]) -> Double {
        let records = dates.compactMap { analyticsLog[DayKey.key(for: $0)] }
        let good = records.reduce(0) { $0 + $1.good }
        let bad = records.reduce(0) { $0 + $1.bad }
        return good + bad > 0 ? good / (good + bad) : 0
    }

    private func weekChange(_ delta: Double) -> String {
        let value = Int((delta * 100).rounded())
        return value >= 0 ? "+\(value)%" : "\(value)%"
    }

    private func improvementCopy(recent: [Date], prior: [Date], delta: Double) -> String {
        if !store.premium.isPremiumActive {
            return "Sample insight: your upright time is trending up. Premium compares this week with your previous weeks and turns the change into a clear next step."
        }
        let recentTracked = recent.reduce(0) { total, day in
            let record = analyticsLog[DayKey.key(for: day)] ?? DayRecord()
            return total + record.good + record.bad
        }
        guard recentTracked > 0 else {
            return "Keep wearing your AirPods while you work so Sitwell can find your pattern."
        }
        guard prior.contains(where: { analyticsLog[DayKey.key(for: $0)] != nil }) else {
            return "This is your first complete week of advanced posture tracking."
        }
        if delta >= 0.03 { return "You are sitting tall more often than the week before. Keep the streak going." }
        if delta <= -0.03 { return "Your upright time dipped this week. Try a short recalibration before your next work block." }
        return "Your posture is holding steady. Small, early resets can make the next week even stronger."
    }

    private struct PatternPoint: Identifiable {
        let date: Date
        let kind: String
        let minutes: Double
        var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
    }

    private var displayStats: PostureStats.AdvancedSummary {
        stats
    }

    private var displayedWeekDelta: Double {
        let windows = comparisonWindows
        guard !windows.recent.isEmpty, !windows.prior.isEmpty else { return 0 }
        return postureShare(windows.recent) - postureShare(windows.prior)
    }

    private var improvementDeltaText: String {
        comparisonWindows.recent.isEmpty || comparisonWindows.prior.isEmpty ? "—" : weekChange(displayedWeekDelta)
    }

    private var improvementTint: Color {
        guard !comparisonWindows.recent.isEmpty, !comparisonWindows.prior.isEmpty else { return Theme.subText }
        return displayedWeekDelta >= 0 ? Theme.green : Theme.warn
    }

    private var displayedRecentShare: Double {
        let recent = comparisonWindows.recent
        return postureShare(recent.isEmpty ? days : recent)
    }

    private var comparisonWindows: (recent: [Date], prior: [Date]) {
        let window = min(7, max(1, days.count / 2))
        guard days.count >= window * 2 else { return ([], []) }
        return (Array(days.suffix(window)), Array(days.dropLast(window).suffix(window)))
    }

    private static func duration(_ seconds: Double) -> String {
        CalendarView.duration(seconds)
    }
}

private enum AnalyticsRange: String, CaseIterable, Identifiable {
    case oneDay
    case threeDays
    case sevenDays
    case fourteenDays
    case oneMonth
    case threeMonths

    var id: String { rawValue }

    /// Keep the overview control deliberately short. A detailed day is selected directly
    /// in Head tracking, so duplicating 1- and 3-day windows here only adds ambiguity.
    static let overviewChoices: [AnalyticsRange] = [.oneDay, .sevenDays, .oneMonth, .threeMonths]

    var days: Int {
        switch self {
        case .oneDay: return 1
        case .threeDays: return 3
        case .sevenDays: return 7
        case .fourteenDays: return 14
        case .oneMonth: return 30
        case .threeMonths: return 90
        }
    }

    var title: String {
        switch self {
        case .oneDay: return "1 day"
        case .threeDays: return "3 days"
        case .sevenDays: return "7 days"
        case .fourteenDays: return "14 days"
        case .oneMonth: return "1 month"
        case .threeMonths: return "3M"
        }
    }

    var shortTitle: String {
        switch self {
        case .oneDay: return "Day"
        case .sevenDays: return "Week"
        case .oneMonth: return "Month"
        case .threeMonths: return "3 months"
        default: return title
        }
    }

    var focusTitle: String {
        switch self {
        case .oneDay: return "Today's focus"
        case .threeDays: return "3-day focus"
        case .sevenDays: return "7-day focus"
        case .fourteenDays: return "14-day focus"
        case .oneMonth: return "Monthly focus"
        case .threeMonths: return "3-month focus"
        }
    }

}

/// Keeps the Premium preview layout fully visible while obscuring only personal values.
private struct PremiumValueMask: ViewModifier {
    let locked: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: locked ? 4.8 : 0)
            .accessibilityHidden(locked)
    }
}

private extension View {
    func premiumValueMasked(_ locked: Bool) -> some View {
        modifier(PremiumValueMask(locked: locked))
    }
}
