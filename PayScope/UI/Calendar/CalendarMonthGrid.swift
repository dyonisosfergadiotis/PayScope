import SwiftUI

/// The selected day. Only the grid and the day card observe it, so a tap does
/// not rebuild the rest of the tab.
@MainActor
@Observable
final class CalendarDaySelectionState {
    var day: Date?

    func resolvedDay(in month: Date, default fallback: @autoclosure () -> Date) -> Date {
        if let day, Calendar.current.isDate(day, equalTo: month, toGranularity: .month) { return day }
        return fallback()
    }
}

/// One month as a white card; the rows fill the available height.
struct CalendarMonthGrid: View {
    let days: [CalendarDayModel]
    let selection: CalendarDaySelectionState
    let palette: CalendarPalette
    let displayMode: CalendarCellDisplayMode
    let breakMode: CalendarHoursBreakMode
    let showsTipsOnly: Bool
    let now: Date
    /// Second tap on the selected day.
    let onOpen: () -> Void

    var body: some View {
        let leading = days.first.map { CalendarWeekModel.column(of: $0.date) } ?? 0
        let rows = max(1, (leading + days.count + 6) / 7)
        let selected = days.first.map { first in
            selection.resolvedDay(in: first.date, default: Self.defaultDay(in: days, now: now))
        }

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(CalendarText.weekdays, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
            .accessibilityHidden(true)

            GeometryReader { proxy in
                let height = proxy.size.height / CGFloat(rows)
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                let index = row * 7 + column - leading
                                if days.indices.contains(index) {
                                    cell(days[index], isSelected: days[index].date == selected, height: height)
                                } else {
                                    Color.clear.accessibilityHidden(true)
                                }
                            }
                        }
                        .frame(height: height)
                        .overlay(alignment: .top) {
                            Rectangle()
                                .fill(Color.payScopeLine)
                                .frame(height: 0.5)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .dynamicTypeSize(.large)
        .sensoryFeedback(.selection, trigger: selection.day)
    }

    /// Today, otherwise the first day with an entry.
    static func defaultDay(in days: [CalendarDayModel], now: Date) -> Date {
        days.first { Calendar.current.isDate($0.date, inSameDayAs: now) }?.date
            ?? days.first(where: \.hasEntry)?.date
            ?? days.first?.date
            ?? now
    }

    private func cell(_ day: CalendarDayModel, isSelected: Bool, height: CGFloat) -> some View {
        Button {
            if isSelected {
                onOpen()
            } else {
                selection.day = day.date
            }
        } label: {
            CalendarMonthCell(
                day: day,
                isSelected: isSelected,
                isToday: Calendar.current.isDate(day.date, inSameDayAs: now),
                palette: palette,
                displayMode: displayMode,
                breakMode: breakMode,
                showsTipsOnly: showsTipsOnly,
                height: height
            )
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.94))
        .accessibilityLabel(day.accessibilityText)
        .accessibilityHint(isSelected ? "Bearbeiten" : "Tag auswählen")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CalendarMonthCell: View {
    @Environment(\.colorScheme) private var colorScheme

    let day: CalendarDayModel
    let isSelected: Bool
    let isToday: Bool
    let palette: CalendarPalette
    let displayMode: CalendarCellDisplayMode
    let breakMode: CalendarHoursBreakMode
    let showsTipsOnly: Bool
    let height: CGFloat

    var body: some View {
        let tone = showsTipsOnly ? palette.accent : palette.tone(for: day.type ?? (day.isHoliday ? .holiday : nil))
        let content = day.cellContent(displayMode: displayMode, breakMode: breakMode, showsTipsOnly: showsTipsOnly)
        // Two lines need more room than the usual capsule.
        let capsule: CGFloat = content.text.contains("\n") ? 32 : 22
        // Same number size in every cell, whatever the single day shows.
        let isTwoLined = displayMode == .startAndEndTime && !showsTipsOnly
        let circle = min(34, max(22, height - (isTwoLined ? 32 : 22) - 10))

        VStack(spacing: height > 74 ? 4 : 2) {
            Text("\(Calendar.current.component(.day, from: day.date))")
                .font(.system(size: circle >= 32 ? 19 : 16, weight: day.hasEntry || isSelected || isToday ? .semibold : .regular))
                .foregroundStyle(numberColor)
                .monospacedDigit()
                .frame(width: circle, height: circle)
                .background {
                    if isSelected {
                        Circle().fill(isToday ? palette.accent.fill : .primary)
                    }
                }
                .overlay(alignment: .topTrailing) { issueBadge }

            if !content.isEmpty {
                HStack(spacing: 2) {
                    if let icon = content.icon {
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    if !content.text.isEmpty {
                        Text(content.text)
                            .font(.system(size: capsule > 22 ? 11.5 : 13, weight: .semibold))
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .lineLimit(capsule > 22 ? 2 : 1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .foregroundStyle(tone.text)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity)
                .frame(height: capsule)
                .background(tone.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.horizontal, 2)
            }
        }
        .padding(.top, height > 74 ? 5 : 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
    }

    private var numberColor: Color {
        if isSelected {
            return isToday ? palette.accent.onFill : (colorScheme == .dark ? .black : .white)
        }
        if isToday { return palette.accent.text }
        if day.isHoliday { return palette.tone(for: .holiday).text }
        return day.hasEntry ? .primary : .secondary
    }

    @ViewBuilder
    private var issueBadge: some View {
        if let issue = day.issue {
            Image(systemName: issue == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(issue == .error ? .red : .orange)
                .offset(x: 5, y: -1)
        }
    }
}

/// What a month cell shows below its number.
struct CalendarCellContent: Equatable {
    var icon: String?
    var text = ""

    var isEmpty: Bool { icon == nil && text.isEmpty }
}

extension CalendarDayModel {
    func cellContent(
        displayMode: CalendarCellDisplayMode,
        breakMode: CalendarHoursBreakMode,
        showsTipsOnly: Bool
    ) -> CalendarCellContent {
        if showsTipsOnly {
            return CalendarCellContent(text: tipCents > 0 ? CalendarText.euro(tipCents) : "")
        }
        guard let type else {
            return CalendarCellContent(icon: isHoliday ? DayType.holiday.icon : nil)
        }
        if let start, let end, hourRange != nil {
            switch displayMode {
            case .startTime: return CalendarCellContent(text: CalendarText.time(start))
            case .endTime: return CalendarCellContent(text: CalendarText.time(end))
            case .startAndEndTime:
                return CalendarCellContent(text: CalendarText.time(start) + "\n" + CalendarText.time(end))
            case .dot, .hours, .pay: break
            }
        }
        switch displayMode {
        case .dot: return CalendarCellContent(icon: type.icon)
        case .pay: return CalendarCellContent(text: CalendarText.euro(payCents))
        default:
            let seconds = seconds(for: displayMode == .hours ? breakMode : .withoutBreak)
            return seconds > 0
                ? CalendarCellContent(text: CalendarText.hours(seconds))
                : CalendarCellContent(icon: type.icon)
        }
    }

    var accessibilityText: String {
        var parts = [date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE")))]
        if let type {
            parts.append(type.label)
            if let start, let end { parts.append("\(CalendarText.time(start)) bis \(CalendarText.time(end))") }
            parts.append("\(CalendarText.hours(paidSeconds)) Stunden")
        } else {
            parts.append(isHoliday ? "Feiertag" : "frei")
        }
        if tipCents > 0 { parts.append("\(CalendarText.euro(tipCents)) Trinkgeld") }
        if issue != nil { parts.append("Hinweis zur Berechnung") }
        return parts.joined(separator: ", ")
    }
}
