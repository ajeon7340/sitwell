import SwiftUI
import Charts

/// History: streaks, the last 7 days as a chart, and a month calendar where each day is
/// colored by how you sat — neutral (too little tracking), green (mostly good), clay
/// (mostly slouching). Daily tracking summaries stay out of this screen.
struct CalendarView: View {
    @EnvironmentObject var store: AppStore
    @State private var monthAnchor = Date()
    @State private var selectedDay: Date?

    private let cal = Calendar.current
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    private var hasPremiumAccess: Bool {
        store.premium.isPremiumActive
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        basicCalendarCard
                        calendarDetailArea
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var basicCalendarCard: some View {
        VStack(spacing: 10) {
            monthHeader
            weekdayRow
            grid
            legend
        }
        .cardStyle(14)
    }

    @ViewBuilder
    private var calendarDetailArea: some View {
        if let selectedDay {
            CalendarDayDetailSheet(date: selectedDay, inline: true)
                .environmentObject(store)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "hand.tap")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.green)
                Text("Select a day")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Text("Tap any date above to see its posture sessions.")
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 310)
            .padding(16)
            .cardStyle(14)
        }
    }

    private struct HistoryPatternPoint: Identifiable {
        let date: Date
        let kind: String
        let minutes: Double
        var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
    }

    private struct HistoryFocus {
        let current: Int
        let target: Int
        let progress: Double
        let status: String
        let symbol: String
        let tint: Color
    }

    private func historyPreviewPoints(for dates: [Date]) -> [HistoryPatternPoint] {
        dates.enumerated().flatMap { index, date in
            if hasPremiumAccess {
                let record = store.dailyLog[DayKey.key(for: date)] ?? DayRecord()
                return [
                    HistoryPatternPoint(date: date, kind: "Upright", minutes: record.good / 60),
                    HistoryPatternPoint(date: date, kind: "Slouch", minutes: record.bad / 60)
                ]
            }
            return [
                HistoryPatternPoint(date: date, kind: "Upright", minutes: Double(18 + index * 2)),
                HistoryPatternPoint(date: date, kind: "Slouch", minutes: Double(10 - min(index, 5)))
            ]
        }
    }

    private var historyFocus: HistoryFocus {
        guard hasPremiumAccess else {
            return HistoryFocus(current: 78, target: 83, progress: 0.72,
                                status: "IMPROVING +8%", symbol: "arrow.up.right", tint: Theme.green)
        }
        let recentWindow = PostureStats.lastDays(7, calendar: cal)
        let recentDates = recentWindow.filter { date in
            guard let record = store.dailyLog[DayKey.key(for: date)] else { return false }
            return record.good + record.bad > 0
        }
        let priorDates = previousHistoryActiveDates(
            before: recentWindow.first ?? Date(),
            count: max(1, recentDates.count)
        )
        guard !recentDates.isEmpty else {
            return HistoryFocus(current: 0, target: 5, progress: 0,
                                status: "BASELINE", symbol: "circle.fill", tint: Theme.subText)
        }
        let recent = postureShare(recentDates)
        let prior = postureShare(priorDates)
        let current = Int((recent * 100).rounded())
        let target = min(95, current + 5)
        guard prior > 0 else {
            return HistoryFocus(current: current, target: target, progress: 0,
                                status: "BASELINE", symbol: "circle.fill", tint: Theme.subText)
        }
        let delta = Int(((recent - prior) * 100).rounded())
        let status: String
        let symbol: String
        let tint: Color
        if delta >= 3 {
            status = "IMPROVING +\(delta)%"; symbol = "arrow.up.right"; tint = Theme.green
        } else if delta <= -3 {
            status = "DECLINING \(abs(delta))%"; symbol = "arrow.down.right"; tint = Theme.warn
        } else {
            status = "STEADY"; symbol = "arrow.right"; tint = Theme.subText
        }
        let progress = min(1, max(0, Double(current) / Double(max(target, 1))))
        return HistoryFocus(current: current, target: target, progress: progress,
                            status: status, symbol: symbol, tint: tint)
    }

    private func previousHistoryActiveDates(before start: Date, count: Int) -> [Date] {
        var result: [Date] = []
        var cursor = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: start))
        var checked = 0
        while let date = cursor, result.count < count, checked < 730 {
            if let record = store.dailyLog[DayKey.key(for: date)], record.good + record.bad > 0 {
                result.append(date)
            }
            cursor = cal.date(byAdding: .day, value: -1, to: date)
            checked += 1
        }
        return result.reversed()
    }

    private func advancedMetric(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(Theme.display(.headline))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private var premiumAdvancedPrompt: some View {
        NavigationLink {
            PremiumAnalyticsView()
                .environmentObject(store)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.coin)
                        .frame(width: 40, height: 40)
                        .background(Theme.coin.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Unlock posture patterns")
                                .font(Theme.rounded(.headline, .bold))
                                .foregroundStyle(Theme.ink)
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.subText)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.subText)
                }
                HStack(spacing: 8) {
                    advancedPreviewTile("timer", "Slouch pattern")
                    advancedPreviewTile("arrow.down.right", "Slouch duration")
                    advancedPreviewTile("chart.bar.xaxis", "Best streak")
                }
                Text("Preview Premium")
                    .font(Theme.rounded(.caption, .bold))
                    .foregroundStyle(Theme.accent)
            }
            .cardStyle(14)
        }
        .accessibilityHint("Shows a Premium feature preview and subscription plans.")
    }

    private func advancedPreviewTile(_ icon: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.coin)
            Text(text)
                .font(Theme.rounded(.caption2, .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
            .background(Theme.coin.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    private var advancedTrackingCard: some View {
        Group {
            if hasPremiumAccess {
                let all = PostureStats.lastDays(14, calendar: cal)
                let current = Array(all.suffix(7))
                let previous = Array(all.prefix(7))
                let currentShare = postureShare(current)
                let previousShare = postureShare(previous)
                VStack(alignment: .leading, spacing: 12) {
                    Label("Advanced tracking", systemImage: "chart.xyaxis.line")
                        .font(Theme.rounded(.headline, .bold))
                        .foregroundStyle(Theme.ink)
                    HStack(spacing: 8) {
                        insightTile("\(Int(currentShare * 100))%", "Sitting tall", Theme.green)
                        insightTile(Self.duration(trackedSeconds(current)), "Tracked", Theme.friend)
                        insightTile(weekChange(currentShare, previousShare), "vs last week", currentShare >= previousShare ? Theme.green : Theme.warn)
                    }
                    Text(insightText(currentShare, previousShare))
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(Theme.subText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .cardStyle(14)
            } else {
                NavigationLink {
                    PremiumAnalyticsView()
                        .environmentObject(store)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.coin)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Advanced tracking")
                                .font(Theme.rounded(.headline, .bold))
                                .foregroundStyle(Theme.ink)
                            Text("See posture consistency, tracked time, and weekly improvement with Premium.")
                                .font(Theme.rounded(.caption))
                                .foregroundStyle(Theme.subText)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "lock.fill")
                            .foregroundStyle(Theme.subText)
                    }
                    .cardStyle(14)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var advancedRunCard: some View {
        let days = PostureStats.lastDays(30, calendar: cal)
        let stats = PostureStats.advancedSummary(for: days, in: store.dailyLog)
        return VStack(alignment: .leading, spacing: 12) {
            Label("Posture pattern", systemImage: "waveform.path.ecg")
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.ink)
            if stats.hasEnoughRunData {
                HStack(spacing: 8) {
                    insightTile(Self.duration(stats.averageTimeBeforeSlouch), "Before slouch", Theme.green)
                    insightTile(Self.duration(stats.averageSlouchRun), "Slouch duration", Theme.warn)
                    insightTile(Self.duration(stats.longestGoodRun), "Best streak", Theme.friend)
                }
                Text("Your average good-posture run is \(Self.duration(stats.averageGoodRun)). This helps Sitwell learn when you usually need a reminder.")
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
                runChart(stats)
            } else {
                Text("Keep tracking while seated. After a few posture changes, Sitwell will show how long you typically stay upright before slouching.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardStyle(14)
    }

    private func runChart(_ stats: PostureStats.AdvancedSummary) -> some View {
        let values = stats.goodRuns.suffix(12).enumerated().map { index, seconds in
            RunPoint(index: index, kind: "Good posture", seconds: seconds)
        } + stats.slouchRuns.suffix(12).enumerated().map { index, seconds in
            RunPoint(index: index, kind: "Slouching", seconds: seconds)
        }
        return Chart(values) { point in
            BarMark(x: .value("Run", point.index), y: .value("Minutes", point.seconds / 60))
                .foregroundStyle(by: .value("Kind", point.kind))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(["Good posture": Theme.green, "Slouching": Theme.warn])
        .chartLegend(position: .bottom, alignment: .leading)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel { if let minutes = value.as(Double.self) { Text("\(Int(minutes))m") } }
            }
        }
        .frame(height: 140)
        .accessibilityLabel("Recent continuous good posture and slouching durations")
    }

    private struct RunPoint: Identifiable {
        let index: Int
        let kind: String
        let seconds: Double
        var id: String { "\(kind)-\(index)" }
    }

    private func postureShare(_ days: [Date]) -> Double {
        let records = days.map { store.dailyLog[DayKey.key(for: $0)] ?? DayRecord() }
        let good = records.reduce(0) { $0 + $1.good }
        let bad = records.reduce(0) { $0 + $1.bad }
        return good + bad > 0 ? good / (good + bad) : 0
    }

    private func trackedSeconds(_ days: [Date]) -> Double {
        days.reduce(0) { total, day in
            let record = store.dailyLog[DayKey.key(for: day)] ?? DayRecord()
            return total + record.good + record.bad
        }
    }

    private func weekChange(_ current: Double, _ previous: Double) -> String {
        guard previous > 0 else { return "New" }
        let delta = Int(((current - previous) * 100).rounded())
        return delta >= 0 ? "+\(delta)%" : "\(delta)%"
    }

    private func insightText(_ current: Double, _ previous: Double) -> String {
        guard trackedSeconds(PostureStats.lastDays(7, calendar: cal)) > 0 else {
            return "Keep wearing your AirPods while you work so Sitwell can find your pattern."
        }
        if previous == 0 { return "This is your first complete week of advanced posture tracking." }
        if current >= previous {
            return "Your posture consistency is improving compared with last week. Keep the streak going."
        }
        return "Your posture dipped compared with last week. Try a short recalibration before your next work block."
    }

    private func insightTile(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(Theme.display(.headline))
                .foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.rounded(.caption2, .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
    }

    // MARK: Streaks

    private var streakCard: some View {
        let stats = PostureStats.summary(
            for: PostureStats.lastDays(30, calendar: cal), in: store.dailyLog, calendar: cal)
        return HStack(spacing: 10) {
            streakTile("\(stats.currentStreak)", "Day streak", "flame.fill", Theme.coin)
            streakTile("\(stats.bestStreak)", "Best streak", "trophy.fill", Theme.coin)
            streakTile(Self.duration(Double(stats.goodMinutes) * 60), "Good, 30 days", "clock.fill", Theme.green)
        }
    }

    private func streakTile(_ value: String, _ label: String, _ icon: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(Theme.rounded(.subheadline, .bold)).foregroundStyle(tint)
            Text(value).font(Theme.display(.title2)).foregroundStyle(Theme.ink)
                .minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(Theme.rounded(.caption2, .medium)).foregroundStyle(Theme.subText)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    // MARK: Last 7 days

    private struct DayBar: Identifiable {
        let date: Date
        let kind: String
        let minutes: Double
        var id: String { "\(date.timeIntervalSince1970)-\(kind)" }
    }

    /// Good vs. slouching minutes, stacked, for the last week — the trend a calendar
    /// of colored squares can't show.
    private var weekChart: some View {
        let days = PostureStats.lastDays(7, calendar: cal)
        let bars: [DayBar] = days.flatMap { d -> [DayBar] in
            let rec = store.dailyLog[DayKey.key(for: d)] ?? DayRecord()
            return [DayBar(date: d, kind: "Good posture", minutes: rec.good / 60),
                    DayBar(date: d, kind: "Slouching", minutes: rec.bad / 60)]
        }
        let total = bars.reduce(0) { $0 + $1.minutes }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Last 7 days")
                    .font(Theme.rounded(.headline, .bold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text(weekShareText(days))
                    .font(Theme.rounded(.caption, .semibold))
                    .foregroundStyle(Theme.subText)
            }
            if total < 1 {
                Text("Wear your AirPods while you sit and your week fills in here.")
                    .font(Theme.rounded(.subheadline))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            } else {
                Chart(bars) { bar in
                    BarMark(x: .value("Day", bar.date, unit: .day),
                            y: .value("Minutes", bar.minutes))
                    .foregroundStyle(by: .value("Kind", bar.kind))
                    .cornerRadius(4)
                }
                .chartForegroundStyleScale(["Good posture": Theme.green, "Slouching": Theme.warn])
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel { if let m = v.as(Double.self) { Text("\(Int(m))m") } }
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 150)
                .accessibilityLabel("Minutes of good posture and slouching for each of the last 7 days")
            }
        }
        .cardStyle(14)
    }

    private func weekShareText(_ days: [Date]) -> String {
        let recs = days.compactMap { store.dailyLog[DayKey.key(for: $0)] }
        let good = recs.reduce(0) { $0 + $1.good }, bad = recs.reduce(0) { $0 + $1.bad }
        guard good + bad > 0 else { return "" }
        return "\(Int((good / (good + bad) * 100).rounded()))% sitting well"
    }

    // MARK: Month

    private var monthStart: Date {
        cal.date(from: cal.dateComponents([.year, .month], from: monthAnchor)) ?? monthAnchor
    }

    private var isCurrentMonth: Bool { cal.isDate(monthStart, equalTo: Date(), toGranularity: .month) }

    private var monthHeader: some View {
        HStack {
            Button { shiftMonth(-1) } label: {
                Image(systemName: "chevron.left").font(.system(.body, weight: .bold))
                    .frame(width: Theme.controlSize, height: Theme.controlSize)
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(monthTitle)
                .font(Theme.rounded(.headline, .bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { shiftMonth(1) } label: {
                Image(systemName: "chevron.right").font(.system(.body, weight: .bold))
                    .frame(width: Theme.controlSize, height: Theme.controlSize)
            }
            .disabled(isCurrentMonth)   // nothing to see in the future
            .opacity(isCurrentMonth ? 0.25 : 1)
            .accessibilityLabel("Next month")
        }
        .tint(Theme.accent)
    }

    private var monthTitle: String {
        let f = DateFormatter()
        f.calendar = cal
        f.locale = .current
        f.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return f.string(from: monthStart)
    }

    private func shiftMonth(_ delta: Int) {
        if let d = cal.date(byAdding: .month, value: delta, to: monthStart) { monthAnchor = d }
    }

    private var weekdayRow: some View {
        let symbols = orderedWeekdaySymbols()
        return LazyVGrid(columns: cols, spacing: 6) {
            // Indices, not the symbols: very-short symbols repeat ("S", "T").
            ForEach(symbols.indices, id: \.self) { i in
                Text(symbols[i])
                    .font(Theme.rounded(.caption, .bold))
                    .foregroundStyle(Theme.subText)
            }
        }
        .accessibilityHidden(true)
    }

    private func orderedWeekdaySymbols() -> [String] {
        let syms = cal.veryShortStandaloneWeekdaySymbols
        let start = cal.firstWeekday - 1
        return Array(syms[start...] + syms[..<start])
    }

    private var grid: some View {
        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let firstWeekday = cal.component(.weekday, from: monthStart)
        let lead = (firstWeekday - cal.firstWeekday + 7) % 7
        let cells: [Int?] = Array(repeating: nil, count: lead) + (1...daysInMonth).map { Optional($0) }

        return LazyVGrid(columns: cols, spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day { dayCell(day) } else { Color.clear.frame(height: 40) }
            }
        }
    }

    private func dayCell(_ day: Int) -> some View {
        let date = cal.date(byAdding: .day, value: day - 1, to: monthStart) ?? monthStart
        let rec = store.dailyLog[DayKey.key(for: date)]
        let kind = rec?.kind ?? .neutral
        let today = cal.isDateInToday(date)
        let future = cal.startOfDay(for: date) > cal.startOfDay(for: Date())
        let careDayEarned = store.game.hasTurtleCarePledge(for: DayKey.key(for: date))
        let (bg, fg): (Color, Color) = {
            switch kind {
            case .neutral: return (Theme.paper, Theme.subText)
            case .good:    return (Theme.green, Theme.card)
            case .bad:     return (Theme.warn, Theme.card)
            }
        }()

        return Button {
            selectedDay = date
        } label: {
            Text("\(day)")
                .font(Theme.rounded(.subheadline, .bold))
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(bg, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .stroke(selectedDay.map { cal.isDate($0, inSameDayAs: date) } == true
                                ? Theme.ink : (today ? Theme.ink.opacity(0.4) : .clear), lineWidth: 1.5)
                )
                .overlay(alignment: .topTrailing) {
                    if careDayEarned {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundStyle(Theme.card)
                            .frame(width: 16, height: 16)
                            .background(Theme.coin, in: Circle())
                            .overlay(Circle().stroke(Theme.card, lineWidth: 1.5))
                            .offset(x: 4, y: -4)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(future)
        .opacity(future ? 0.35 : 1)
        .accessibilityLabel(dayDescription(date, rec, careDayEarned: careDayEarned))
        .accessibilityHint(future ? "" : "Shows this day's posture totals")
    }

    private func dayDescription(_ date: Date, _ rec: DayRecord?, careDayEarned: Bool) -> String {
        let name = longDate(date)
        guard let rec else { return "\(name), not tracked" }
        let careDay = careDayEarned ? ", companion graduated" : ""
        switch rec.kind {
        case .neutral: return "\(name), not enough tracking\(careDay)"
        case .good: return "\(name), mostly sitting tall, \(Int(rec.goodShare * 100)) percent sitting tall\(careDay)"
        case .bad: return "\(name), mostly slouching, \(Int(rec.goodShare * 100)) percent sitting tall\(careDay)"
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            legendDot(Theme.paper, "No data")
            legendDot(Theme.green, "Good")
            legendDot(Theme.warn, "Slouch")
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.coin)
                Text("Graduated")
            }
        }
        .font(Theme.rounded(.caption2, .semibold))
        .foregroundStyle(Theme.subText)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 4).fill(color)
                .frame(width: 12, height: 12)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.hairline, lineWidth: 1))
            Text(label).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func longDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = cal; f.locale = .current
        f.setLocalizedDateFormatFromTemplate("EEEE MMM d")
        return f.string(from: date)
    }

    /// Seconds → "Xh Ym" / "Ym" / "Zs", trimming empty leading units.
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }

}

struct CalendarDayDetailSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let date: Date
    /// Calendar keeps this detail inline; sheet presentation remains available for deep links.
    var inline = false
    @State private var showPremium = false

    private var record: DayRecord? { store.dailyLog[DayKey.key(for: date)] }
    private var careDayEarned: Bool { store.game.hasTurtleCarePledge(for: DayKey.key(for: date)) }

    var body: some View {
        Group {
            if inline {
                detailContent
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 310, alignment: .topLeading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1))
            } else {
                ScrollView {
                    detailContent.padding(24)
                }
                .background(AppBackground())
            }
        }
        .sheet(isPresented: $showPremium) {
            PremiumSheet()
                .environmentObject(store)
                .presentationDetents([.large])
        }
    }

    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dayTitle)
                            .font(Theme.display(.title2))
                            .foregroundStyle(Theme.ink)
                        Text("Posture summary")
                            .font(Theme.rounded(.caption, .medium))
                            .foregroundStyle(Theme.subText)
                    }
                    Spacer()
                    if !inline {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.subText)
                                .frame(width: Theme.controlSize, height: Theme.controlSize)
                                .background(Theme.ink.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close")
                    }
                }

                if let record, record.good + record.bad > 0 {
                    HStack(spacing: 10) {
                        dayMetric("checkmark.circle.fill", "Good",
                                  CalendarView.duration(record.good), Theme.green)
                        dayMetric("exclamationmark.circle.fill", "Slouch",
                                  CalendarView.duration(record.bad), Theme.warn)
                    }

                    HStack {
                        Text("\(Int((record.goodShare * 100).rounded()))% upright")
                        Spacer()
                        Text("\(CalendarView.duration(record.good + record.bad)) tracked")
                    }
                    .font(Theme.rounded(.subheadline, .semibold))
                    .foregroundStyle(Theme.subText)

                    if careDayEarned {
                        Label("Companion graduated", systemImage: "checkmark.circle.fill")
                            .font(Theme.rounded(.subheadline, .bold))
                            .foregroundStyle(Theme.coin)
                    }

                    Divider().padding(.vertical, 2)
                    if store.premium.isPremiumActive {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Head motion sessions")
                                .font(Theme.rounded(.headline, .bold))
                                .foregroundStyle(Theme.ink)
                            Text("Latest first · swipe for older sessions")
                                .font(Theme.rounded(.caption, .medium))
                                .foregroundStyle(Theme.subText)
                        }
                        let sessions = record.headMotionSessions
                            .filter(\.isVisibleInAnalytics)
                            .sorted { $0.startedAt > $1.startedAt }
                        if !sessions.isEmpty {
                            HeadMotionSessionPager(sessions: sessions)
                        } else {
                            Label("Live graphs appear now; sessions save after 1 minute.", systemImage: "waveform.slash")
                                .font(Theme.rounded(.caption, .medium))
                                .foregroundStyle(Theme.subText)
                        }
                    } else {
                        Button { showPremium = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(Theme.coin)
                                    .frame(width: 40, height: 40)
                                    .background(Theme.coin.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Head motion sessions")
                                        .font(Theme.rounded(.subheadline, .bold))
                                        .foregroundStyle(Theme.ink)
                                    Text("Premium · one graph per session")
                                        .font(Theme.rounded(.caption, .medium))
                                        .foregroundStyle(Theme.subText)
                                }
                                Spacer()
                                Image(systemName: "lock.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.coin)
                            }
                            .padding(14)
                            .background(Theme.coin.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Label("No tracking data", systemImage: "calendar.badge.exclamationmark")
                        .font(Theme.rounded(.headline, .semibold))
                        .foregroundStyle(Theme.subText)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                }
        }
    }

    private func dayMetric(_ icon: String, _ title: String, _ value: String,
                           _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(Theme.rounded(.caption, .bold))
                .foregroundStyle(tint)
            Text(value)
                .font(Theme.display(.title2))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
            .stroke(tint.opacity(0.25), lineWidth: 1))
    }

    private var dayTitle: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("EEEE MMM d")
        return formatter.string(from: date)
    }
}

struct HeadMotionSessionCard: View {
    let session: HeadMotionSession

    private struct ChartPoint: Identifiable {
        let elapsed: Double
        let degrees: Double
        var id: Double { elapsed }
    }

    private var chartPoints: [ChartPoint] {
        session.points.map { point in
            // One easy-to-read line: total distance from the person's upright baseline.
            // We retain forward and lateral samples in storage so this graph can stay
            // faithful even if its presentation evolves later.
            ChartPoint(elapsed: point.elapsed,
                       degrees: hypot(point.forwardDegrees, point.lateralDegrees))
        }
    }

    private var chartLimit: Double {
        let maximum = chartPoints.map { abs($0.degrees) }.max() ?? 0
        return min(60, max(12, ceil((maximum + 4) / 5) * 5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.startedAt, format: .dateTime.hour().minute())
                        .font(Theme.rounded(.subheadline, .bold))
                        .foregroundStyle(Theme.ink)
                    Text(session.endedAt == nil ? "Tracking live · \(durationLabel)" : durationLabel)
                        .font(Theme.rounded(.caption, .medium))
                        .foregroundStyle(session.endedAt == nil ? Theme.green : Theme.subText)
                }
                Spacer()
            }

            if chartPoints.isEmpty {
                Label("No motion readings were captured in this session.", systemImage: "waveform.slash")
                    .font(Theme.rounded(.caption, .medium))
                    .foregroundStyle(Theme.subText)
                    .frame(maxWidth: .infinity, minHeight: 86, alignment: .center)
            } else {
                Chart(chartPoints) { point in
                    LineMark(
                        x: .value("Session time", point.elapsed),
                        y: .value("Degrees", point.degrees)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.warn)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: 0...chartLimit)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Theme.hairline)
                        AxisValueLabel {
                            if let seconds = value.as(Double.self) { Text(timeLabel(seconds)) }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, chartLimit / 2, chartLimit]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: value.as(Double.self) == 0 ? 1 : 0.5))
                            .foregroundStyle(value.as(Double.self) == 0 ? Theme.green.opacity(0.5) : Theme.hairline)
                        AxisValueLabel()
                    }
                }
                .frame(height: 128)
                .accessibilityLabel("Head movement chart. Higher values mean farther from your upright baseline.")
            }
        }
        .padding(12)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        }
    }

    private var durationLabel: String {
        return "\(CalendarView.duration(session.trackedDuration)) tracked"
    }

    private func timeLabel(_ seconds: Double) -> String {
        if seconds >= 60 { return "\(Int(seconds / 60))m" }
        return "\(Int(seconds))s"
    }
}

/// One focused graph at a time keeps a day with several work blocks readable. Sessions
/// are supplied newest-first, so the first page is always the latest completed trace.
struct HeadMotionSessionPager: View {
    let sessions: [HeadMotionSession]
    @State private var selectedSessionID: UUID?

    private var selectedIndex: Int {
        guard let selectedSessionID,
              let index = sessions.firstIndex(where: { $0.id == selectedSessionID }) else { return 0 }
        return index
    }

    var body: some View {
        VStack(spacing: 8) {
            TabView(selection: $selectedSessionID) {
                ForEach(sessions) { session in
                    HeadMotionSessionCard(session: session)
                        .tag(Optional(session.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 204)

            if sessions.count > 1 {
                HStack(spacing: 6) {
                    Text(selectedIndex == 0 ? "Latest" : "Earlier")
                        .font(Theme.rounded(.caption2, .bold))
                        .foregroundStyle(Theme.subText)
                    Text("Session \(selectedIndex + 1) of \(sessions.count)")
                        .font(Theme.rounded(.caption2, .medium))
                        .foregroundStyle(Theme.subText)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.left.and.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.green)
                        .accessibilityHidden(true)
                    Text("Swipe")
                        .font(Theme.rounded(.caption2, .medium))
                        .foregroundStyle(Theme.subText)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(selectedIndex == 0 ? "Latest" : "Earlier") session \(selectedIndex + 1) of \(sessions.count). Swipe to view another session.")
            }
        }
        .onAppear { selectLatest() }
        // A reconnect creates a new first session. Always return to it so the person
        // sees the current live trace rather than an older graph they had been paging.
        .onChange(of: sessions.map(\.id)) { _, _ in selectLatest() }
    }

    private func selectLatest() {
        guard let latest = sessions.first?.id else {
            selectedSessionID = nil
            return
        }
        selectedSessionID = latest
    }
}
