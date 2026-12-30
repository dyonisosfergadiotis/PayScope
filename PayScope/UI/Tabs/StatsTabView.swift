import SwiftUI
import Combine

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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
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
                .padding(.vertical, 12)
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
        .background(Color.payScopePage.ignoresSafeArea())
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
        StatsMonthCards(
            overview: overview,
            month: referenceMonth,
            hourlyRateCents: settings.payMode == .hourly ? settings.hourlyRateCents : nil,
            weeklyTargetSeconds: weeklyTargetSeconds,
            palette: CalendarPalette(settings: settings, colorScheme: colorScheme, contrast: contrast)
        )
    }

    private var statsLargeTitle: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Statistik")
                .font(.largeTitle.bold())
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
            .padding(.horizontal, style == .largeTitle ? 16 : 0)
            .frame(minHeight: style == .largeTitle ? 44 : 0)
            .background {
                if style == .largeTitle {
                    Capsule().fill(Color.payScopeCard)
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
            return .body.weight(.semibold)
        case .subtitle:
            return .caption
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
