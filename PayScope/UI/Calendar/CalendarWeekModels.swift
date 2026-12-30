import SwiftUI

/// Everything the new calendar layouts need to know about one day.
struct CalendarDayModel: Identifiable, Equatable {
    enum Issue: Equatable {
        case warning
        case error
    }

    let date: Date
    var type: DayType?
    var isHoliday = false
    var start: Date?
    var end: Date?
    var paidSeconds = 0
    var presenceSeconds = 0
    var payCents = 0
    var tipCents = 0
    var issue: Issue?

    var id: Date { date }
    var hasEntry: Bool { type != nil }

    /// Hours from the start of the day; shifts past midnight end above 24.
    var hourRange: ClosedRange<Double>? {
        guard let start, let end, end > start else { return nil }
        let calendar = Calendar.current
        func hours(_ value: Date) -> Double {
            let days = calendar.dateComponents([.day], from: date, to: value.startOfDayLocal(calendar: calendar)).day ?? 0
            let time = calendar.dateComponents([.hour, .minute], from: value)
            return Double(days * 24 + (time.hour ?? 0)) + Double(time.minute ?? 0) / 60
        }
        let lower = hours(start)
        let upper = hours(end)
        return upper > lower ? lower...upper : nil
    }

    /// Vacation, holiday, sick days and hours without clock times.
    var isCredited: Bool {
        hasEntry && hourRange == nil
    }

    var isWorkShift: Bool {
        type == .work || type == .manual
    }

    func isPlanned(at now: Date) -> Bool {
        (start ?? date) > now
    }

    func seconds(for breakMode: CalendarHoursBreakMode) -> Int {
        breakMode == .withBreak ? presenceSeconds : paidSeconds
    }

    /// Elapsed part of the shift, breaks included: 0 before it, 1 after it.
    func progress(at now: Date) -> Double {
        guard let start, let end, end > start else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }

    /// Time until the running shift ends or the next one starts. Other days have none.
    func countdownText(nextShiftStart: Date?, now: Date) -> String? {
        guard isWorkShift, hourRange != nil, let start, let end else { return nil }
        if start <= now, now < end { return "noch \(Self.remaining(until: end, from: now))" }
        guard start > now, start == nextShiftStart else { return nil }
        return "in \(Self.remaining(until: start, from: now))"
    }

    private static func remaining(until date: Date, from now: Date) -> String {
        // Rounded up, so the last minute does not read 0:00.
        let seconds = Int((date.timeIntervalSince(now) / 60).rounded(.up)) * 60
        guard seconds >= 48 * 3600 else { return CalendarText.hours(seconds) + " h" }
        let days = Calendar.current.dateComponents([.day], from: now.startOfDayLocal(), to: date.startOfDayLocal()).day ?? 0
        return "\(days) Tagen"
    }
}

struct CalendarPeriodTotals: Equatable {
    var seconds = 0
    var payCents = 0
    var tipCents = 0
    var shiftCount = 0

    var totalCents: Int { payCents + tipCents }

    /// A shift stores the day's tip total next to the separate tip entries, so
    /// both describe the same money and must not be added up.
    nonisolated static func dailyTips(entryAmounts: [Date: Int], tipAmounts: [Date: Int]) -> [Date: Int] {
        entryAmounts.merging(tipAmounts, uniquingKeysWith: max)
    }

    init() {}

    init(days: [CalendarDayModel]) {
        for day in days {
            seconds += day.paidSeconds
            payCents += day.payCents
            tipCents += day.tipCents
            if day.isWorkShift { shiftCount += 1 }
        }
    }
}

/// One calendar week, reduced to the days of the displayed month.
struct CalendarWeekModel: Identifiable, Equatable {
    let start: Date
    let number: Int
    let days: [CalendarDayModel]

    var id: Date { start }
    var totals: CalendarPeriodTotals { CalendarPeriodTotals(days: days) }

    var title: String { "KW \(number)" }

    static func calendar(_ base: Calendar = .current) -> Calendar {
        var calendar = base
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func weeks(
        of month: Date,
        calendar base: Calendar = .current,
        day: (Date) -> CalendarDayModel
    ) -> [CalendarWeekModel] {
        let calendar = calendar(base)
        let monthStart = month.startOfMonthLocal(calendar: calendar)
        guard let count = calendar.range(of: .day, in: .month, for: monthStart)?.count else { return [] }
        let dates = (0..<count).map { monthStart.addingDays($0, calendar: calendar).startOfDayLocal(calendar: calendar) }
        let grouped = Dictionary(grouping: dates) { date in
            calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        }
        return grouped.keys.sorted().map { start in
            CalendarWeekModel(
                start: start,
                number: calendar.component(.weekOfYear, from: start),
                days: (grouped[start] ?? []).map(day)
            )
        }
    }

    /// Monday is column 0.
    static func column(of date: Date, calendar base: Calendar = .current) -> Int {
        (base.component(.weekday, from: date) + 5) % 7
    }

    func rangeText(monthFormat: Date.FormatStyle.Symbol.Month = .wide) -> String {
        guard let first = days.first?.date, let last = days.last?.date else { return "" }
        let locale = Locale(identifier: "de_DE")
        let month = last.formatted(.dateTime.month(monthFormat).locale(locale))
        let lastDay = Calendar.current.component(.day, from: last)
        guard first != last else { return "\(lastDay). \(month)" }
        return "\(Calendar.current.component(.day, from: first)). – \(lastDay). \(month)"
    }
}

/// A row of the agenda: one day, or consecutive days credited the same way.
struct CalendarAgendaRow: Identifiable, Equatable {
    let days: [CalendarDayModel]

    var id: Date { first.date }
    var first: CalendarDayModel { days[0] }
    var last: CalendarDayModel { days[days.count - 1] }
    var isMerged: Bool { days.count > 1 }
    var totals: CalendarPeriodTotals { CalendarPeriodTotals(days: days) }

    static func rows(for days: [CalendarDayModel], expanded: Set<Date> = []) -> [CalendarAgendaRow] {
        var groups: [[CalendarDayModel]] = []
        for day in days {
            if let previous = groups.last?.last,
               previous.isCredited, day.isCredited,
               previous.type == day.type,
               !day.isWorkShift,
               previous.issue == nil, day.issue == nil,
               let start = groups.last?.first?.date, !expanded.contains(start) {
                groups[groups.count - 1].append(day)
            } else {
                groups.append([day])
            }
        }
        return groups.map(CalendarAgendaRow.init)
    }
}

enum CalendarText {
    static func hours(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        return "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    /// Whole hours drop the minutes, so they can be set larger.
    static func compactHours(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        return minutes % 60 == 0 ? "\(minutes / 60)" : hours(seconds)
    }

    static func time(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return "\(parts.hour ?? 0):" + String(format: "%02d", parts.minute ?? 0)
    }

    static func euro(_ cents: Int) -> String {
        euroFormatter.string(from: NSNumber(value: Double(cents) / 100)) ?? "0 €"
    }

    private static let euroFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        formatter.maximumFractionDigits = 0
        formatter.roundingMode = .halfUp
        return formatter
    }()

    static let weekdays = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
}

/// Category colours in the variants the calendar needs, with readable contrast.
struct CalendarPalette {
    struct Tone {
        let fill: Color
        let onFill: Color
        let text: Color
        let tint: Color
    }

    let accent: Tone
    let card: Color
    let stroke: Color
    private let tones: [DayType: Tone]

    init(settings: Settings, colorScheme: ColorScheme, contrast: ColorSchemeContrast) {
        let isDark = colorScheme == .dark
        let highContrast = contrast == .increased
        let surface: Color = isDark ? Color(red: 0.11, green: 0.11, blue: 0.118) : .white
        var environment = EnvironmentValues()
        environment.colorScheme = colorScheme

        func tone(_ color: Color) -> Tone {
            let fill = color.resolve(in: environment)
            let onFill: Color = Self.luminance(fill) > 0.32 ? Color(white: 0.08) : .white
            let target: Color = isDark ? .white : .black
            let surfaceLuminance = Self.luminance(surface.resolve(in: environment))
            var text = color
            for step in 0...8 {
                text = color.mix(with: target, by: Double(step) * 0.1)
                let luminance = Self.luminance(text.resolve(in: environment))
                let ratio = (max(luminance, surfaceLuminance) + 0.05) / (min(luminance, surfaceLuminance) + 0.05)
                if ratio >= (highContrast ? 7 : 5) { break }
            }
            return Tone(fill: color, onFill: onFill, text: text, tint: color.opacity(isDark ? 0.24 : 0.14))
        }

        accent = tone(settings.themeAccent.color)
        tones = Dictionary(uniqueKeysWithValues: DayType.allCases.map { type in
            // Work follows the accent until it gets a colour of its own.
            let color = type == .work && settings.workCategoryColor == nil
                ? settings.themeAccent.color
                : settings.categoryColor(for: type)
            return (type, tone(color))
        })
        card = surface
        stroke = Color.primary.opacity(highContrast ? 0.5 : (isDark ? 0.12 : 0.075))
    }

    func tone(for type: DayType?) -> Tone {
        type.flatMap { tones[$0] } ?? accent
    }

    private static func luminance(_ color: Color.Resolved) -> Double {
        0.2126 * Double(color.linearRed) + 0.7152 * Double(color.linearGreen) + 0.0722 * Double(color.linearBlue)
    }
}
