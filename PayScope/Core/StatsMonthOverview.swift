import Foundation

/// Everything the statistics tab shows for one month.
nonisolated struct StatsMonthOverview: Sendable, Equatable {
    /// Pay earned from the start of the month through `day`; day 0 is the origin.
    struct PayPoint: Sendable, Equatable, Identifiable {
        let day: Int
        let cents: Int

        var id: Int { day }
    }

    struct DaySegment: Sendable, Equatable, Identifiable {
        let day: Int
        let type: DayType
        let seconds: Int
        let isPlanned: Bool

        var id: Int { day }
    }

    /// A calendar week, reduced to the days of the month.
    struct Week: Sendable, Equatable, Identifiable {
        let start: Date
        let number: Int
        let firstDay: Int
        var lastDay: Int
        var segments: [DaySegment] = []

        var id: Date { start }
        var seconds: Int { segments.reduce(0) { $0 + $1.seconds } }
    }

    struct TypeTotal: Sendable, Equatable, Identifiable {
        let type: DayType
        var seconds: Int
        var cents: Int

        var id: DayType { type }
    }

    struct Comparison: Sendable, Equatable {
        let differenceCents: Int
        /// The day both months are compared through, or nil for whole months.
        let throughDay: Int?
    }

    var totalSeconds = 0
    var totalCents = 0
    var activeDays = 0
    var daysInMonth = 30
    /// The last day that counts as earned: today in the running month, 0 in a
    /// future one and the whole month once it is over.
    var earnedThroughDay = 30
    var earnedCents = 0
    var typeTotals: [TypeTotal] = []
    var previousSeconds = 0
    var previousDaysInMonth = 30
    var payPoints: [PayPoint] = []
    var previousPayPoints: [PayPoint] = []
    var comparison: Comparison?
    var weeks: [Week] = []

    var isWholeMonth: Bool { earnedThroughDay == daysInMonth }
    var hasPlannedDays: Bool { weeks.contains { $0.segments.contains(where: \.isPlanned) } }

    var averageSecondsPerDay: Int {
        guard activeDays > 0 else { return 0 }
        return Int((Double(totalSeconds) / Double(activeDays)).rounded())
    }

    static func make(
        month: Date,
        entries: [CalculationInputSnapshot],
        settings: CalculationSettingsSnapshot,
        now: Date = Date(),
        calendar baseCalendar: Calendar = .current
    ) -> StatsMonthOverview {
        // Calendar weeks run Monday to Sunday, like the calendar tab.
        var calendar = baseCalendar
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4

        let monthStart = month.startOfMonthLocal(calendar: calendar)
        let previousStart = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        var context = CalculationService(calendar: calendar).makeContext(
            entrySnapshots: entries,
            settingsSnapshot: settings,
            calendar: calendar
        )
        let days = dayValues(monthStart: monthStart, context: &context, calendar: calendar)
        let previousDays = dayValues(monthStart: previousStart, context: &context, calendar: calendar)

        var overview = StatsMonthOverview()
        overview.daysInMonth = days.count
        overview.totalSeconds = days.reduce(0) { $0 + $1.seconds }
        overview.totalCents = days.reduce(0) { $0 + $1.cents }
        overview.activeDays = days.filter { $0.seconds > 0 }.count

        let today = earnedThroughDay(monthStart: monthStart, count: days.count, now: now, calendar: calendar)
        overview.earnedThroughDay = today
        overview.earnedCents = days.prefix(today).reduce(0) { $0 + $1.cents }
        overview.previousSeconds = previousDays.reduce(0) { $0 + $1.seconds }
        overview.previousDaysInMonth = previousDays.count
        overview.typeTotals = DayType.allCases.compactMap { type in
            let matching = days.filter { $0.type == type }
            let total = TypeTotal(
                type: type,
                seconds: matching.reduce(0) { $0 + $1.seconds },
                cents: matching.reduce(0) { $0 + $1.cents }
            )
            return total.seconds > 0 || total.cents > 0 ? total : nil
        }

        let lastDay = lastShownDay(days: days, monthStart: monthStart, now: now, calendar: calendar)
        overview.payPoints = payPoints(days.prefix(lastDay))
        overview.previousPayPoints = payPoints(previousDays[...])

        let previousTotal = overview.previousPayPoints.last?.cents ?? 0
        if overview.totalCents > 0, previousTotal > 0 {
            // Planned shifts would make a running month look better than it is.
            let isRunning = today > 0 && today < days.count
            let previousCents = isRunning
                ? overview.previousPayPoints[min(today, previousDays.count)].cents
                : previousTotal
            overview.comparison = Comparison(
                differenceCents: (isRunning ? overview.earnedCents : overview.totalCents) - previousCents,
                throughDay: isRunning ? today : nil
            )
        }

        for (offset, day) in days.enumerated() {
            let number = offset + 1
            let start = calendar.dateInterval(of: .weekOfYear, for: day.date)?.start ?? day.date
            if overview.weeks.last?.start != start {
                overview.weeks.append(
                    Week(
                        start: start,
                        number: calendar.component(.weekOfYear, from: day.date),
                        firstDay: number,
                        lastDay: number
                    )
                )
            }
            overview.weeks[overview.weeks.count - 1].lastDay = number
            if let type = day.type, day.seconds > 0 {
                overview.weeks[overview.weeks.count - 1].segments.append(
                    DaySegment(day: number, type: type, seconds: day.seconds, isPlanned: number > today)
                )
            }
        }
        return overview
    }

    private struct DayValue {
        let date: Date
        var type: DayType?
        let seconds: Int
        let cents: Int
    }

    private static func dayValues(
        monthStart: Date,
        context: inout CalculationContext,
        calendar: Calendar
    ) -> [DayValue] {
        let count = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 0
        return (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: monthStart)?
                .startOfDayLocal(calendar: calendar) else { return nil }
            guard let entry = context.entriesByDate[date], entry.isRealTrackedDay else {
                return DayValue(date: date, seconds: 0, cents: 0)
            }
            switch context.dayComputation(for: entry) {
            case let .ok(seconds, cents), let .warning(seconds, cents, _):
                return DayValue(date: date, type: entry.type, seconds: seconds, cents: cents)
            case .error:
                return DayValue(date: date, seconds: 0, cents: 0)
            }
        }
    }

    private static func earnedThroughDay(monthStart: Date, count: Int, now: Date, calendar: Calendar) -> Int {
        let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
        if now >= monthEnd { return count }
        return now >= monthStart ? calendar.component(.day, from: now) : 0
    }

    /// The line ends today, or at the last shift that is already planned, so its
    /// end always matches the month total.
    private static func lastShownDay(
        days: [DayValue],
        monthStart: Date,
        now: Date,
        calendar: Calendar
    ) -> Int {
        let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
        guard now < monthEnd else { return days.count }
        let lastEntryDay = (days.lastIndex { $0.cents > 0 }).map { $0 + 1 } ?? 0
        let today = now >= monthStart ? calendar.component(.day, from: now) : 0
        return min(days.count, max(today, lastEntryDay))
    }

    private static func payPoints(_ days: ArraySlice<DayValue>) -> [PayPoint] {
        var total = 0
        return [PayPoint(day: 0, cents: 0)] + days.enumerated().map { offset, day in
            total += day.cents
            return PayPoint(day: offset + 1, cents: total)
        }
    }
}
