import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// One month against the one before it: pay, settlement and weekly target.
struct StatsMonthCards: View {
    let overview: StatsMonthOverview
    let month: Date
    let hourlyRateCents: Int?
    let weeklyTargetSeconds: Int?
    let palette: CalendarPalette

    private static let monthName: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "LLLL"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 14) {
            payCard
            if !overview.typeTotals.isEmpty { settlementCard }
            weeksCard
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var name: String { Self.monthName.string(from: month) }

    private var previousName: String {
        let start = month.startOfMonthLocal()
        return Self.monthName.string(from: Calendar.current.date(byAdding: .month, value: -1, to: start) ?? start)
    }

    private var isFuture: Bool { overview.earnedThroughDay == 0 }

    // MARK: Pay

    private var payCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(payTitle)
                    .payScopeText(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(.secondary)
                Text(StatsText.euro(shownCents))
                    .payScopeText(40, .bold, relativeTo: .largeTitle)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .payScopeNumericTransition(value: shownCents)
                Text(comparisonText)
                    .payScopeText(17)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            if hasPay {
                StatsPayChart(
                    overview: overview,
                    monthName: name,
                    previousMonthName: previousName,
                    accent: palette.accent.fill
                )
                .padding(.top, 16)
            }
        }
        .payScopePlainCard()
    }

    private var hasPay: Bool {
        (overview.payPoints.last?.cents ?? 0) > 0 || (overview.previousPayPoints.last?.cents ?? 0) > 0
    }

    private var shownCents: Int {
        overview.isWholeMonth || isFuture ? overview.totalCents : overview.earnedCents
    }

    private var payTitle: String {
        if isFuture { return "Geplanter Verdienst im \(name)" }
        if overview.isWholeMonth { return "Verdienst im \(name)" }
        return "Verdienst bis heute, \(overview.earnedThroughDay). \(name)"
    }

    private var comparisonText: String {
        guard overview.activeDays > 0 || overview.totalCents > 0 else {
            return "Noch keine Einträge in diesem Monat"
        }
        guard let comparison = overview.comparison else {
            return "\(overview.activeDays) \(overview.activeDays == 1 ? "Tag" : "Tage") mit Einträgen"
        }
        let reference = comparison.throughDay.map { "am \(min($0, overview.previousDaysInMonth)). \(previousName)" }
            ?? "im \(previousName)"
        guard comparison.differenceCents != 0 else { return "Genauso viel wie \(reference)" }
        let amount = StatsText.euro(abs(comparison.differenceCents))
        return "\(amount) \(comparison.differenceCents > 0 ? "mehr" : "weniger") als \(reference)"
    }

    // MARK: Settlement

    private var settlementCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Abrechnung")
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(StatsText.euro(overview.totalCents))
                    .fontWeight(.bold)
                    .monospacedDigit()
            }
            .payScopeText(17, .semibold)

            StatsStackBar(
                parts: overview.typeTotals.map { ($0.cents, palette.tone(for: $0.type).fill) }
            )
            .frame(height: 10)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) { typeColumns }
                VStack(alignment: .leading, spacing: 8) { typeColumns }
            }

            Text(settlementNote)
                .payScopeText(13, relativeTo: .footnote)
                .foregroundStyle(.secondary)
        }
        .payScopePlainCard()
    }

    private var typeColumns: some View {
        ForEach(overview.typeTotals) { total in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(palette.tone(for: total.type).fill)
                        .frame(width: 8, height: 8)
                    Text(total.type.label)
                        .payScopeText(13, relativeTo: .footnote)
                        .foregroundStyle(.secondary)
                }
                Text(StatsText.euro(total.cents))
                    .payScopeText(17, .semibold)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var settlementNote: String {
        var text = StatsText.hours(overview.totalSeconds) + " h"
        if let hourlyRateCents { text += " zu " + PayScopeFormatters.currencyString(cents: hourlyRateCents) }
        if overview.hasPlannedDays { text += ", geplante Schichten eingerechnet" }
        return text
    }

    // MARK: Weeks

    private var weeksCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(weeklyTargetSeconds == nil ? "Wochen" : "Wochenziel")
                        .payScopeText(17, .semibold)
                        .accessibilityAddTraits(.isHeader)
                    Text(targetText)
                        .payScopeText(15, relativeTo: .subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let weeklyTargetSeconds {
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(.primary)
                            .frame(width: 2, height: 16)
                        Text(StatsText.hours(weeklyTargetSeconds) + " h")
                            .payScopeText(13, .semibold, relativeTo: .footnote)
                            .monospacedDigit()
                    }
                    .padding(.top, 2)
                    .accessibilityLabel("Ziel \(StatsText.hours(weeklyTargetSeconds)) Stunden pro Woche")
                }
            }

            ForEach(overview.weeks) { week in
                StatsWeekRow(
                    week: week,
                    targetSeconds: weeklyTargetSeconds,
                    scaleSeconds: scaleSeconds,
                    palette: palette
                )
            }
        }
        .payScopePlainCard()
    }

    /// Leaves some room behind the target so its mark never sits on the edge.
    private var scaleSeconds: Double {
        let longest = overview.weeks.map(\.seconds).max() ?? 0
        return max(1, Double(max(longest, weeklyTargetSeconds ?? 0)) * 1.12)
    }

    private var targetText: String {
        guard let percent = targetPercent(seconds: overview.totalSeconds, days: overview.daysInMonth) else {
            let hours = "\(StatsText.hours(overview.totalSeconds)) h im \(name)"
            return overview.previousSeconds > 0
                ? "\(hours), \(StatsText.hours(overview.previousSeconds)) h im \(previousName)" : hours
        }
        guard overview.previousSeconds > 0,
              let previous = targetPercent(seconds: overview.previousSeconds, days: overview.previousDaysInMonth) else {
            return "\(percent) % vom Monatsziel"
        }
        return percent == previous
            ? "\(percent) % vom Monatsziel, wie im \(previousName)"
            : "\(percent) % vom Monatsziel, im \(previousName) \(previous) %"
    }

    private func targetPercent(seconds: Int, days: Int) -> Int? {
        guard let weeklyTargetSeconds, weeklyTargetSeconds > 0, days > 0 else { return nil }
        return Int((Double(seconds) / (Double(weeklyTargetSeconds) / 7 * Double(days)) * 100).rounded())
    }
}

enum StatsText {
    private static let wholeCurrency: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale.current
        formatter.maximumFractionDigits = 0
        formatter.roundingMode = .halfUp
        return formatter
    }()

    static func euro(_ cents: Int) -> String {
        wholeCurrency.string(from: NSNumber(value: Double(cents) / 100)) ?? "-"
    }

    static func hours(_ seconds: Int) -> String { CalendarText.hours(seconds) }
}

private struct StatsStackBar: View {
    let parts: [(value: Int, color: Color)]

    var body: some View {
        GeometryReader { proxy in
            let total = max(1, parts.reduce(0) { $0 + $1.value })
            let width = proxy.size.width - CGFloat(max(0, parts.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { index in
                    parts[index].color
                        .frame(width: max(0, width * CGFloat(parts[index].value) / CGFloat(total)))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// One bar per calendar week, one piece per day, with a mark at the target.
private struct StatsWeekRow: View {
    let week: StatsMonthOverview.Week
    let targetSeconds: Int?
    let scaleSeconds: Double
    let palette: CalendarPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("KW \(week.number)")
                    .payScopeText(15, .semibold, relativeTo: .subheadline)
                Text(week.firstDay == week.lastDay ? "\(week.firstDay)." : "\(week.firstDay). bis \(week.lastDay).")
                    .payScopeText(15, relativeTo: .subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(StatsText.hours(week.seconds) + " h")
                    .payScopeText(15, .semibold, relativeTo: .subheadline)
            }
            .monospacedDigit()
            .lineLimit(1)

            bar
        }
        .accessibilityElement(children: .combine)
    }

    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            HStack(spacing: 0) {
                ForEach(week.segments) { segment in
                    palette.tone(for: segment.type).fill
                        .opacity(segment.isPlanned ? 0.35 : 1)
                        .padding(.trailing, 2)
                        .frame(width: width * Double(segment.seconds) / scaleSeconds)
                }
            }
            .frame(width: width, height: proxy.size.height, alignment: .leading)
            .background(Color.payScopeField)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            // An overlay, so the taller mark does not stretch the bar.
            .overlay(alignment: .leading) {
                if let targetSeconds {
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 2, height: 26)
                        .offset(x: width * Double(targetSeconds) / scaleSeconds - 1)
                }
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// Pay building up over the month, against the month before.
private struct StatsPayChart: View {
    let overview: StatsMonthOverview
    let monthName: String
    let previousMonthName: String
    let accent: Color

    @State private var selectedDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if canImport(Charts)
            chart
            #endif
            legend
                .payScopeText(13, relativeTo: .footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .sensoryFeedback(trigger: shownDay) { _, day in
            day == nil ? nil : .selection
        }
        .onChange(of: monthName) { _, _ in
            selectedDay = nil
        }
    }

    /// The day under the finger, limited to the days of this month.
    private var shownDay: Int? {
        selectedDay.map { min(max($0, 1), overview.daysInMonth) }
    }

    /// The running month is drawn solid up to here and dashed from here on.
    private var today: Int { overview.earnedThroughDay }

    private var earnedPoints: [StatsMonthOverview.PayPoint] {
        today > 0 ? overview.payPoints.filter { $0.day <= today } : []
    }

    private var plannedPoints: [StatsMonthOverview.PayPoint] {
        let points = overview.payPoints.filter { $0.day >= today }
        return points.count > 1 && (points.last?.cents ?? 0) > (points.first?.cents ?? 0) ? points : []
    }

    private var hasPreviousMonth: Bool {
        (overview.previousPayPoints.last?.cents ?? 0) > 0
    }

    private var legend: some View {
        HStack(spacing: 14) {
            if let shownDay {
                Text("Bis \(shownDay).")
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
            }
            legendItem(monthName, points: overview.payPoints) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(accent)
            }
            if !plannedPoints.isEmpty, shownDay == nil {
                legendItem("geplant", points: []) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.5, 3.6]))
                }
            }
            if hasPreviousMonth {
                legendItem(previousMonthName, points: overview.previousPayPoints) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(uiColor: .systemGray))
                }
            }
        }
    }

    private func legendItem<Mark: View>(
        _ name: String,
        points: [StatsMonthOverview.PayPoint],
        @ViewBuilder mark: () -> Mark
    ) -> some View {
        HStack(spacing: 6) {
            mark().frame(width: 12, height: 12)
            if let shownDay, let point = points.last(where: { $0.day <= shownDay }) {
                Text("\(name) \(StatsText.euro(point.cents))")
            } else {
                Text(name)
            }
        }
    }

    #if canImport(Charts)
    private var chart: some View {
        Chart {
            if hasPreviousMonth {
                ForEach(overview.previousPayPoints) { point in
                    LineMark(
                        x: .value("Tag", point.day),
                        y: .value("Lohn", euros(point)),
                        series: .value("Monat", previousMonthName)
                    )
                    .foregroundStyle(Color(uiColor: .systemGray))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }

            ForEach(plannedPoints) { point in
                LineMark(
                    x: .value("Tag", point.day),
                    y: .value("Lohn", euros(point)),
                    series: .value("Monat", "geplant")
                )
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [1, 6]))
            }

            ForEach(earnedPoints) { point in
                LineMark(
                    x: .value("Tag", point.day),
                    y: .value("Lohn", euros(point)),
                    series: .value("Monat", monthName)
                )
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            }

            if !overview.isWholeMonth, let last = earnedPoints.last {
                PointMark(x: .value("Tag", last.day), y: .value("Lohn", euros(last)))
                    .symbol {
                        Circle()
                            .fill(accent)
                            .stroke(Color.payScopeCard, lineWidth: 2)
                            .frame(width: 13, height: 13)
                    }
            }

            if let shownDay {
                RuleMark(x: .value("Tag", shownDay))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: 0...max(overview.daysInMonth, overview.previousDaysInMonth))
        .chartYScale(domain: 0...yMaximum)
        .chartXAxis {
            AxisMarks(preset: .aligned, values: axisDays) { value in
                AxisValueLabel(collisionResolution: .disabled) {
                    if let day = value.as(Int.self) {
                        let isToday = day == today && !overview.isWholeMonth
                        Text(isToday ? "heute" : "\(day).")
                            .fontWeight(isToday ? .semibold : .regular)
                            .foregroundStyle(isToday ? .primary : .secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(StatsText.euro(Int(amount * 100)))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedDay)
        .frame(height: 210)
        .accessibilityLabel("Verdienst Tag für Tag, \(monthName) gegen \(previousMonthName)")
    }

    /// Weekly marks that leave room for today.
    private var axisDays: [Int] {
        let marks = [1, 8, 15, 22, 29]
        guard !overview.isWholeMonth, today > 0 else { return marks }
        return (marks.filter { abs($0 - today) > 3 } + [today]).sorted()
    }

    private var yMaximum: Double {
        let highest = max(overview.payPoints.last?.cents ?? 0, overview.previousPayPoints.last?.cents ?? 0)
        return max(1, Double(highest) / 100 * 1.08)
    }

    private func euros(_ point: StatsMonthOverview.PayPoint) -> Double {
        Double(point.cents) / 100
    }
    #endif
}
