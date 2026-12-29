import Foundation

/// The plan the app hands to its widgets. It holds several weeks of finished
/// numbers, so a timeline stays correct for days without the app running.
nonisolated struct PayScopeWidgetSchedule: Codable, Equatable, Sendable {
    nonisolated struct Day: Codable, Equatable, Sendable, Identifiable {
        enum Kind: String, Codable, Sendable {
            /// Has a start and an end.
            case shift
            /// Vacation, holiday, sick leave or a day tracked without times.
            case allDay
        }

        var kind: Kind
        /// Local start of the day the entry belongs to.
        var day: Date
        var title: String
        var icon: String
        var start: Date?
        var end: Date?
        /// Credited time and pay of the complete day.
        var paidSeconds: Int
        var payCents: Int

        var id: Date { day }

        var interval: (start: Date, end: Date)? {
            guard kind == .shift, let start, let end, end > start else { return nil }
            return (start, end)
        }

        /// 0 before the shift, 1 after it. Days without times count immediately.
        func progress(at date: Date) -> Double {
            guard let interval else { return date >= day ? 1 : 0 }
            let total = interval.end.timeIntervalSince(interval.start)
            return min(max(date.timeIntervalSince(interval.start) / total, 0), 1)
        }

        func earnedCents(at date: Date) -> Int {
            Int((Double(payCents) * progress(at: date)).rounded())
        }

        func workedSeconds(at date: Date) -> Int {
            Int((Double(paidSeconds) * progress(at: date)).rounded())
        }
    }

    enum Status: Equatable, Sendable {
        case active(Day)
        case allDay(Day)
        case upcoming(Day)
        case empty
    }

    var accentRawValue: String
    var showsNextShift: Bool
    var showsAllDayStatus: Bool
    var days: [Day]

    // MARK: Queries

    func activeShift(at date: Date) -> Day? {
        days.filter { day in
            guard let interval = day.interval else { return false }
            return interval.start <= date && date < interval.end
        }
        .max { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    func upcomingShifts(after date: Date) -> [Day] {
        guard showsNextShift else { return [] }
        return days
            .filter { ($0.interval?.start ?? .distantPast) > date }
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
    }

    func status(at date: Date, calendar: Calendar = .current) -> Status {
        if let active = activeShift(at: date) { return .active(active) }
        if showsAllDayStatus,
           let today = days.first(where: { $0.kind == .allDay && calendar.isDate($0.day, inSameDayAs: date) }) {
            return .allDay(today)
        }
        if let next = upcomingShifts(after: date).first { return .upcoming(next) }
        return .empty
    }

    /// The entry whose pay counts as "today". A running night shift that began
    /// yesterday stays in front until it ends.
    func payDay(at date: Date, calendar: Calendar = .current) -> Day? {
        activeShift(at: date) ?? days.first { calendar.isDate($0.day, inSameDayAs: date) }
    }

    /// Monday to Sunday of the week around `date`, with nil for free days.
    func week(around date: Date, calendar: Calendar = .current) -> [(date: Date, day: Day?)] {
        let today = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: today) + 5) % 7
        return (0..<7).compactMap { index in
            guard let current = calendar.date(byAdding: .day, value: index - offset, to: today) else { return nil }
            return (current, days.first { calendar.isDate($0.day, inSameDayAs: current) })
        }
    }

    /// Every moment at which a widget has to look different, starting with `now`.
    /// Running clocks and progress bars animate on their own between these.
    func timelineDates(
        from now: Date,
        horizon: TimeInterval = 3 * 86_400,
        payStep: TimeInterval = 15 * 60,
        limit: Int = 90,
        calendar: Calendar = .current
    ) -> [Date] {
        let last = now.addingTimeInterval(horizon)
        var dates: Set<Date> = []

        var midnight = calendar.startOfDay(for: now)
        while let next = calendar.date(byAdding: .day, value: 1, to: midnight), next <= last {
            dates.insert(next)
            midnight = next
        }

        for interval in days.compactMap(\.interval) where interval.end > now && interval.start <= last {
            dates.insert(interval.start)
            dates.insert(interval.end)
            // The inline and rectangular widgets switch from a date to a countdown here.
            dates.insert(interval.start.addingTimeInterval(-PayScopeWidgetSchedule.countdownWindow))

            var step = interval.start.addingTimeInterval(payStep)
            while step < interval.end {
                dates.insert(step)
                step += payStep
            }
        }

        let upcoming = dates.filter { $0 > now && $0 <= last }.sorted()
        return [now] + upcoming.prefix(max(0, limit - 1))
    }

    /// Countdowns only make sense shortly before a shift; earlier the date is clearer.
    static let countdownWindow: TimeInterval = 12 * 3_600
}

/// App group storage shared by the app and the widget extension.
nonisolated enum PayScopeWidgetStore {
    static let appGroupIdentifier = "group.DyonisosFergadiotis.PayScope"
    private static let scheduleKey = "payscope.widgetSchedule.v2"
    private static let pushTokenKey = "payscope.widgetPushToken"

    static var pushToken: String? {
        UserDefaults(suiteName: appGroupIdentifier)?.string(forKey: pushTokenKey)
    }

    static func savePushToken(_ token: Data?) {
        let hex = token.map { $0.map { String(format: "%02x", $0) }.joined() }
        UserDefaults(suiteName: appGroupIdentifier)?.set(hex, forKey: pushTokenKey)
    }

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: appGroupIdentifier)) -> PayScopeWidgetSchedule? {
        guard let data = defaults?.data(forKey: scheduleKey) else { return nil }
        return try? JSONDecoder().decode(PayScopeWidgetSchedule.self, from: data)
    }

    /// Returns false when nothing changed, so callers can save the reload budget.
    @discardableResult
    static func save(
        _ schedule: PayScopeWidgetSchedule,
        to defaults: UserDefaults? = UserDefaults(suiteName: appGroupIdentifier)
    ) -> Bool {
        guard let defaults, load(from: defaults) != schedule,
              let data = try? JSONEncoder().encode(schedule) else { return false }
        defaults.set(data, forKey: scheduleKey)
        return true
    }
}
