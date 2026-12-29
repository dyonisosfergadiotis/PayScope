import Foundation

/// Decides how much of a running month or year counts, so unfinished periods
/// are not compared against complete ones.
nonisolated enum PeriodMath {
    /// Months of the year that go into its monthly average, counted from January.
    /// A running year only uses completed months; January has to stand for itself.
    static func averagedMonthCount(
        forYearOf referenceMonth: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard calendar.isDate(referenceMonth, equalTo: now, toGranularity: .year) else { return 12 }
        return max(1, calendar.component(.month, from: now) - 1)
    }

    /// Exclusive end of the days that count towards the hours balance: the end
    /// of today in the running month, otherwise the end of the month.
    static func balanceEnd(
        for month: DateInterval,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        guard now >= month.start, now < month.end else { return month.end }
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? month.end
        return min(tomorrow, month.end)
    }
}
