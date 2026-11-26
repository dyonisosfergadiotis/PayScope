import AppKit
import SwiftUI
import CloudKit

private struct PanelHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ContentView: View {
    private static let nextShiftDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EEEE, dd. MMMM"
        return formatter
    }()

    @AppStorage("dynamicLakeSharingEnabled") private var dynamicLakeSharingEnabled = false
    @State private var settings: Settings?
    @State private var isRefreshing = false
    @State private var showsRefreshActivity = false
    @State private var refreshPending = false
    @State private var lastRefreshDate: Date?
    @State private var refreshHint: String?
    @State private var lastAppliedSnapshot: CloudSnapshot?

    @State private var cloudEntries: [DayEntry] = []
    @State private var cloudNetWageConfigs: [NetWageMonthConfig] = []
    @State private var cloudHolidayDays: [HolidayCalendarDay] = []

    private let windowWidth: CGFloat = 328
    private let onPreferredHeightChange: (CGFloat) -> Void
    private let onHideMenuBarItem: () -> Void

    init(
        onPreferredHeightChange: @escaping (CGFloat) -> Void = { _ in },
        onHideMenuBarItem: @escaping () -> Void = {}
    ) {
        self.onPreferredHeightChange = onPreferredHeightChange
        self.onHideMenuBarItem = onHideMenuBarItem
    }

    private var accentColor: Color {
        settings?.themeAccent.color ?? .accentColor
    }

    private var isBusyWithCloud: Bool {
        isRefreshing
    }

    var body: some View {
        Group {
            if settings != nil {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    focusedShiftPanel(now: context.date)
                }
            } else {
                ProgressView("PayScope wird vorbereitet...")
            }
        }
        .frame(width: windowWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .background(
            accentColor.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accentColor.opacity(0.24), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: PanelHeightPreferenceKey.self,
                    value: geometry.size.height
                )
            }
        }
        .onPreferenceChange(PanelHeightPreferenceKey.self) { height in
            guard height > 0 else { return }
            onPreferredHeightChange(ceil(height))
        }
        .onAppear {
            Task {
                bootstrapIfNeeded()
                await loadSnapshotFromLocalCache()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarSnapshotDidReload)) { notification in
            Task {
                if let snapshot = notification.object as? CloudSnapshot {
                    let normalized = normalizeSnapshot(snapshot)
                    lastAppliedSnapshot = normalized
                    applySnapshot(normalized)
                    lastRefreshDate = Date()
                } else {
                    await loadSnapshotFromLocalCache()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarSnapshotReloadRequested)) { _ in
            Task { _ = await refreshFromICloud(triggeredByUser: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarSnapshotReloadFailed)) { notification in
            let detail = (notification.object as? Error)?
                .localizedDescription
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            refreshHint = detail.isEmpty
                ? "Error: Cloud-Reload fehlgeschlagen"
                : "Error: \(detail)"
        }
    }

    private struct FocusedShift {
        let entry: DayEntry
        let start: Date
        let end: Date
        let isActive: Bool
    }

    private enum FocusedContent {
        case shift(FocusedShift)
        case specialDay(DayEntry)

        var entry: DayEntry {
            switch self {
            case .shift(let shift): return shift.entry
            case .specialDay(let entry): return entry
            }
        }

        var displayDate: Date {
            switch self {
            case .shift(let shift): return shift.start
            case .specialDay(let entry): return entry.date
            }
        }
    }

    @ViewBuilder
    private func focusedShiftPanel(now: Date) -> some View {
        let content = focusedContent(at: now)
        let categoryAccent = content.map { accentColor(for: $0.entry) } ?? accentColor
        let followingShift = nextShiftPreview(for: content, at: now)

        VStack(alignment: .leading, spacing: 0) {
            header(content: content, categoryAccent: categoryAccent)
                .padding(.bottom, 12)

            Divider()

            if let content {
                switch content {
                case .shift(let shift):
                    shiftDetails(
                        shift,
                        now: now,
                        categoryAccent: categoryAccent
                    )
                case .specialDay(let entry):
                    specialDayDetails(entry, categoryAccent: categoryAccent)
                }
            } else {
                emptyShiftView
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            }

            if let followingShift {
                Divider()

                nextShiftSection(followingShift)
            }

            Divider()

            footer
                .padding(.top, 10)
        }
        .padding(16)
        .background(accentColor.opacity(0.045))
        .tint(accentColor)
    }

    private func header(content: FocusedContent?, categoryAccent: Color) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if let content {
                Image(systemName: content.entry.type.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(categoryAccent)
                    .frame(width: 28, height: 28)

                Text(content.entry.type.label)
                    .foregroundStyle(.primary)
                    .font(.system(size: 15, weight: .semibold))

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(shiftWeekdayString(content.displayDate))
                        .font(.caption.weight(.medium))
                    Text(shiftCalendarDateString(content.displayDate))
                        .font(.caption2)
                }
                .frame(height: 28, alignment: .center)
                .foregroundStyle(categoryAccent.opacity(0.78))
                .lineLimit(1)
            } else {
                Image(systemName: "calendar.badge.checkmark")
                    .foregroundStyle(.secondary)
                Text("Keine kommende Schicht gefunden")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func specialDayDetails(_ entry: DayEntry, categoryAccent: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(categoryAccent)
                .frame(width: 18)

            Text("Ganztägig")
                .font(.callout)
                .foregroundStyle(categoryAccent.opacity(0.78))

            Spacer()

            Text(specialDayDurationString(for: entry))
                .font(.callout)
                .foregroundStyle(.primary)
                .monospacedDigit()
        }
        .padding(.vertical, 12)
    }

    private func nextShiftSection(_ shift: FocusedShift) -> some View {
        let categoryAccent = accentColor(for: shift.entry)
        let duration = durationString(seconds: Int(shift.end.timeIntervalSince(shift.start)))
        let pause = compactDurationString(seconds: breakSeconds(for: shift.entry))

        return VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Nächste Schicht")
                    .fontWeight(.semibold)

                Text("·")
                    .foregroundStyle(categoryAccent.opacity(0.78))

                Text(Self.nextShiftDateFormatter.string(from: shift.start))
            }
            .foregroundStyle(categoryAccent.opacity(0.78))
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 9) {
                Text(Formatters.time.string(from: shift.start))
                    .foregroundStyle(.primary)

                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(categoryAccent)

                Text(Formatters.time.string(from: shift.end))
                    .foregroundStyle(.primary)
            }
            .font(.callout.weight(.semibold))
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 8) {
                Label(duration, systemImage: "clock.fill")

                Text("·")
                    .foregroundStyle(categoryAccent.opacity(0.78))

                Label(pause, systemImage: "cup.and.saucer.fill")
            }
            .foregroundStyle(categoryAccent.opacity(0.78))
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .font(.caption)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func shiftDetails(
        _ shift: FocusedShift,
        now: Date,
        categoryAccent: Color
    ) -> some View {
        VStack(spacing: 0) {
            timeRangeRow(shift, categoryAccent: categoryAccent)

            if shift.isActive {
                shiftProgressBar(shift, now: now)
                    .padding(.bottom, 10)
            } else {
                Divider()
                    .padding(.leading, 26)

                detailRow(
                    icon: "hourglass.tophalf.filled",
                    title: "Beginnt in",
                    value: countdownString(seconds: Int(shift.start.timeIntervalSince(now))),
                    categoryAccent: categoryAccent
                )
            }

            Divider()
                .padding(.horizontal, 2)

            shiftMetrics(shift, now: now, categoryAccent: categoryAccent)
        }
    }

    private func timeRangeRow(_ shift: FocusedShift, categoryAccent: Color) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            timeEndpoint(
                title: "Start",
                date: shift.start,
                alignment: .leading,
                categoryAccent: categoryAccent
            )

            VStack(spacing: 2) {
                Text(durationString(seconds: Int(shift.end.timeIntervalSince(shift.start))))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(categoryAccent.opacity(0.78))
                    .monospacedDigit()

                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(categoryAccent)
            }
            .frame(maxWidth: .infinity)

            timeEndpoint(
                title: "Ende",
                date: shift.end,
                alignment: .trailing,
                categoryAccent: categoryAccent
            )
        }
        .padding(.vertical, 9)
    }

    private func shiftProgressBar(_ shift: FocusedShift, now: Date) -> some View {
        let duration = shift.end.timeIntervalSince(shift.start)
        let progress = duration > 0
            ? min(max(now.timeIntervalSince(shift.start) / duration, 0), 1)
            : 0
        let remaining = countdownString(seconds: Int(shift.end.timeIntervalSince(now)))

        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Color.primary.opacity(0.58))
                    .frame(width: geometry.size.width * progress)
                    .animation(.linear(duration: 1), value: progress)
            }
        }
        .frame(height: 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Schichtfortschritt")
        .accessibilityValue("Noch \(remaining)")
    }

    private func shiftMetrics(_ shift: FocusedShift, now: Date, categoryAccent: Color) -> some View {
        HStack(spacing: 0) {
            metric(
                icon: "cup.and.saucer.fill",
                value: compactDurationString(seconds: breakSeconds(for: shift.entry)),
                label: "Pause",
                categoryAccent: categoryAccent
            )

            metricDivider

            metric(
                icon: "eurosign.circle.fill",
                value: Formatters.currencyString(cents: accruedPayCents(for: shift, at: now)),
                label: "Verdient",
                categoryAccent: categoryAccent
            )

            metricDivider

            metric(
                icon: "calendar.badge.clock",
                value: weekHoursValue(asOf: now),
                label: "Wochenstunden",
                categoryAccent: categoryAccent
            )
        }
        .padding(.vertical, 10)
    }

    private func metric(icon: String, value: String, label: String, categoryAccent: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(categoryAccent)
                .frame(height: 15)

            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private var metricDivider: some View {
        Divider()
            .frame(height: 30)
    }

    private func timeEndpoint(
        title: String,
        date: Date,
        alignment: HorizontalAlignment,
        categoryAccent: Color
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(categoryAccent.opacity(0.72))
            Text(Formatters.time.string(from: date))
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
        }
        .frame(width: 68, alignment: alignment == .leading ? .leading : .trailing)
    }

    private func detailRow(
        icon: String,
        title: String,
        value: String,
        categoryAccent: Color = .secondary
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(categoryAccent)
                .frame(width: 18)

            Text(title)
                .font(.callout)
                .foregroundStyle(categoryAccent.opacity(0.72))

            Spacer()

            Text(value)
                .font(.callout)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
    }

    private var emptyShiftView: some View {
        VStack(spacing: 9) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Keine Schicht geplant")
                .font(.callout.weight(.semibold))
            Text("Sobald eine kommende Schicht aus iCloud verfügbar ist, erscheint sie hier.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 230)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                Task { _ = await refreshFromICloud(triggeredByUser: true) }
            } label: {
                HStack(spacing: 6) {
                    if showsRefreshActivity {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(accentColor)
                    }

                    Text(lastRefreshDate.map { Formatters.time.string(from: $0) } ?? "--:--")
                        .foregroundStyle(accentColor)
                        .monospacedDigit()
                }
                .font(.caption)
            }
            .buttonStyle(.plain)
            .disabled(isBusyWithCloud)
            .help(refreshHint ?? "Aus iCloud neu laden")
            .accessibilityLabel("Aus iCloud neu laden")

            Spacer()

            Menu {
                Toggle("Schichten für DynamicLake freigeben", isOn: Binding(
                    get: { dynamicLakeSharingEnabled },
                    set: { value in
                        DynamicLakeExportService.shared.setEnabled(value)
                        dynamicLakeSharingEnabled = value
                    }
                ))
                Text("Teilt nur Schichtzeiten lokal auf diesem Mac.")
                Divider()
                Button(action: onHideMenuBarItem) {
                    Label("Menüleisten-Symbol ausblenden", systemImage: "eye")
                }
                .disabled(!dynamicLakeSharingEnabled)
                Text("Beim erneuten Öffnen von PayScope wieder sichtbar.")
            } label: {
                Image(systemName: "puzzlepiece.extension")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("DynamicLake-Freigabe")
            .accessibilityLabel("DynamicLake-Freigabe")

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(accentColor)
            .help("PayScope beenden")
            .accessibilityLabel("PayScope beenden")
        }
    }

    private func focusedContent(at referenceDate: Date) -> FocusedContent? {
        let shifts = cloudEntries.compactMap { entry -> (entry: DayEntry, start: Date, end: Date)? in
            guard entry.type == .work else { return nil }
            guard let interval = shiftInterval(for: entry), interval.end > interval.start else { return nil }
            return (entry, interval.start, interval.end)
        }

        if let active = shifts
            .filter({ referenceDate >= $0.start && referenceDate < $0.end })
            .max(by: { $0.start < $1.start }) {
            return .shift(FocusedShift(entry: active.entry, start: active.start, end: active.end, isActive: true))
        }

        if let specialDay = cloudEntries.first(where: {
            ($0.type == .vacation || $0.type == .holiday || $0.type == .sick)
                && $0.date.isSameLocalDay(as: referenceDate)
        }) {
            return .specialDay(specialDay)
        }

        guard let next = shifts
            .filter({ $0.start > referenceDate })
            .min(by: { $0.start < $1.start }) else {
            return nil
        }
        return .shift(FocusedShift(entry: next.entry, start: next.start, end: next.end, isActive: false))
    }

    private func nextShiftPreview(for content: FocusedContent?, at referenceDate: Date) -> FocusedShift? {
        guard let content else { return nil }

        switch content {
        case .specialDay:
            return nextTimedShift(after: referenceDate)
        case .shift(let shift):
            guard shift.isActive, referenceDate >= shift.end.addingTimeInterval(-3_600) else {
                return nil
            }
            return nextTimedShift(after: referenceDate)
        }
    }

    private func nextTimedShift(after referenceDate: Date) -> FocusedShift? {
        cloudEntries
            .compactMap { entry -> FocusedShift? in
                guard entry.type == .work else { return nil }
                guard let interval = shiftInterval(for: entry), interval.end > interval.start else { return nil }
                guard interval.start > referenceDate else { return nil }
                return FocusedShift(entry: entry, start: interval.start, end: interval.end, isActive: false)
            }
            .min(by: { $0.start < $1.start })
    }

    private func shiftInterval(for entry: DayEntry) -> (start: Date, end: Date)? {
        if let start = entry.shiftStart, let end = entry.shiftEnd {
            return (start, end)
        }
        guard let start = entry.segments.map(\.start).min(),
              let end = entry.segments.map(\.end).max() else {
            return nil
        }
        return (start, end)
    }

    private func breakSeconds(for entry: DayEntry) -> Int {
        max(0, entry.breakSeconds ?? entry.segments.reduce(0) { $0 + $1.breakSeconds })
    }

    private func accentColor(for entry: DayEntry) -> Color {
        settings?.categoryColor(for: entry.type) ?? accentColor
    }

    private func shiftWeekdayString(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .locale(Locale(identifier: "de_DE"))
                .weekday(.wide)
        )
    }

    private func shiftCalendarDateString(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .locale(Locale(identifier: "de_DE"))
                .day()
                .month(.wide)
        )
    }

    private func compactDurationString(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        return hours > 0 ? "\(hours) h \(String(format: "%02d", minutes))" : "\(minutes) min"
    }

    private func specialDayDurationString(for entry: DayEntry) -> String {
        let seconds = earnedSeconds(for: entry, asOf: .distantFuture)
        let clamped = max(0, seconds)
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        return String(format: "%d:%02d h", hours, minutes)
    }

    private func accruedPayCents(for shift: FocusedShift, at referenceDate: Date) -> Int {
        guard let settings else { return 0 }
        return payCents(for: earnedSeconds(for: shift.entry, asOf: referenceDate), settings: settings)
    }

    private func weekWorkedSeconds(asOf referenceDate: Date) -> Int {
        guard settings != nil else { return 0 }
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2

        guard let week = calendar.dateInterval(of: .weekOfYear, for: referenceDate) else { return 0 }

        return cloudEntries.reduce(0) { total, entry in
            let day = entry.date.startOfDayLocal(calendar: calendar)
            guard day >= week.start, day < week.end, day <= referenceDate.startOfDayLocal(calendar: calendar) else {
                return total
            }
            return total + earnedSeconds(for: entry, asOf: referenceDate)
        }
    }

    private func weekHoursValue(asOf referenceDate: Date) -> String {
        let completed = Formatters.hhmmString(seconds: weekWorkedSeconds(asOf: referenceDate))
        let total = Formatters.hhmmString(seconds: weekTotalSeconds(containing: referenceDate))
        return "\(completed) / \(total) h"
    }

    private func weekTotalSeconds(containing referenceDate: Date) -> Int {
        guard settings != nil else { return 0 }
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2

        guard let week = calendar.dateInterval(of: .weekOfYear, for: referenceDate) else { return 0 }

        return cloudEntries.reduce(0) { total, entry in
            let day = entry.date.startOfDayLocal(calendar: calendar)
            guard day >= week.start, day < week.end else { return total }
            return total + earnedSeconds(for: entry, asOf: week.end)
        }
    }

    private func earnedSeconds(for entry: DayEntry, asOf referenceDate: Date) -> Int {
        if let manual = entry.manualWorkedSeconds, manual > 0 {
            return manual
        }
        if let credited = entry.creditedOverrideSeconds, credited > 0 {
            return credited
        }
        if entry.type == .vacation, settings?.effectiveVacationCreditingMode == .fixedValue {
            return settings?.effectiveVacationFixedSeconds ?? 0
        }
        if entry.type == .holiday, settings?.effectiveHolidayCreditingMode == .fixedValue {
            return settings?.effectiveHolidayFixedSeconds ?? 0
        }

        guard let interval = shiftInterval(for: entry), interval.end > interval.start else { return 0 }
        guard referenceDate > interval.start else { return 0 }

        let effectiveEnd = min(referenceDate, interval.end)
        let elapsedSeconds = max(0, Int(effectiveEnd.timeIntervalSince(interval.start)))
        guard entry.type == .work else { return elapsedSeconds }
        guard settings?.effectiveCalculateBreaks == true else { return elapsedSeconds }

        let totalSeconds = max(1, Int(interval.end.timeIntervalSince(interval.start)))
        let scheduledBreak = breakSeconds(for: entry)
        let elapsedBreak = Int((Double(scheduledBreak) * Double(elapsedSeconds) / Double(totalSeconds)).rounded())
        let elapsedNetSeconds = max(0, elapsedSeconds - elapsedBreak)
        let requiredBreak = legalMinimumBreakSeconds(forWorkedSeconds: elapsedNetSeconds)
        let corrected = max(0, elapsedNetSeconds - max(0, requiredBreak - elapsedBreak))
        return applyLegalBreakToleranceCorrection(to: corrected)
    }

    private func legalMinimumBreakSeconds(forWorkedSeconds workedSeconds: Int) -> Int {
        if workedSeconds <= 6 * 3_600 + 15 * 60 { return 0 }
        if workedSeconds <= 9 * 3_600 + 15 * 60 { return 30 * 60 }
        return 45 * 60
    }

    private func applyLegalBreakToleranceCorrection(to workedSeconds: Int) -> Int {
        let sixHours = 6 * 3_600
        let nineHours = 9 * 3_600
        let tolerance = 15 * 60
        var correction = 0

        if workedSeconds > sixHours, workedSeconds <= sixHours + tolerance {
            correction += workedSeconds - sixHours
        }
        if workedSeconds > nineHours, workedSeconds <= nineHours + tolerance {
            correction += workedSeconds - nineHours
        }
        return max(0, workedSeconds - correction)
    }

    private func payCents(for seconds: Int, settings: Settings) -> Int {
        switch settings.payMode {
        case .hourly:
            guard let hourlyRateCents = settings.hourlyRateCents else { return 0 }
            return Int((Double(seconds) / 3_600 * Double(hourlyRateCents)).rounded())
        case .monthly:
            guard
                let monthlySalaryCents = settings.monthlySalaryCents,
                let weeklyTargetSeconds = settings.weeklyTargetSeconds,
                weeklyTargetSeconds > 0
            else { return 0 }
            let monthlyTargetSeconds = Double(weeklyTargetSeconds) * 52 / 12
            let hourlyRateCents = Double(monthlySalaryCents) / (monthlyTargetSeconds / 3_600)
            return Int((Double(seconds) / 3_600 * hourlyRateCents).rounded())
        }
    }

    private func durationString(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        return String(format: "%d:%02d h", hours, minutes)
    }

    private func countdownString(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let days = clamped / 86_400
        let hours = (clamped % 86_400) / 3_600
        let minutes = (clamped % 3_600) / 60
        let remainingSeconds = clamped % 60

        if days > 0 {
            return "\(days) T \(hours) Std"
        }
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, remainingSeconds)
        }
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    private func bootstrapIfNeeded() {
        guard settings == nil else { return }
        settings = Settings()
        refreshHint = "Lokaler Cache aktiv"
    }

    @MainActor
    private func loadSnapshotFromLocalCache() async {
        guard let envelope = await LocalCloudSnapshotStore.shared.load() else { return }
        let normalized = normalizeSnapshot(envelope.snapshot)
        lastAppliedSnapshot = normalized
        applySnapshot(normalized)
        lastRefreshDate = envelope.savedAt
        refreshHint = "Lokaler Cache aktiv"
    }

    @MainActor
    private func refreshFromICloud(triggeredByUser: Bool) async -> Bool {
        guard !isRefreshing else {
            // A push during an in-flight fetch may describe a newer change.
            refreshPending = true
            return false
        }

        isRefreshing = true
        showsRefreshActivity = triggeredByUser
        defer {
            isRefreshing = false
            showsRefreshActivity = false
            if refreshPending {
                refreshPending = false
                Task { _ = await refreshFromICloud(triggeredByUser: false) }
            }
        }

        var subscriptionError: Error?
        if triggeredByUser {
            NSApplication.shared.registerForRemoteNotifications()
            do {
                try await CloudKitReadService.shared.ensurePushSubscriptions()
            } catch {
                subscriptionError = error
            }
        }

        do {
            let snapshot = normalizeSnapshot(try await CloudKitReadService.shared.fetchMenuBarSnapshot())

            if lastAppliedSnapshot != snapshot {
                applySnapshot(snapshot)
                lastAppliedSnapshot = snapshot
                await LocalCloudSnapshotStore.shared.save(snapshot: snapshot)
                refreshHint = nil
            } else if triggeredByUser {
                refreshHint = nil
            }

            lastRefreshDate = Date()
            NotificationCenter.default.post(
                name: .menuBarSnapshotDidReload,
                object: snapshot
            )
            if let subscriptionError {
                refreshHint = "Push-Sync nicht verfügbar: \(subscriptionError.localizedDescription)"
            }
            return true
        } catch let error as CloudKitReadServiceError {
            refreshHint = "Error: \(error.localizedDescription)"
        } catch let error as CKError {
            let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            refreshHint = detail.isEmpty
                ? "Error: CloudKit-Fehler"
                : "Error: \(detail)"
        } catch {
            let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            refreshHint = detail.isEmpty
                ? "Error: Lokaler Cache bleibt aktiv"
                : "Error: \(detail)"
        }
        return false
    }

    private func applySnapshot(_ snapshot: CloudSnapshot) {
        let resolvedSettings = makeSettings(from: snapshot.settings)
        settings = resolvedSettings

        cloudEntries = snapshot.dayEntries
            .map(makeDayEntry)
            .sorted(by: { $0.date < $1.date })

        cloudNetWageConfigs = snapshot.netWageConfigs
            .map(makeNetWageConfig)
            .sorted(by: { $0.monthStart < $1.monthStart })

        cloudHolidayDays = snapshot.holidays
            .filter { holidayMatchesSettings($0, settings: resolvedSettings) }
            .map(makeHoliday)
            .sorted(by: { $0.date < $1.date })
    }

    private func makeDayEntry(from payload: CloudSnapshot.DayEntryPayload) -> DayEntry {
        let entry = DayEntry(
            date: payload.date.startOfDayUTC(),
            type: payload.type,
            notes: "",
            segments: [],
            manualWorkedSeconds: payload.manualWorkedSeconds,
            creditedOverrideSeconds: payload.creditedOverrideSeconds,
            shiftStart: payload.shiftStart,
            shiftEnd: payload.shiftEnd,
            breakSeconds: payload.breakSeconds,
            alwaysApplyFifteenMinuteBuffer: payload.alwaysApplyFifteenMinuteBuffer
        )

        if payload.type == .work,
           let start = payload.shiftStart,
           let end = payload.shiftEnd,
           end > start {
            entry.segments = [
                TimeSegment(start: start, end: end, breakSeconds: max(0, payload.breakSeconds ?? 0))
            ]
        }

        return entry
    }

    private func makeNetWageConfig(from payload: CloudSnapshot.NetWageConfigPayload) -> NetWageMonthConfig {
        NetWageMonthConfig(
            monthStart: payload.monthStart,
            wageTaxPercent: payload.wageTaxPercent,
            pensionPercent: payload.pensionPercent,
            monthlyAllowanceEuro: payload.monthlyAllowanceEuro,
            bonusesCSV: payload.bonusesCSV
        )
    }

    private func makeHoliday(from payload: CloudSnapshot.HolidayPayload) -> HolidayCalendarDay {
        HolidayCalendarDay(
            date: payload.date,
            localName: payload.localName,
            countryCode: payload.countryCode,
            subdivisionCode: payload.subdivisionCode,
            sourceYear: payload.sourceYear
        )
    }

    private func holidayMatchesSettings(_ holiday: CloudSnapshot.HolidayPayload, settings: Settings) -> Bool {
        let targetCountry = normalizeCode(settings.holidayCountryCode) ?? "DE"
        let targetSubdivision = normalizeCode(settings.holidaySubdivisionCode)
        guard normalizeCode(holiday.countryCode) == targetCountry else {
            return false
        }

        let holidaySubdivision = normalizeCode(holiday.subdivisionCode)
        guard let targetSubdivision else {
            return true
        }
        return holidaySubdivision == nil || holidaySubdivision == targetSubdivision
    }

    private func normalizeCode(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.isEmpty ? nil : normalized
    }

    private func makeSettings(from payload: CloudSnapshot.SettingsPayload?) -> Settings {
        guard let incoming = payload else {
            return settings ?? Settings()
        }

        let resolved = Settings()
        resolved.hasCompletedOnboarding = incoming.hasCompletedOnboarding
        resolved.payMode = incoming.payMode
        resolved.hourlyRateCents = incoming.hourlyRateCents
        resolved.monthlySalaryCents = incoming.monthlySalaryCents
        resolved.weeklyTargetSeconds = incoming.weeklyTargetSeconds
        resolved.vacationLookbackCount = incoming.vacationLookbackCount
        resolved.vacationCreditingMode = incoming.vacationCreditingMode
        resolved.vacationFixedSeconds = incoming.vacationFixedSeconds
        resolved.countMissingAsZero = incoming.countMissingAsZero
        resolved.strictHistoryRequired = incoming.strictHistoryRequired
        resolved.calculateBreaks = incoming.calculateBreaks
        resolved.holidayCreditingMode = incoming.holidayCreditingMode
        resolved.holidayFixedSeconds = incoming.holidayFixedSeconds
        resolved.scheduledWorkdaysCount = incoming.scheduledWorkdaysCount
        resolved.themeAccent = incoming.themeAccent
        resolved.workCategoryColor = incoming.workCategoryColor
        resolved.manualCategoryColor = incoming.manualCategoryColor
        resolved.vacationCategoryColor = incoming.vacationCategoryColor
        resolved.holidayCategoryColor = incoming.holidayCategoryColor
        resolved.sickCategoryColor = incoming.sickCategoryColor
        resolved.calendarCellDisplayMode = incoming.calendarCellDisplayMode
        resolved.calendarHoursBreakMode = incoming.calendarHoursBreakMode
        resolved.showCalendarWeekNumbers = incoming.showCalendarWeekNumbers
        resolved.showCalendarWeekHours = incoming.showCalendarWeekHours
        resolved.showCalendarWeekPay = incoming.showCalendarWeekPay
        resolved.alwaysApplyFifteenMinuteBuffer = incoming.alwaysApplyFifteenMinuteBuffer
        resolved.holidayCountryCode = incoming.holidayCountryCode
        resolved.holidaySubdivisionCode = incoming.holidaySubdivisionCode
        resolved.autoSetHolidayCategory = incoming.autoSetHolidayCategory
        resolved.markPaidHolidays = incoming.markPaidHolidays
        resolved.paidHolidayWeekdayMask = incoming.paidHolidayWeekdayMask
        resolved.netWageTaxPercent = incoming.netWageTaxPercent
        resolved.netPensionPercent = incoming.netPensionPercent
        resolved.netMonthlyAllowanceEuro = incoming.netMonthlyAllowanceEuro
        resolved.netBonusesCSV = incoming.netBonusesCSV
        return resolved
    }

    private func normalizeSnapshot(_ snapshot: CloudSnapshot) -> CloudSnapshot {
        let sortedEntries = snapshot.dayEntries.sorted(by: compareDayEntryPayloads)
        let sortedConfigs = snapshot.netWageConfigs.sorted(by: compareNetConfigPayloads)
        let sortedHolidays = snapshot.holidays.sorted(by: compareHolidayPayloads)

        return CloudSnapshot(
            settings: snapshot.settings,
            dayEntries: sortedEntries,
            netWageConfigs: sortedConfigs,
            holidays: sortedHolidays
        )
    }

    private func compareDayEntryPayloads(_ lhs: CloudSnapshot.DayEntryPayload, _ rhs: CloudSnapshot.DayEntryPayload) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        if lhs.updatedAt != rhs.updatedAt { return (lhs.updatedAt ?? .distantPast) < (rhs.updatedAt ?? .distantPast) }
        if lhs.type != rhs.type { return lhs.type.rawValue < rhs.type.rawValue }
        if lhs.manualWorkedSeconds != rhs.manualWorkedSeconds {
            return (lhs.manualWorkedSeconds ?? -1) < (rhs.manualWorkedSeconds ?? -1)
        }
        if lhs.creditedOverrideSeconds != rhs.creditedOverrideSeconds {
            return (lhs.creditedOverrideSeconds ?? -1) < (rhs.creditedOverrideSeconds ?? -1)
        }
        if lhs.shiftStart != rhs.shiftStart {
            return (lhs.shiftStart ?? .distantPast) < (rhs.shiftStart ?? .distantPast)
        }
        if lhs.shiftEnd != rhs.shiftEnd {
            return (lhs.shiftEnd ?? .distantPast) < (rhs.shiftEnd ?? .distantPast)
        }
        if lhs.breakSeconds != rhs.breakSeconds {
            return (lhs.breakSeconds ?? -1) < (rhs.breakSeconds ?? -1)
        }
        let lhsFlag = lhs.alwaysApplyFifteenMinuteBuffer == true ? 1 : 0
        let rhsFlag = rhs.alwaysApplyFifteenMinuteBuffer == true ? 1 : 0
        return lhsFlag < rhsFlag
    }

    private func compareNetConfigPayloads(_ lhs: CloudSnapshot.NetWageConfigPayload, _ rhs: CloudSnapshot.NetWageConfigPayload) -> Bool {
        if lhs.monthStart != rhs.monthStart { return lhs.monthStart < rhs.monthStart }
        if lhs.wageTaxPercent != rhs.wageTaxPercent {
            return (lhs.wageTaxPercent ?? -1) < (rhs.wageTaxPercent ?? -1)
        }
        if lhs.pensionPercent != rhs.pensionPercent {
            return (lhs.pensionPercent ?? -1) < (rhs.pensionPercent ?? -1)
        }
        if lhs.monthlyAllowanceEuro != rhs.monthlyAllowanceEuro {
            return (lhs.monthlyAllowanceEuro ?? -1) < (rhs.monthlyAllowanceEuro ?? -1)
        }
        return lhs.bonusesCSV < rhs.bonusesCSV
    }

    private func compareHolidayPayloads(_ lhs: CloudSnapshot.HolidayPayload, _ rhs: CloudSnapshot.HolidayPayload) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        if lhs.countryCode != rhs.countryCode { return lhs.countryCode < rhs.countryCode }
        if lhs.subdivisionCode != rhs.subdivisionCode {
            return (lhs.subdivisionCode ?? "") < (rhs.subdivisionCode ?? "")
        }
        if lhs.localName != rhs.localName { return lhs.localName < rhs.localName }
        return lhs.sourceYear < rhs.sourceYear
    }
}

#if os(macOS)
#Preview("macOS – Light") {
    ContentView()
        .environment(\.colorScheme, .light)
}

#Preview("macOS – Dark") {
    ContentView()
        .environment(\.colorScheme, .dark)
}
#else
#Preview {
    ContentView()
}
#endif
