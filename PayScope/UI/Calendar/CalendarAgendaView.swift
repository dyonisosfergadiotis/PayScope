import SwiftUI

/// The month as a vertical list, grouped by week.
struct CalendarAgendaView<DayPopover: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let month: Date
    let weeks: [CalendarWeekModel]
    let palette: CalendarPalette
    let breakMode: CalendarHoursBreakMode
    let showsTipsOnly: Bool
    let now: Date
    let bottomInset: CGFloat
    let onSelectDay: (Date) -> Void
    let popoverBinding: (Date) -> Binding<Bool>
    @ViewBuilder let dayPopover: (CalendarDayModel) -> DayPopover

    @State private var expanded: Set<Date> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(weeks) { week in
                        header(week)
                        ForEach(CalendarAgendaRow.rows(for: week.days, expanded: expanded)) { row in
                            rowView(row)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, bottomInset + 12)
            }
            .scrollIndicators(.hidden)
            .task(id: month) {
                expanded = []
                scrollToToday(proxy)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func scrollToToday(_ proxy: ScrollViewProxy) {
        let calendar = Calendar.current
        if calendar.isDate(month, equalTo: now, toGranularity: .month) {
            let rows = weeks.flatMap { CalendarAgendaRow.rows(for: $0.days) }
            let today = now.startOfDayLocal()
            guard let target = rows.last(where: { $0.id <= today })?.id else { return }
            proxy.scrollTo(target, anchor: .center)
        } else if let first = weeks.first?.days.first?.date {
            proxy.scrollTo(first, anchor: .bottom)
        }
    }

    private func header(_ week: CalendarWeekModel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(week.title)
                .payScopeFont(size: 17, weight: .heavy, relativeTo: .headline)
            Text(week.rangeText(monthFormat: .abbreviated))
                .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(CalendarText.hours(week.totals.seconds) + " h")
                .payScopeFont(size: 14, weight: .heavy, relativeTo: .subheadline)
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 4)
        .padding(.top, 14)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func rowView(_ row: CalendarAgendaRow) -> some View {
        Button {
            if row.isMerged {
                withAnimation(PayScopeMotion.standard(reduceMotion: reduceMotion)) {
                    _ = expanded.insert(row.id)
                }
            } else {
                onSelectDay(row.first.date)
            }
        } label: {
            HStack(spacing: 10) {
                dateColumn(row)
                    .frame(width: 48)
                if row.first.hasEntry {
                    entryCard(row)
                } else {
                    freeLine(row)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.98))
        .id(row.id)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(row.isMerged ? "\(row.first.type?.label ?? ""), \(row.days.count) Tage ab \(row.first.accessibilityText)" : row.first.accessibilityText)
        .accessibilityHint(row.isMerged ? "Einzelne Tage anzeigen" : "")
        .popover(isPresented: row.isMerged ? .constant(false) : popoverBinding(row.first.date)) {
            dayPopover(row.first)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func isToday(_ day: CalendarDayModel) -> Bool {
        Calendar.current.isDate(day.date, inSameDayAs: now)
    }

    private func dateColumn(_ row: CalendarAgendaRow) -> some View {
        let calendar = Calendar.current
        let first = calendar.component(.day, from: row.first.date)
        let last = calendar.component(.day, from: row.last.date)
        let weekday = CalendarText.weekdays[CalendarWeekModel.column(of: row.first.date)]
        let weekdays = row.isMerged ? "\(weekday)–\(CalendarText.weekdays[CalendarWeekModel.column(of: row.last.date)])" : weekday
        let number = row.isMerged ? "\(first)–\(last)" : "\(first)"
        let hasEntry = row.first.hasEntry
        let layout = hasEntry
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))

        return layout {
            Text(weekdays)
                .payScopeFont(size: 12, weight: .bold, relativeTo: .caption)
            Text(number)
                .payScopeFont(size: row.isMerged ? 16 : hasEntry ? 19 : 14, weight: hasEntry ? .heavy : .semibold, relativeTo: .body)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(isToday(row.first) ? palette.accent.text : hasEntry ? .primary : .secondary)
    }

    private func freeLine(_ row: CalendarAgendaRow) -> some View {
        HStack(spacing: 10) {
            Text(row.first.isHoliday ? "Feiertag" : "frei")
                .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(row.first.isHoliday ? palette.tone(for: .holiday).text : .secondary)
            Rectangle()
                .fill(palette.stroke)
                .frame(height: 1)
            if row.first.tipCents > 0 {
                Text("\(CalendarText.euro(row.first.tipCents)) Trinkgeld")
                    .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 34)
    }

    private func entryCard(_ row: CalendarAgendaRow) -> some View {
        let day = row.first
        let tone = palette.tone(for: day.type)
        let isFilled = isToday(day) && !row.isMerged
        let seconds = row.days.reduce(0) { $0 + $1.seconds(for: breakMode) }

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title(day))
                    .payScopeFont(size: 17, weight: .heavy, relativeTo: .body)
                Text(subtitle(row))
                    .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .opacity(isFilled ? 1 : 0.72)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 6) {
                    if day.issue != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(isFilled ? tone.onFill : .orange)
                    }
                    Image(systemName: day.type?.icon ?? "briefcase.fill")
                        .foregroundStyle(isFilled ? tone.onFill : tone.text)
                    Text(CalendarText.hours(seconds) + " h")
                }
                .payScopeFont(size: 16, weight: .heavy, relativeTo: .body)
                Text(showsTipsOnly
                     ? (row.totals.tipCents > 0 ? "\(CalendarText.euro(row.totals.tipCents)) Trinkgeld" : "ohne Trinkgeld")
                     : CalendarText.euro(row.totals.totalCents))
                    .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .opacity(isFilled ? 1 : 0.72)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(isFilled ? tone.onFill : .primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isFilled ? tone.fill : tone.tint)
        )
    }

    private func title(_ day: CalendarDayModel) -> String {
        guard day.hourRange != nil, let start = day.start, let end = day.end else {
            return day.type?.label ?? ""
        }
        return "\(CalendarText.time(start)) – \(CalendarText.time(end))"
    }

    private func subtitle(_ row: CalendarAgendaRow) -> String {
        let day = row.first
        if row.isMerged { return "\(row.days.count) Tage" }
        if isToday(day) {
            if let start = day.start, let end = day.end, day.hourRange != nil {
                if now < start { return "heute, in \(CalendarText.hours(Int(start.timeIntervalSince(now)))) h" }
                if now < end { return "läuft, noch \(CalendarText.hours(Int(end.timeIntervalSince(now)))) h" }
            }
            return "heute"
        }
        if Calendar.current.isDate(day.date, inSameDayAs: now.addingDays(1)) { return "morgen" }
        if day.tipCents > 0, !showsTipsOnly { return "davon \(CalendarText.euro(day.tipCents)) Trinkgeld" }
        return day.hourRange != nil ? (day.type?.label ?? "") : "1 Tag"
    }
}
