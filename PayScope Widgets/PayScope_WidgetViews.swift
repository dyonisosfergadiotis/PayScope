import SwiftUI
import WidgetKit

// Views of the Lock Screen and Home Screen widgets. WidgetKit renders each entry
// once, ahead of time: everything here derives from `entry.date`, never from the
// current time, and only timer texts and timer progress views move by themselves.

struct PayScopeWidgetEntry: TimelineEntry {
    let date: Date
    /// nil until the app has run once and stored a plan.
    let schedule: PayScopeWidgetSchedule?

    var status: PayScopeWidgetSchedule.Status { schedule?.status(at: date) ?? .empty }
    var hasSchedule: Bool { schedule != nil }
    var accent: Color { WidgetPalette.accent(schedule?.accentRawValue ?? "monochrome") }

    func countdown(to end: Date) -> ClosedRange<Date> { date...max(date, end) }

    func isCountingDown(to start: Date) -> Bool {
        start.timeIntervalSince(date) <= PayScopeWidgetSchedule.countdownWindow
    }
}

enum WidgetPalette {
    static func accent(_ rawValue: String) -> Color {
        switch rawValue {
        case "blue": .blue
        case "green": .green
        case "purple": .purple
        case "orange": .orange
        case "pink": Color(red: 1.0, green: 0.36, blue: 0.64)
        case "teal": .teal
        case "red": .red
        case "indigo": .indigo
        case "mint": Color(red: 0.22, green: 0.78, blue: 0.56)
        case "sage": Color(red: 0.46, green: 0.72, blue: 0.30)
        case "sky": Color(red: 0.24, green: 0.58, blue: 0.92)
        case "aqua": Color(red: 0.16, green: 0.72, blue: 0.78)
        case "lavender": Color(red: 0.52, green: 0.42, blue: 0.88)
        case "lilac": Color(red: 0.70, green: 0.38, blue: 0.86)
        case "blush": Color(red: 0.90, green: 0.32, blue: 0.54)
        case "peach": Color(red: 0.94, green: 0.52, blue: 0.30)
        case "butter": Color(red: 0.88, green: 0.70, blue: 0.16)
        case "coral": Color(red: 0.90, green: 0.34, blue: 0.30)
        default: .primary
        }
    }
}

enum WidgetText {
    private static let locale = Locale(identifier: "de_DE")

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static func time(_ date: Date) -> String { format(date, "HH:mm") }
    static func weekday(_ date: Date) -> String {
        format(date, "EEEEEE").replacingOccurrences(of: ".", with: "")
    }
    static func dayNumber(_ date: Date) -> String { format(date, "d") }

    static func range(_ start: Date, _ end: Date) -> String { "\(time(start)) – \(time(end))" }

    /// "Heute", "Morgen", then the weekday, then the date once weekdays repeat.
    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let distance = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch distance {
        case 0: return "Heute"
        case 1: return "Morgen"
        case 2...6: return format(date, "EEEE")
        default: return format(date, "EE d. MMM")
        }
    }

    static func shortDay(_ date: Date, now: Date) -> String {
        let label = day(date, now: now)
        return label == format(date, "EEEE") ? weekday(date) : label
    }

    static func hours(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        return String(format: "%d:%02d h", minutes / 60, minutes % 60)
    }

    static func euros(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "EUR").locale(locale))
    }
}

// MARK: - Lock Screen

/// The inline slot shows exactly one symbol and one text and drops or blanks
/// anything more elaborate, so every state is a plain `Label`.
struct InlineWidgetView: View {
    let entry: PayScopeWidgetEntry

    var body: some View {
        switch entry.status {
        case let .active(shift):
            Label {
                Text("bis \(WidgetText.time(shift.end ?? entry.date)) · \(timerInterval: entry.countdown(to: shift.end ?? entry.date), countsDown: true)")
            } icon: {
                Image(systemName: shift.icon)
            }
        case let .allDay(day):
            Label("Heute \(day.title)", systemImage: day.icon)
        case let .upcoming(shift):
            let start = shift.start ?? entry.date
            if entry.isCountingDown(to: start) {
                Label {
                    Text("ab \(WidgetText.time(start)) · \(timerInterval: entry.countdown(to: start), countsDown: true)")
                } icon: {
                    Image(systemName: shift.icon)
                }
            } else {
                Label("\(WidgetText.shortDay(start, now: entry.date)) \(WidgetText.time(start))", systemImage: shift.icon)
            }
        case .empty:
            Label(entry.hasSchedule ? "Keine Schicht" : "PayScope öffnen", systemImage: "calendar")
        }
    }
}

struct RectangularWidgetView: View {
    let entry: PayScopeWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            switch entry.status {
            case let .active(shift):
                header(shift.title, icon: shift.icon)
                timer(to: shift.end ?? entry.date)
                if let interval = shift.interval {
                    ShiftProgress(interval: interval)
                        .padding(.top, 2)
                    HStack {
                        Text(WidgetText.time(interval.start))
                        Spacer()
                        Text(WidgetText.time(interval.end))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            case let .allDay(day):
                header("Heute", icon: day.icon)
                Text(day.title).font(.title2.bold())
                if let next = entry.schedule?.upcomingShifts(after: entry.date).first?.start {
                    detail("Danach \(WidgetText.shortDay(next, now: entry.date)), \(WidgetText.time(next))")
                }
            case let .upcoming(shift):
                let start = shift.start ?? entry.date
                let end = shift.end ?? start
                if entry.isCountingDown(to: start) {
                    header("\(shift.title) in", icon: shift.icon)
                    timer(to: start)
                    detail("\(WidgetText.day(start, now: entry.date)), \(WidgetText.range(start, end))")
                } else {
                    header("Nächste Schicht", icon: shift.icon)
                    Text(WidgetText.day(start, now: entry.date)).font(.title2.bold())
                    detail(WidgetText.range(start, end))
                }
            case .empty:
                header("PayScope", icon: "calendar")
                Text(entry.hasSchedule ? "Keine Schicht geplant" : "App einmal öffnen")
                    .font(.headline)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func header(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .widgetAccentable()
    }

    private func timer(to end: Date) -> some View {
        Text(timerInterval: entry.countdown(to: end), countsDown: true)
            .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }
}

struct CircularWidgetView: View {
    let entry: PayScopeWidgetEntry

    var body: some View {
        switch entry.status {
        case let .active(shift):
            if let interval = shift.interval {
                ProgressView(timerInterval: interval.start...interval.end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    Image(systemName: shift.icon)
                }
                .progressViewStyle(.circular)
                .widgetAccentable()
                .accessibilityLabel("\(shift.title) bis \(WidgetText.time(interval.end))")
            }
        case let .allDay(day):
            badge { Image(systemName: day.icon).font(.title2).widgetAccentable() }
                .accessibilityLabel("Heute \(day.title)")
        case let .upcoming(shift):
            let start = shift.start ?? entry.date
            badge {
                VStack(spacing: 0) {
                    Text(WidgetText.weekday(start)).font(.caption2.weight(.semibold)).widgetAccentable()
                    Text(WidgetText.time(start))
                        .font(.system(.callout, design: .rounded, weight: .bold).monospacedDigit())
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 5)
            }
            .accessibilityLabel("Nächste Schicht \(WidgetText.day(start, now: entry.date)) \(WidgetText.time(start))")
        case .empty:
            badge { Image(systemName: "calendar").font(.title2) }
                .accessibilityLabel("Keine Schicht geplant")
        }
    }

    private func badge(@ViewBuilder _ content: () -> some View) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            content()
        }
        .lineLimit(1)
    }
}

// MARK: - Shared pieces

struct ShiftProgress: View {
    let interval: (start: Date, end: Date)

    var body: some View {
        ProgressView(timerInterval: interval.start...interval.end, countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .accessibilityHidden(true)
    }
}

/// Removable background. In the clear and tinted Home Screen styles the system
/// takes it away and puts Liquid Glass behind the content instead.
struct HomeWidgetBackground: View {
    let accent: Color

    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            LinearGradient(
                colors: [accent.opacity(0.20), accent.opacity(0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

private struct HomeHeader: View {
    let title: String
    let icon: String
    let accent: Color

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
            .labelIconToTitleSpacing(5)
            .lineLimit(1)
            .widgetAccentable()
    }
}

private struct HomeValue: View {
    let text: Text

    var body: some View {
        text
            .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
    }
}

private struct HomeFact: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .rounded, weight: .semibold).monospacedDigit())
                .minimumScaleFactor(0.7)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeMessage: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(.title2, design: .rounded, weight: .bold))
            Text(message).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Home Screen: current shift

struct CurrentShiftWidgetView: View {
    let entry: PayScopeWidgetEntry
    let family: WidgetFamily

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            main.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if family == .systemMedium, !facts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(facts, id: \.title) { fact in
                        HomeFact(title: fact.title, value: fact.value)
                            .privacySensitive(fact.isPay)
                    }
                }
                .frame(width: 116, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .center)
            }
        }
    }

    @ViewBuilder
    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch entry.status {
            case let .active(shift):
                HomeHeader(title: shift.title, icon: shift.icon, accent: entry.accent)
                Spacer(minLength: 4)
                if let interval = shift.interval {
                    Text("Noch").font(.caption).foregroundStyle(.secondary)
                    HomeValue(text: Text(timerInterval: entry.countdown(to: interval.end), countsDown: true))
                    ShiftProgress(interval: interval)
                        .tint(entry.accent)
                        .widgetAccentable()
                        .padding(.vertical, 5)
                    HStack {
                        Text(WidgetText.time(interval.start))
                        Spacer()
                        Text(WidgetText.time(interval.end))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            case let .allDay(day):
                HomeHeader(title: "Heute", icon: day.icon, accent: entry.accent)
                Spacer(minLength: 4)
                HomeMessage(title: day.title, message: "Ganztägig")
            case let .upcoming(shift):
                let start = shift.start ?? entry.date
                HomeHeader(title: shift.title, icon: shift.icon, accent: entry.accent)
                Spacer(minLength: 4)
                if entry.isCountingDown(to: start) {
                    Text("Beginnt in").font(.caption).foregroundStyle(.secondary)
                    HomeValue(text: Text(timerInterval: entry.countdown(to: start), countsDown: true))
                } else {
                    Text(WidgetText.day(start, now: entry.date)).font(.caption).foregroundStyle(.secondary)
                    HomeValue(text: Text(WidgetText.time(start)))
                }
                Text(WidgetText.range(start, shift.end ?? start))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            case .empty:
                HomeHeader(title: "PayScope", icon: "calendar", accent: entry.accent)
                Spacer(minLength: 4)
                if entry.hasSchedule {
                    HomeMessage(title: "Frei", message: "Keine Schicht geplant")
                } else {
                    HomeMessage(title: "Los geht’s", message: "PayScope einmal öffnen")
                }
            }
        }
    }

    private struct Fact { let title: String; let value: String; var isPay = false }

    private var facts: [Fact] {
        guard let schedule = entry.schedule else { return [] }
        let upcoming = schedule.upcomingShifts(after: entry.date)
        func moment(_ day: PayScopeWidgetSchedule.Day) -> String {
            let start = day.start ?? day.day
            return "\(WidgetText.shortDay(start, now: entry.date)) \(WidgetText.time(start))"
        }
        switch entry.status {
        case let .active(shift):
            var facts = [Fact(title: "Verdient", value: WidgetText.euros(shift.earnedCents(at: entry.date)), isPay: true)]
            if let next = upcoming.first { facts.append(Fact(title: "Danach", value: moment(next))) }
            return facts
        case .allDay:
            return upcoming.first.map { [Fact(title: "Danach", value: moment($0))] } ?? []
        case let .upcoming(shift):
            var facts = [Fact(title: "Arbeitszeit", value: WidgetText.hours(shift.paidSeconds))]
            if let next = upcoming.dropFirst().first { facts.append(Fact(title: "Danach", value: moment(next))) }
            return facts
        case .empty:
            return []
        }
    }
}

// MARK: - Home Screen: upcoming shifts

struct UpcomingShiftsWidgetView: View {
    let entry: PayScopeWidgetEntry
    let family: WidgetFamily

    private var rowLimit: Int {
        switch family {
        case .systemSmall: 2
        case .systemMedium: 2
        default: 6
        }
    }

    var body: some View {
        let shifts = Array((entry.schedule?.upcomingShifts(after: entry.date) ?? []).prefix(rowLimit))
        VStack(alignment: .leading, spacing: 0) {
            HomeHeader(
                title: family == .systemSmall ? "Schichten" : "Nächste Schichten",
                icon: "calendar",
                accent: entry.accent
            )
            if shifts.isEmpty {
                Spacer(minLength: 4)
                HomeMessage(
                    title: entry.hasSchedule ? "Frei" : "Los geht’s",
                    message: entry.hasSchedule ? "Nichts geplant" : "PayScope einmal öffnen"
                )
            } else {
                VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 8) {
                    ForEach(shifts) { row($0) }
                }
                .padding(.top, 10)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ shift: PayScopeWidgetSchedule.Day) -> some View {
        let start = shift.start ?? shift.day
        let end = shift.end ?? start
        return HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text(WidgetText.weekday(start)).font(.caption2.weight(.semibold)).foregroundStyle(entry.accent)
                Text(WidgetText.dayNumber(start)).font(.system(.body, design: .rounded, weight: .bold))
            }
            .frame(width: 26)
            .widgetAccentable()

            VStack(alignment: .leading, spacing: 1) {
                Text(family == .systemSmall ? WidgetText.time(start) : WidgetText.range(start, end))
                    .font(.system(.body, design: .rounded, weight: .semibold).monospacedDigit())
                Text(family == .systemSmall ? "bis \(WidgetText.time(end))" : WidgetText.day(start, now: entry.date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if family != .systemSmall {
                Spacer(minLength: 4)
                Text(WidgetText.hours(shift.paidSeconds))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Home Screen: pay

struct PayWidgetView: View {
    let entry: PayScopeWidgetEntry
    let family: WidgetFamily

    private var today: PayScopeWidgetSchedule.Day? { entry.schedule?.payDay(at: entry.date) }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                HomeHeader(title: "Heute", icon: "eurosign.circle.fill", accent: entry.accent)
                Spacer(minLength: 4)
                if entry.hasSchedule {
                    HomeValue(text: Text(WidgetText.euros(today?.earnedCents(at: entry.date) ?? 0)))
                        .privacySensitive()
                    if let today {
                        Text("\(WidgetText.hours(today.workedSeconds(at: entry.date))) von \(WidgetText.hours(today.paidSeconds))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else {
                        Text("Keine Schicht heute").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HomeMessage(title: "Los geht’s", message: "PayScope einmal öffnen")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if family == .systemMedium, let schedule = entry.schedule {
                week(schedule).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func week(_ schedule: PayScopeWidgetSchedule) -> some View {
        let days = schedule.week(around: entry.date)
        let longest = max(1, days.map { $0.day?.paidSeconds ?? 0 }.max() ?? 1)
        let worked = days.reduce(0) { $0 + ($1.day?.workedSeconds(at: entry.date) ?? 0) }
        let earned = days.reduce(0) { $0 + ($1.day?.earnedCents(at: entry.date) ?? 0) }

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Woche · \(WidgetText.hours(worked))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(WidgetText.euros(earned))
                    .font(.system(.body, design: .rounded, weight: .semibold).monospacedDigit())
                    .privacySensitive()
            }
            .lineLimit(1)

            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days, id: \.date) { item in
                    let isToday = Calendar.current.isDate(item.date, inSameDayAs: entry.date)
                    VStack(spacing: 3) {
                        GeometryReader { proxy in
                            let planned = proxy.size.height * Double(item.day?.paidSeconds ?? 0) / Double(longest)
                            let done = planned * (item.day?.progress(at: entry.date) ?? 0)
                            ZStack(alignment: .bottom) {
                                Capsule().fill(entry.accent.opacity(0.22)).frame(height: max(planned, 4))
                                Capsule().fill(entry.accent).frame(height: done)
                            }
                            .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        Text(WidgetText.weekday(item.date))
                            .font(.caption2.weight(isToday ? .bold : .regular))
                            .foregroundStyle(isToday ? .primary : .secondary)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .widgetAccentable()
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Samples

extension PayScopeWidgetSchedule {
    /// Gallery and placeholder content around `date`, with a shift in progress.
    static func sample(around date: Date, startOffset: TimeInterval = -3 * 3_600) -> PayScopeWidgetSchedule {
        let calendar = Calendar.current
        let first = date.addingTimeInterval(startOffset)
        let days = [-2, -1, 0, 1, 3, 4, 6, 7, 8].compactMap { offset -> Day? in
            guard let start = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            return Day(
                kind: .shift, day: calendar.startOfDay(for: start), title: "Arbeit", icon: "briefcase.fill",
                start: start, end: start.addingTimeInterval(8.5 * 3_600), paidSeconds: 8 * 3_600, payCents: 11_600
            )
        }
        return PayScopeWidgetSchedule(accentRawValue: "blue", showsNextShift: true, showsAllDayStatus: true, days: days)
    }
}
