import SwiftUI
import Combine
#if canImport(Charts)
import Charts
#endif

struct StatsTabView: View {
    private enum DataLoadMode {
        case localOnly
        case fullSync
    }

    private enum StatsContentMode: String, CaseIterable, Identifiable {
        case pay
        case timeAccount

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pay:
                return "Lohn"
            case .timeAccount:
                return "Zeitkonto"
            }
        }

        var icon: String {
            switch self {
            case .pay:
                return "eurosign.circle.fill"
            case .timeAccount:
                return "plusminus.circle.fill"
            }
        }
    }

    private enum MonthSelectorStyle {
        case largeTitle
        case subtitle
    }

    private struct StatsDerivedSnapshot: Sendable {
        var key: String
        var overview: StatsMonthOverview

        static let empty = StatsDerivedSnapshot(key: "", overview: StatsMonthOverview())
    }

    @EnvironmentObject private var cloudKitService: CloudKitService
    @Bindable var settings: Settings
    @Binding var referenceMonth: Date
    var includesTimeAccount: Bool = true
    var isActive: Bool = true

    @State private var entries: [DayEntry] = []
    /// The range `entries` covers; nil until the local entries have been read.
    @State private var loadedInterval: DateInterval?
    @State private var showMonthYearPicker = false
    @State private var selectedContentMode: StatsContentMode = .pay
    @State private var modeSelectionFeedbackTrigger = 0
    @State private var derivedSnapshot = StatsDerivedSnapshot.empty
    @State private var derivedSnapshotTask: Task<Void, Never>?
    @State private var pendingDerivedSnapshotKey = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var statsModeNamespace

    private let localStore = LocalDayEntryStore.shared
    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()
    private static let compactMonthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "MMM yyyy"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if includesTimeAccount {
                        statsModeRail
                    }

                    // Skipping the zero state avoids building and animating every card twice.
                    if effectiveContentMode == .timeAccount || !derivedSnapshot.key.isEmpty {
                        statsContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .navigationTitle("Statistik")
            .toolbarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .largeTitle) {
                    statsLargeTitle
                }

                ToolbarItem(placement: .subtitle) {
                    monthYearPickerButton(style: .subtitle)
                }
            }
            .sheet(isPresented: $showMonthYearPicker) {
                MonthYearPickerSheet(
                    initialMonth: referenceMonth,
                    yearRange: monthYearPickerRange,
                    accent: settings.themeAccent.color
                ) { selectedMonth in
                    referenceMonth = selectedMonth
                }
            }
        }
        .payScopeBackground(accent: settings.themeAccent.color)
        .sensoryFeedback(.selection, trigger: modeSelectionFeedbackTrigger)
        .task(id: dataLoadTaskKey) {
            guard isActive else { return }
            await loadData()
        }
        .task(id: statsDerivedSnapshotKey) {
            guard !statsDerivedSnapshotKey.isEmpty else { return }
            scheduleStatsDerivedSnapshotRecompute(key: statsDerivedSnapshotKey)
        }
        .onChange(of: includesTimeAccount) { _, includesTimeAccount in
            guard !includesTimeAccount, selectedContentMode == .timeAccount else { return }
            selectedContentMode = .pay
        }
        .onDisappear {
            derivedSnapshotTask?.cancel()
            derivedSnapshotTask = nil
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .dayEntriesDidChange)
                .debounce(for: .seconds(1), scheduler: RunLoop.main)
        ) { _ in
            guard isActive else { return }
            Task { await loadData(mode: .localOnly) }
        }
    }

    private var dataLoadTaskKey: String {
        let interval = statsLoadInterval
        return "\(interval.start.timeIntervalSinceReferenceDate)-\(interval.end.timeIntervalSinceReferenceDate)-active-\(isActive)"
    }

    private var statsDerivedSnapshotKey: String {
        guard loadedInterval == statsLoadInterval else { return "" }
        var hasher = Hasher()
        hasher.combine(referenceMonth.startOfMonthLocal().timeIntervalSinceReferenceDate)
        // The running month grows with each day.
        hasher.combine(Date().startOfDayLocal())
        hasher.combine(dayEntriesSignature(entries))
        hasher.combine(statsCalculationSettingsSignature)
        return String(hasher.finalize())
    }

    private var statsCalculationSettingsSignature: Int {
        var hasher = Hasher()
        hasher.combine(settings.payMode.rawValue)
        hasher.combine(settings.hourlyRateCents ?? -1)
        hasher.combine(settings.monthlySalaryCents ?? -1)
        hasher.combine(settings.weeklyTargetSeconds ?? -1)
        hasher.combine(settings.vacationLookbackCount)
        hasher.combine(settings.effectiveVacationCreditingMode.rawValue)
        hasher.combine(settings.effectiveVacationFixedSeconds)
        hasher.combine(settings.countMissingAsZero)
        hasher.combine(settings.strictHistoryRequired)
        hasher.combine(settings.effectiveCalculateBreaks)
        hasher.combine(settings.effectiveHolidayCreditingMode.rawValue)
        hasher.combine(settings.effectiveHolidayFixedSeconds)
        hasher.combine(settings.scheduledWorkdaysCount)
        return hasher.finalize()
    }

    @MainActor
    private func scheduleStatsDerivedSnapshotRecompute(key: String) {
        guard key != derivedSnapshot.key || pendingDerivedSnapshotKey != key else { return }

        derivedSnapshotTask?.cancel()
        pendingDerivedSnapshotKey = key

        let entrySnapshots = entries.map(CalculationInputSnapshot.init)
        let settingsSnapshot = CalculationSettingsSnapshot(settings)
        let referenceMonthStart = referenceMonth.startOfMonthLocal()

        derivedSnapshotTask = Task { @MainActor in
            let snapshot = await Task.detached(priority: .userInitiated) {
                StatsDerivedSnapshot(
                    key: key,
                    overview: StatsMonthOverview.make(
                        month: referenceMonthStart,
                        entries: entrySnapshots,
                        settings: settingsSnapshot
                    )
                )
            }.value

            guard !Task.isCancelled else { return }
            guard pendingDerivedSnapshotKey == key else { return }
            derivedSnapshot = snapshot
        }
    }

    @ViewBuilder
    private var statsContent: some View {
        switch effectiveContentMode {
        case .pay:
            monthOverview
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
        case .timeAccount:
            HoursAccountTabView(
                settings: settings,
                referenceMonth: $referenceMonth,
                presentation: .embedded
            )
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
        }
    }

    private var effectiveContentMode: StatsContentMode {
        includesTimeAccount ? selectedContentMode : .pay
    }

    private var statsModeRail: some View {
        HStack(spacing: 5) {
            ForEach(StatsContentMode.allCases) { mode in
                statsModeButton(mode)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity)
        .payScopeGlassControl(
            accent: settings.themeAccent.color,
            cornerRadius: 25,
            tintOpacity: 0.055,
            isInteractive: false
        )
    }

    private func statsModeButton(_ mode: StatsContentMode) -> some View {
        let isSelected = effectiveContentMode == mode

        return Button {
            guard selectedContentMode != mode else { return }
            withAnimation(PayScopeMotion.standard(reduceMotion: reduceMotion)) {
                selectedContentMode = mode
            }
            modeSelectionFeedbackTrigger += 1
        } label: {
            ZStack {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(Color(.tertiarySystemFill).opacity(0.76))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(settings.themeAccent.color.opacity(0.16), lineWidth: 0.8)
                        )
                        .matchedGeometryEffect(
                            id: reduceMotion ? "stats-mode-\(mode.id)" : "stats-mode-selection",
                            in: statsModeNamespace
                        )
                }

                HStack(spacing: 7) {
                    Image(systemName: mode.icon)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                    Text(mode.title)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                }
                .foregroundStyle(isSelected ? settings.themeAccent.color : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(
            PayScopeLiquidGlassPressButtonStyle(
                accent: settings.themeAccent.color,
                shape: Capsule(style: .continuous),
                tintOpacity: 0.04,
                pressedScale: 0.975
            )
        )
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var overview: StatsMonthOverview {
        derivedSnapshot.overview
    }

    private var previousMonth: Date {
        let monthStart = referenceMonth.startOfMonthLocal()
        return Calendar.current.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
    }

    /// The month and the one before it, plus the weeks credited days refer to.
    private var statsLoadInterval: DateInterval {
        let monthEnd = Calendar.current.dateInterval(of: .month, for: referenceMonth)?.end ?? referenceMonth
        return DateInterval(
            start: previousMonth.addingDays(-7 * settings.vacationLookbackCount),
            end: monthEnd
        )
    }

    private var weeklyTargetSeconds: Int? {
        guard let target = settings.weeklyTargetSeconds, target > 0 else { return nil }
        return target
    }

    private var monthTargetSeconds: Int? {
        weeklyTargetSeconds.map {
            Int((Double($0) / 7.0 * Double(overview.daysInMonth)).rounded())
        }
    }

    private var monthTitle: String {
        Self.monthTitleFormatter.string(from: referenceMonth)
    }

    private var compactMonthTitle: String {
        Self.compactMonthTitleFormatter.string(from: referenceMonth)
    }

    private var monthYearPickerRange: ClosedRange<Int> {
        let currentYear = Calendar.current.component(.year, from: Date())
        let referenceYear = Calendar.current.component(.year, from: referenceMonth)
        return min(currentYear, referenceYear) - 25...max(currentYear, referenceYear) + 25
    }

    private var monthOverview: some View {
        VStack(alignment: .leading, spacing: 22) {
            monthTotal

            if overview.payPoints.contains(where: { $0.cents > 0 })
                || overview.previousPayPoints.contains(where: { $0.cents > 0 }) {
                StatsPayCourse(
                    overview: overview,
                    monthName: StatsFormatters.monthName.string(from: referenceMonth),
                    previousMonthName: StatsFormatters.monthName.string(from: previousMonth),
                    accent: settings.themeAccent.color
                )
            }

            Divider()

            StatsWeekBars(
                weeks: overview.weeks,
                targetSeconds: weeklyTargetSeconds,
                accent: settings.themeAccent.color
            )

            monthFacts
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthTotal: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(PayScopeFormatters.currencyString(cents: overview.totalCents))
                .payScopeFont(size: 48, weight: .bold, relativeTo: .largeTitle)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .payScopeNumericTransition(value: overview.totalCents)
            Text(comparisonText)
                .font(.system(.callout, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var comparisonText: String {
        guard overview.activeDays > 0 || overview.totalCents > 0 else {
            return "Noch keine Einträge in diesem Monat"
        }
        guard let comparison = overview.comparison else {
            return "\(overview.activeDays) \(overview.activeDays == 1 ? "Tag" : "Tage") mit Einträgen"
        }
        let previousName = StatsFormatters.monthName.string(from: previousMonth)
        let range = comparison.throughDay.map { " bis zum \($0)." } ?? ""
        let amount = StatsFormatters.wholeCurrencyString(cents: abs(comparison.differenceCents))
        if comparison.differenceCents == 0 {
            return "Genauso viel wie im \(previousName)\(range)"
        }
        return "\(amount) \(comparison.differenceCents > 0 ? "mehr" : "weniger") als im \(previousName)\(range)"
    }

    private var monthFacts: some View {
        HStack(alignment: .top, spacing: 16) {
            if let monthTargetSeconds, monthTargetSeconds > 0 {
                let remaining = monthTargetSeconds - overview.totalSeconds
                let percent = Int((Double(overview.totalSeconds) / Double(monthTargetSeconds) * 100).rounded())
                fact(value: "\(percent) %", label: "vom Monatsziel")
                fact(
                    value: StatsFormatters.hours(abs(remaining)),
                    label: remaining > 0 ? "fehlen noch" : "über dem Ziel"
                )
            } else {
                fact(value: StatsFormatters.hours(overview.totalSeconds), label: "Stunden")
                fact(value: "\(overview.activeDays)", label: overview.activeDays == 1 ? "Tag" : "Tage")
            }
            fact(value: StatsFormatters.hours(overview.averageSecondsPerDay), label: "Ø pro Tag")
        }
    }

    private func fact(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .payScopeNumericTransition(value: value)
            Text(label)
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var statsLargeTitle: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Statistik")
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .lineLimit(1)
                .layoutPriority(1)
            Spacer()
            VStack{
                monthYearPickerButton(style: .largeTitle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func monthYearPickerButton(style: MonthSelectorStyle) -> some View {
        Button {
            showMonthYearPicker = true
        } label: {
            HStack(spacing: style == .largeTitle ? 5 : 4) {
                ViewThatFits(in: .horizontal) {
                    Text(monthTitle)
                        .payScopeTextTransition(value: monthTitle)
                    Text(compactMonthTitle)
                        .payScopeTextTransition(value: compactMonthTitle)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.76)

                Image(systemName: "chevron.down")
                    .font(.system(size: style == .largeTitle ? 11 : 9, weight: .bold))
            }
            .font(monthSelectorFont(style: style))
            .foregroundStyle(monthSelectorForeground(style: style))
            .padding(.horizontal, style == .largeTitle ? 10 : 0)
            .padding(.vertical, style == .largeTitle ? 6 : 0)
            .background {
                if style == .largeTitle {
                    Capsule()
                        .fill(settings.themeAccent.color.opacity(0.14))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Monat und Jahr auswählen")
        .accessibilityValue(monthTitle)
    }

    private func monthSelectorFont(style: MonthSelectorStyle) -> Font {
        switch style {
        case .largeTitle:
            return .system(.subheadline, design: .rounded).weight(.semibold)
        case .subtitle:
            return .system(.caption, design: .rounded).weight(.regular)
        }
    }

    private func monthSelectorForeground(style: MonthSelectorStyle) -> HierarchicalShapeStyle {
        switch style {
        case .largeTitle:
            return .primary
        case .subtitle:
            return .secondary
        }
    }

    @MainActor
    private func loadData(mode: DataLoadMode = .fullSync) async {
        let interval = statsLoadInterval
        let localEntries = mode == .localOnly
            ? localStore.loadAll(in: interval)
            : await localStore.loadAllInBackground(in: interval)
        // Another month may have been picked while this one was loading.
        guard !Task.isCancelled, interval == statsLoadInterval else { return }
        applyEntriesIfChanged(deduplicateEntriesByLocalDayKeepingNewest(localEntries))
        loadedInterval = interval
        guard mode == .fullSync else { return }

        // Offline: the local entries are already on screen.
        guard let fetchedEntries = try? await cloudKitService.fetchDayEntries(in: interval) else { return }
        let tombstonesByDay = Dictionary(
            localStore.loadDeletionTombstones().map { (dayKey($0.date), $0.lastModified) },
            uniquingKeysWith: { current, incoming in
                incoming > current ? incoming : current
            }
        )
        let cloudEntries = deduplicateEntriesByLocalDayKeepingNewest(fetchedEntries).filter { cloudEntry in
            guard let deletedAt = tombstonesByDay[dayKey(cloudEntry.date)] else { return true }
            return deletedAt < cloudEntry.updatedAt
        }
        // Read again, so edits made during the fetch are kept.
        let currentLocalEntries = await localStore.loadAllInBackground(in: interval)
        localStore.upsertManyInBackground(cloudEntries)
        guard !Task.isCancelled, interval == statsLoadInterval else { return }
        applyEntriesIfChanged(
            mergeEntriesByLocalDayKeepingNewest(local: currentLocalEntries, remote: cloudEntries)
        )
    }

    private func applyEntriesIfChanged(_ newEntries: [DayEntry]) {
        guard dayEntriesSignature(newEntries) != dayEntriesSignature(entries) else { return }
        entries = newEntries
    }

    private func dayEntriesSignature(_ values: [DayEntry]) -> Int {
        var hasher = Hasher()
        hasher.combine(values.count)
        for value in values.sorted(by: { $0.date < $1.date }) {
            hasher.combine(value.date.timeIntervalSinceReferenceDate)
            hasher.combine(value.updatedAt.timeIntervalSinceReferenceDate)
            hasher.combine(value.type.rawValue)
            hasher.combine(value.manualWorkedSeconds ?? -1)
            hasher.combine(value.creditedOverrideSeconds ?? -1)
            hasher.combine(value.shiftStart?.timeIntervalSinceReferenceDate ?? -1)
            hasher.combine(value.shiftEnd?.timeIntervalSinceReferenceDate ?? -1)
            hasher.combine(value.breakSeconds ?? -1)
            hasher.combine(value.alwaysApplyFifteenMinuteBuffer ?? false)
            hasher.combine(value.segments.count)
            for segment in value.segments.sorted(by: { $0.start < $1.start }) {
                hasher.combine(segment.start.timeIntervalSinceReferenceDate)
                hasher.combine(segment.end.timeIntervalSinceReferenceDate)
                hasher.combine(segment.breakSeconds)
            }
        }
        return hasher.finalize()
    }

    private func deduplicateEntriesByLocalDayKeepingNewest(_ source: [DayEntry]) -> [DayEntry] {
        let byDay = Dictionary(
            source.map { (dayKey($0.date), $0) },
            uniquingKeysWith: { existing, candidate in
                candidate.updatedAt > existing.updatedAt ? candidate : existing
            }
        )
        return byDay.values.sorted { $0.date < $1.date }
    }

    private func mergeEntriesByLocalDayKeepingNewest(local: [DayEntry], remote: [DayEntry]) -> [DayEntry] {
        deduplicateEntriesByLocalDayKeepingNewest(local + remote)
    }

    private func dayKey(_ date: Date) -> String {
        let day = date.startOfDayLocal()
        let year = Calendar.current.component(.year, from: day)
        let month = Calendar.current.component(.month, from: day)
        let dayOfMonth = Calendar.current.component(.day, from: day)
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }
}

private enum StatsFormatters {
    static let monthName: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "LLLL"
        return formatter
    }()

    private static let wholeCurrency: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale.current
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    static func wholeCurrencyString(cents: Int) -> String {
        wholeCurrency.string(from: NSNumber(value: Double(cents) / 100)) ?? "-"
    }

    static func hours(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        return String(format: "%d:%02d h", minutes / 60, minutes % 60)
    }
}

/// Pay building up over the month, against the month before.
private struct StatsPayCourse: View {
    let overview: StatsMonthOverview
    let monthName: String
    let previousMonthName: String
    let accent: Color

    @State private var selectedDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { legend }
                VStack(alignment: .leading, spacing: 4) { legend }
            }
#if canImport(Charts)
            chart
#endif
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

    @ViewBuilder
    private var legend: some View {
        if let shownDay {
            Text("Bis \(shownDay).")
                .font(.system(.footnote, design: .rounded).weight(.semibold))
        }
        legendItem(name: monthName, color: accent, points: overview.payPoints)
        if hasPreviousMonth {
            legendItem(name: previousMonthName, color: .secondary, points: overview.previousPayPoints)
        }
    }

    private var hasPreviousMonth: Bool {
        (overview.previousPayPoints.last?.cents ?? 0) > 0
    }

    private func legendItem(name: String, color: Color, points: [StatsMonthOverview.PayPoint]) -> some View {
        HStack(spacing: 7) {
            Capsule()
                .fill(color)
                .frame(width: 14, height: 4)
            if let shownDay, let point = points.last(where: { $0.day <= shownDay }) {
                Text("\(name) \(StatsFormatters.wholeCurrencyString(cents: point.cents))")
            } else {
                Text(name)
            }
        }
        .font(.system(.footnote, design: .rounded))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }

#if canImport(Charts)
    private var chart: some View {
        Chart {
            ForEach(overview.payPoints) { point in
                AreaMark(
                    x: .value("Tag", point.day),
                    y: .value("Lohn", euros(point))
                )
                .foregroundStyle(accent.opacity(0.1))
            }

            if hasPreviousMonth {
                ForEach(overview.previousPayPoints) { point in
                    LineMark(
                        x: .value("Tag", point.day),
                        y: .value("Lohn", euros(point)),
                        series: .value("Monat", previousMonthName)
                    )
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }

            ForEach(overview.payPoints) { point in
                LineMark(
                    x: .value("Tag", point.day),
                    y: .value("Lohn", euros(point)),
                    series: .value("Monat", monthName)
                )
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }

            if let last = overview.payPoints.last, last.cents > 0 {
                PointMark(x: .value("Tag", last.day), y: .value("Lohn", euros(last)))
                    .foregroundStyle(accent)
                    .symbolSize(100)
            }

            if let shownDay {
                RuleMark(x: .value("Tag", shownDay))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: 0...31)
        .chartYScale(domain: 0...yMaximum)
        .chartXAxis {
            AxisMarks(values: [8, 15, 22, 29]) { value in
                AxisValueLabel {
                    if let day = value.as(Int.self) {
                        Text("\(day).")
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text(StatsFormatters.wholeCurrencyString(cents: Int(amount * 100)))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedDay)
        .frame(height: 184)
        .accessibilityLabel("Lohnverlauf \(monthName)")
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

/// One bar per calendar week, with a mark at the weekly target.
private struct StatsWeekBars: View {
    let weeks: [StatsMonthOverview.Week]
    let targetSeconds: Int?
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Wochen")
                    .font(.system(.headline, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let targetSeconds {
                    HStack(spacing: 7) {
                        Rectangle()
                            .fill(.primary)
                            .frame(width: 2, height: 16)
                        Text("Ziel \(targetSeconds % 3600 == 0 ? "\(targetSeconds / 3600) h" : StatsFormatters.hours(targetSeconds))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(.footnote, design: .rounded))
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(weeks) { week in
                    GridRow {
                        Text("KW \(week.number)")
                            .fontWeight(.semibold)
                        bar(for: week)
                        Text(StatsFormatters.hours(week.seconds))
                            .fontWeight(.bold)
                            .gridColumnAlignment(.trailing)
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.system(.subheadline, design: .rounded))
            .monospacedDigit()
        }
    }

    /// Leaves some room behind the target so its mark never sits on the edge.
    private var scaleSeconds: Double {
        let longest = weeks.map(\.seconds).max() ?? 0
        return max(1, Double(max(longest, targetSeconds ?? 0)) * 1.1)
    }

    private func bar(for week: StatsMonthOverview.Week) -> some View {
        GeometryReader { proxy in
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            ZStack(alignment: .leading) {
                shape.fill(.quaternary)
                shape
                    .fill(accent)
                    .frame(width: proxy.size.width * max(0, Double(week.seconds)) / scaleSeconds)
            }
            // An overlay, so the taller mark does not stretch the bar.
            .overlay(alignment: .leading) {
                if let targetSeconds {
                    Rectangle()
                        .fill(.primary)
                        .frame(width: 2, height: 22)
                        .offset(x: proxy.size.width * Double(targetSeconds) / scaleSeconds - 1)
                }
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}
