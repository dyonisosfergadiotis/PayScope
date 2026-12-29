import SwiftUI

/// A month as one card per week. Selecting a week lets its card grow into a
/// time grid: every element keeps its identity and only changes its frame.
struct CalendarWeeksView<DayPopover: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let weeks: [CalendarWeekModel]
    let selectedWeek: Date?
    let palette: CalendarPalette
    let displayMode: CalendarCellDisplayMode
    let breakMode: CalendarHoursBreakMode
    let showsTipsOnly: Bool
    let now: Date
    let onSelectWeek: (Date?) -> Void
    let onStepWeek: (Int) -> Void
    let onSelectDay: (Date) -> Void
    let popoverBinding: (Date) -> Binding<Bool>
    @ViewBuilder let dayPopover: (CalendarDayModel) -> DayPopover

    var body: some View {
        GeometryReader { proxy in
            let layout = CalendarWeeksLayout(size: proxy.size, weeks: weeks, selectedWeek: selectedWeek)

            ZStack(alignment: .topLeading) {
                ForEach(Array(weeks.enumerated()), id: \.element.id) { row, week in
                    card(row: row, week: week, layout: layout)
                }

                hourLines(layout)
                columnTitles(layout)

                ForEach(Array(weeks.enumerated()), id: \.element.id) { row, week in
                    ForEach(week.days) { day in
                        dayCell(day, row: row, layout: layout)
                    }
                }

                ForEach(Array(weeks.enumerated()), id: \.element.id) { row, week in
                    weekButton(week, row: row, layout: layout)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            // Without movement the two states cross-fade instead of morphing.
            .id(reduceMotion ? layout.isOpen : false)
            .transition(.opacity)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .contentShape(Rectangle())
        .simultaneousGesture(weekSwipe, isEnabled: selectedWeek != nil)
    }

    private var weekSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let x = value.predictedEndTranslation.width
                guard abs(value.translation.width) > abs(value.translation.height) * 1.4, abs(x) > 70 else { return }
                onStepWeek(x < 0 ? 1 : -1)
            }
    }

    private func card(row: Int, week: CalendarWeekModel, layout: CalendarWeeksLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return shape
            .fill(palette.card)
            .overlay(shape.strokeBorder(palette.stroke, lineWidth: 1))
            .placed(in: layout.cardFrame(row: row))
            .opacity(layout.isHidden(row: row) ? 0 : 1)
            .accessibilityHidden(true)
    }

    private func hourLines(_ layout: CalendarWeeksLayout) -> some View {
        ForEach(layout.hourTicks, id: \.self) { hour in
            HStack(spacing: 5) {
                Text("\(hour > 24 ? hour - 24 : hour)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 20, alignment: .trailing)
                Rectangle()
                    .fill(Color.primary.opacity(0.09))
                    .frame(height: 1)
            }
            .placed(in: CGRect(x: 6, y: layout.y(forHour: Double(hour)) - 8, width: max(0, layout.size.width - 16), height: 16))
        }
        .opacity(layout.isOpen ? 1 : 0)
        .animation(reduceMotion ? nil : PayScopeMotion.fade.delay(layout.isOpen ? 0.14 : 0), value: layout.isOpen)
        .accessibilityHidden(true)
    }

    private func columnTitles(_ layout: CalendarWeeksLayout) -> some View {
        Group {
            ForEach(0..<7, id: \.self) { column in
                Text(CalendarText.weekdays[column])
                    .placed(in: layout.weekdayFrame(column: column))
            }
            Text("Woche")
                .placed(in: CGRect(x: layout.weekButtonX, y: 0, width: CalendarWeeksLayout.weekButtonWidth, height: 18))
                .opacity(layout.isOpen ? 0 : 1)
        }
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func dayCell(_ day: CalendarDayModel, row: Int, layout: CalendarWeeksLayout) -> some View {
        let column = CalendarWeekModel.column(of: day.date)
        let isOpen = layout.isOpen(row: row)
        let isHidden = layout.isHidden(row: row)
        let frame = layout.dayFrame(row: row, column: column)
        let content = layout.contentFrame(for: day, row: row)

        return Button {
            onSelectDay(day.date)
        } label: {
            ZStack(alignment: .topLeading) {
                Color.clear
                dayNumber(day)
                    .placed(in: layout.numberFrame(row: row))
                CalendarDayContent(
                    day: day,
                    tone: palette.tone(for: day.isHoliday ? .holiday : day.type),
                    accent: palette.accent,
                    isOpen: isOpen,
                    isPlanned: day.isPlanned(at: now),
                    height: content.height,
                    displayMode: displayMode,
                    breakMode: breakMode,
                    showsTipsOnly: showsTipsOnly
                )
                .placed(in: content)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.94))
        .placed(in: frame)
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        .accessibilityLabel(day.accessibilityText)
        .popover(
            isPresented: popoverBinding(day.date),
            attachmentAnchor: .rect(.rect(CGRect(origin: frame.origin, size: frame.size))),
            arrowEdge: row < weeks.count / 2 ? .top : .bottom
        ) {
            dayPopover(day)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func dayNumber(_ day: CalendarDayModel) -> some View {
        let isToday = Calendar.current.isDate(day.date, inSameDayAs: now)
        let color: Color = {
            if isToday { return palette.accent.onFill }
            if day.isHoliday { return palette.tone(for: .holiday).text }
            return day.hasEntry ? .primary : .secondary
        }()

        return Text("\(Calendar.current.component(.day, from: day.date))")
            .font(.system(size: 15, weight: day.hasEntry || isToday ? .heavy : .semibold, design: .rounded))
            .foregroundStyle(color)
            .monospacedDigit()
            .frame(width: 28, height: 28)
            .background {
                if isToday {
                    Circle().fill(palette.accent.fill)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let issue = day.issue {
                    Image(systemName: issue == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(issue == .error ? .red : .orange)
                        .offset(x: 4, y: -1)
                }
            }
    }

    private func weekButton(_ week: CalendarWeekModel, row: Int, layout: CalendarWeeksLayout) -> some View {
        let isSelected = layout.isOpen(row: row)
        let isOpen = layout.isOpen
        let totals = week.totals
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)

        return Button {
            onSelectWeek(isSelected ? nil : week.start)
        } label: {
            VStack(spacing: 0) {
                Text(week.title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Text(isOpen ? CalendarText.hours(totals.seconds) : CalendarText.hours(totals.seconds) + " h")
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .padding(.top, 1)
                Text(CalendarText.euro(totals.totalCents))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(height: isOpen ? 0 : 16)
                    .opacity(isOpen ? 0 : 1)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 4)
            .foregroundStyle(isSelected ? palette.accent.onFill : .primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(isSelected ? palette.accent.fill : isOpen ? .clear : palette.accent.tint))
            .glassEffect(isOpen && !isSelected ? .regular.interactive() : .identity, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.95))
        .placed(in: layout.weekButtonFrame(row: row))
        .accessibilityLabel("Kalenderwoche \(week.number)")
        .accessibilityValue("\(CalendarText.hours(totals.seconds)) Stunden, \(CalendarText.euro(totals.totalCents))")
        .accessibilityHint(isSelected ? "Zurück zum Monat" : "Woche öffnen")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The hours of a day: a plain number in the month, a time bar in the week.
private struct CalendarDayContent: View {
    let day: CalendarDayModel
    let tone: CalendarPalette.Tone
    let accent: CalendarPalette.Tone
    let isOpen: Bool
    let isPlanned: Bool
    let height: CGFloat
    let displayMode: CalendarCellDisplayMode
    let breakMode: CalendarHoursBreakMode
    let showsTipsOnly: Bool

    var body: some View {
        let isFilled = isOpen && day.hourRange != nil && !isPlanned
        let shape = RoundedRectangle(cornerRadius: isOpen ? 13 : 10, style: .continuous)

        ZStack(alignment: .bottom) {
            shape.fill(isFilled ? AnyShapeStyle(tone.fill) : AnyShapeStyle(tone.tint))
                .opacity(isOpen && day.hasEntry ? 1 : 0)

            label
                .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
                .padding(.bottom, isOpen && height > 40 ? 3 : 0)
        }
        .overlay(alignment: .top) { times }
        .foregroundStyle(isFilled ? tone.onFill : showsTipsOnly ? accent.text : tone.text)
        .clipShape(shape)
    }

    @ViewBuilder
    private var times: some View {
        if let start = day.start, let end = day.end, day.hourRange != nil {
            VStack(spacing: 1) {
                Text(CalendarText.time(start))
                    .fontWeight(.heavy)
                if height >= 78 {
                    Text(CalendarText.time(end))
                        .fontWeight(.semibold)
                }
            }
            .font(.system(size: 12, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, 8)
            .opacity(isOpen && height >= 56 ? 1 : 0)
        }
    }

    private var label: some View {
        let value = text
        let isLarge = value.count <= 2

        return HStack(spacing: 2) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: value.isEmpty ? 17 : isLarge ? 12 : 9, weight: .bold))
            }
            if !value.isEmpty {
                Text(value)
                    .font(.system(size: isLarge ? 19 : value.contains("\n") ? 10.5 : 13, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .lineLimit(value.contains("\n") ? 2 : 1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private var icon: String? {
        guard !showsTipsOnly else { return nil }
        guard let type = day.type else { return day.isHoliday ? DayType.holiday.icon : nil }
        if type != .work || (displayMode == .dot && !isOpen) { return type.icon }
        return nil
    }

    private var text: String {
        if showsTipsOnly {
            return day.tipCents > 0 ? CalendarText.euro(day.tipCents) : ""
        }
        guard day.hasEntry else { return "" }
        if !isOpen, let start = day.start, let end = day.end, day.hourRange != nil {
            switch displayMode {
            case .startTime: return CalendarText.time(start)
            case .endTime: return CalendarText.time(end)
            case .startAndEndTime: return CalendarText.time(start) + "\n" + CalendarText.time(end)
            case .dot: return ""
            case .hours, .pay: break
            }
        } else if !isOpen, displayMode == .dot {
            return ""
        }
        let seconds = day.seconds(for: displayMode == .hours ? breakMode : .withoutBreak)
        return seconds > 0 ? CalendarText.compactHours(seconds) : ""
    }
}

/// Frames for both states of the week cards.
struct CalendarWeeksLayout {
    static let weekButtonWidth: CGFloat = 68
    private static let headerHeight: CGFloat = 24
    private static let gap: CGFloat = 8
    private static let stripHeight: CGFloat = 50
    private static let gridLeading: CGFloat = 30

    let size: CGSize
    let rowCount: Int
    let selectedRow: Int?
    let hours: ClosedRange<Int>

    init(size: CGSize, weeks: [CalendarWeekModel], selectedWeek: Date?) {
        self.size = size
        rowCount = max(1, weeks.count)
        selectedRow = selectedWeek.flatMap { week in weeks.firstIndex { $0.start == week } }
        let days = selectedRow.map { weeks[$0].days } ?? weeks.flatMap(\.days)
        let ranges = days.compactMap(\.hourRange)
        let lower = min(8, Int((ranges.map(\.lowerBound).min() ?? 8).rounded(.down)))
        let upper = max(20, Int((ranges.map(\.upperBound).max() ?? 20).rounded(.up)))
        hours = lower...upper
    }

    var isOpen: Bool { selectedRow != nil }
    func isOpen(row: Int) -> Bool { selectedRow == row }
    func isHidden(row: Int) -> Bool { isOpen && selectedRow != row }

    // Month

    var rowHeight: CGFloat {
        let available = size.height - Self.headerHeight - Self.gap * CGFloat(rowCount - 1)
        return min(116, max(1, available / CGFloat(rowCount)))
    }

    private func rowY(_ row: Int) -> CGFloat {
        Self.headerHeight + CGFloat(row) * (rowHeight + Self.gap)
    }

    var weekButtonX: CGFloat { size.width - Self.weekButtonWidth - 6 }
    private var monthColumnWidth: CGFloat { max(1, (weekButtonX - 9) / 7) }

    // Week

    private var cardTop: CGFloat { Self.stripHeight + 12 }
    private var openHeight: CGFloat { max(1, size.height - cardTop) }
    private var weekColumnWidth: CGFloat { max(1, (size.width - Self.gridLeading - 5) / 7) }
    private var gridTop: CGFloat { cardTop + 72 }
    private var gridBottom: CGFloat { max(gridTop + 1, size.height - 16) }

    func y(forHour hour: Double) -> CGFloat {
        let span = Double(hours.upperBound - hours.lowerBound)
        return gridTop + CGFloat((hour - Double(hours.lowerBound)) / span) * (gridBottom - gridTop)
    }

    var hourTicks: [Int] {
        let step = hours.count > 19 ? 3 : 2
        return Array(stride(from: hours.lowerBound, through: hours.upperBound, by: step))
    }

    // Elements

    func cardFrame(row: Int) -> CGRect {
        let resting = CGRect(x: 0, y: rowY(row), width: size.width, height: rowHeight)
        guard isOpen else { return resting }
        return isOpen(row: row)
            ? CGRect(x: 0, y: cardTop, width: size.width, height: openHeight)
            : resting.insetBy(dx: 8, dy: 6)
    }

    func weekdayFrame(column: Int) -> CGRect {
        isOpen
            ? CGRect(x: Self.gridLeading + CGFloat(column) * weekColumnWidth, y: cardTop + 9, width: weekColumnWidth, height: 18)
            : CGRect(x: 5 + CGFloat(column) * monthColumnWidth, y: 0, width: monthColumnWidth, height: 18)
    }

    func dayFrame(row: Int, column: Int) -> CGRect {
        isOpen(row: row)
            ? CGRect(x: Self.gridLeading + CGFloat(column) * weekColumnWidth, y: cardTop + 28, width: weekColumnWidth, height: openHeight - 34)
            : CGRect(x: 5 + CGFloat(column) * monthColumnWidth, y: rowY(row), width: monthColumnWidth, height: rowHeight)
    }

    /// Relative to the day frame.
    func numberFrame(row: Int) -> CGRect {
        isOpen(row: row)
            ? CGRect(x: 0, y: 0, width: weekColumnWidth, height: 28)
            : CGRect(x: 0, y: monthContentTop, width: monthColumnWidth, height: 28)
    }

    private var monthContentTop: CGFloat { max(2, (rowHeight - 62) / 2) }

    /// Relative to the day frame.
    func contentFrame(for day: CalendarDayModel, row: Int) -> CGRect {
        guard isOpen(row: row) else {
            return CGRect(x: 0, y: monthContentTop + 32, width: monthColumnWidth, height: 30)
        }
        let origin = cardTop + 28
        guard let range = day.hourRange else {
            return CGRect(x: 2, y: gridTop - origin, width: weekColumnWidth - 4, height: gridBottom - gridTop)
        }
        let top = y(forHour: range.lowerBound)
        let height = max(30, y(forHour: range.upperBound) - top)
        return CGRect(x: 2, y: min(top, gridBottom - height) - origin, width: weekColumnWidth - 4, height: height)
    }

    func weekButtonFrame(row: Int) -> CGRect {
        guard isOpen else {
            return CGRect(x: weekButtonX, y: rowY(row) + 6, width: Self.weekButtonWidth, height: max(1, rowHeight - 12))
        }
        let spacing: CGFloat = 6
        let width = (size.width - spacing * CGFloat(rowCount - 1)) / CGFloat(rowCount)
        return CGRect(x: CGFloat(row) * (width + spacing), y: 0, width: width, height: Self.stripHeight)
    }
}

private extension View {
    func placed(in frame: CGRect) -> some View {
        self.frame(width: max(0, frame.width), height: max(0, frame.height))
            .offset(x: frame.minX, y: frame.minY)
    }
}

extension CalendarDayModel {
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
