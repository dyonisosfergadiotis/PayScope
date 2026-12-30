import SwiftUI
import UIKit
import CloudKit
import Combine
import Network
import SwiftData
import WatchConnectivity
import WidgetKit

struct RootView: View {
    @EnvironmentObject private var cloudKitService: CloudKitService
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    private let localStore = LocalDayEntryStore.shared
    private let calculationService = CalculationService()
    @State private var settingsList: [Settings] = []
    @State private var entries: [DayEntry] = []

    @State private var didRunInitialLiveActivitySync = false
    @State private var isSyncingLiveActivity = false
    @State private var didBootstrapSettings = false
    @State private var hasSeenOfflineState = false
    @State private var hasHandledInitialActivePhase = false
    @State private var pendingLiveActivitySyncTask: Task<Void, Never>?
    @State private var pendingWatchSnapshotSyncTask: Task<Void, Never>?
    @State private var pendingWidgetReloadTask: Task<Void, Never>?
    @StateObject private var connectivityMonitor = ConnectivityMonitor()
    @StateObject private var watchSnapshotBridge = WatchSnapshotBridge()

    @State private var showsOnboarding = false
    @State private var isLoadingData = false

    var body: some View {
        Group {
            if let settings = settingsList.first {
                MainTabNavigationView(
                    settings: settings,
                    isOffline: !connectivityMonitor.isOnline
                )
                .task {
                    guard !didRunInitialLiveActivitySync else { return }
                    didRunInitialLiveActivitySync = true
                    await syncLiveActivity()
                    scheduleWatchSnapshotSync()
                    Task { @MainActor in
                        await loadData()
                        await syncLiveActivity()
                        scheduleWatchSnapshotSync()
                    }
                }
            } else {
                PayScopeLaunchView()
                    .task {
                        guard !didBootstrapSettings else { return }
                        didBootstrapSettings = true

                        // Local-first: load (and de-duplicate) the local Settings singleton
                        let descriptor = FetchDescriptor<Settings>(predicate: #Predicate<Settings> { $0.key == "singleton" })
                        let fetched = (try? modelContext.fetch(descriptor)) ?? []

                        let local: Settings
                        if let newest = fetched.max(by: { $0.updatedAt < $1.updatedAt }) {
                            local = newest

                            // Keep only the newest local settings singleton.
                            for s in fetched where s !== newest {
                                modelContext.delete(s)
                            }
                            try? modelContext.save()
                        } else {
                            // Fresh local installs should not outrank an existing cloud singleton.
                            let created = Settings(key: "singleton", updatedAt: .distantPast)
                            modelContext.insert(created)
                            try? modelContext.save()
                            local = created
                        }

                        settingsList = [local]
                        await refreshSettingsFromCloud(pushLocalIfMissing: true)
                        if let current = settingsList.first {
                            Task {
                                await CreditedSnapshotRefresher.repairAllSnapshotsIfNeeded(settings: current)
                            }
                        }
                        showsOnboarding = !local.hasCompletedOnboarding && !UserDefaults.standard.bool(forKey: "payscope.onboarding.completed.sticky")
                }
            }
        }
        .fullScreenCover(isPresented: $showsOnboarding) {
            if let settings = settingsList.first {
                OnboardingContainerView(settings: settings)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dayEntriesDidChange)) { _ in
            scheduleWatchSnapshotSync()
            reloadAppWidgets()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .dayEntriesDidChange)
                .debounce(for: .seconds(1), scheduler: RunLoop.main)
        ) { _ in
            guard scenePhase == .active else { return }
            Task {
                refreshEntriesFromLocalStore()
                await syncLiveActivity()
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .settingsDidChange)
                .receive(on: RunLoop.main)
        ) { _ in
            // Every tap in the settings saves; one refresh after the last is enough.
            scheduleLiveActivitySync(delayNanoseconds: 800_000_000)
            scheduleWatchSnapshotSync(delayNanoseconds: 800_000_000)
            scheduleWidgetReload()
        }
        .task {
            PayScopeChangeSync.shared.installReload {
                await refreshSettingsFromCloud(pushLocalIfMissing: false)
                while isLoadingData {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                let success = await loadData()
                await syncLiveActivity()
                syncWatchSnapshotIfPossible()
                reloadAppWidgets()
                NotificationCenter.default.post(name: .payScopeCloudDidReload, object: nil)
                return success
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            Task {
                try? await PayScopeChangeSync.shared.ensureSubscriptions()
                await PayScopeChangeSync.shared.requestReload()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .payScopePushChanged)) { _ in
            scheduleLiveActivitySync()
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchSnapshotRefreshRequested)) { notification in
            Task {
                let request = notification.object as? WatchSnapshotRefreshRequest
                await refreshSettingsFromCloud(
                    pushLocalIfMissing: false,
                    preferRemote: request?.userInitiated == true
                )
                await loadDataAfterCurrentLoad()
                syncWatchSnapshotIfPossible()
                reloadAppWidgets()
                request?.finish()
            }
        }
        .onChange(of: settingsList.first?.effectiveShowLiveActivity ?? true) { _, _ in
            guard scenePhase == .active else { return }
            scheduleLiveActivitySync()
        }
        .onChange(of: settingsList.first?.updatedAt) { _, _ in
            scheduleLiveActivitySync(delayNanoseconds: 800_000_000)
            scheduleWatchSnapshotSync(delayNanoseconds: 800_000_000)
            scheduleWidgetReload()
        }
        .onChange(of: settingsList.first?.themeAccent) { _, newAccent in
            guard let newAccent else { return }
            #if os(iOS)
            AppIconManager.applyIcon(for: newAccent)
            #endif
        }
        .task(id: scenePhase) { await maintainLocalLiveActivity() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                Task { await syncLiveActivity() }
                if pendingWidgetReloadTask != nil {
                    // The app may be suspended before the delayed refresh runs.
                    pendingWidgetReloadTask?.cancel()
                    pendingWidgetReloadTask = nil
                    syncWatchSnapshotIfPossible()
                    reloadAppWidgets()
                }
            }
            if newPhase == .active {
                #if os(iOS)
                if let accent = settingsList.first?.themeAccent {
                    AppIconManager.applyIcon(for: accent)
                }
                #endif
                Task { try? await PayScopeChangeSync.shared.ensureSubscriptions() }
                // Initial activation already runs startup tasks above.
                if !hasHandledInitialActivePhase {
                    hasHandledInitialActivePhase = true
                    return
                }
                // Refresh all cloud-backed state when returning to foreground.
                Task {
                    await refreshSettingsFromCloud(pushLocalIfMissing: false)
                    await loadDataAfterCurrentLoad()
                    await syncLiveActivity()
                }
                scheduleWatchSnapshotSync()
                return
            }
        }
        .onChange(of: connectivityMonitor.isOnline) { _, isOnline in
            guard isOnline else {
                hasSeenOfflineState = true
                return
            }

            guard hasSeenOfflineState else { return }
            hasSeenOfflineState = false
            Task {
                await refreshSettingsFromCloud(pushLocalIfMissing: true)
                await loadDataAfterCurrentLoad()
                await syncLiveActivity()
            }
        }
        .onDisappear {
            pendingLiveActivitySyncTask?.cancel()
            pendingWatchSnapshotSyncTask?.cancel()
        }
    }

    @MainActor
    private func maintainLocalLiveActivity() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            await syncLiveActivity()
        }
    }

    private func scheduleLiveActivitySync(delayNanoseconds: UInt64 = 0) {
        pendingLiveActivitySyncTask?.cancel()
        pendingLiveActivitySyncTask = Task { @MainActor in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            guard scenePhase == .active else { return }
            await syncLiveActivity()
        }
    }

    private func scheduleWatchSnapshotSync(delayNanoseconds: UInt64 = 0) {
        pendingWatchSnapshotSyncTask?.cancel()
        pendingWatchSnapshotSyncTask = Task { @MainActor in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled else { return }
            syncWatchSnapshotIfPossible()
        }
    }

    private func scheduleWidgetReload() {
        pendingWidgetReloadTask?.cancel()
        pendingWidgetReloadTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            pendingWidgetReloadTask = nil
            reloadAppWidgets()
        }
    }

    @MainActor
    private func reloadAppWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func liveActivitySyncInterval(reference: Date = .now) -> DateInterval {
        let dayStart = reference.startOfDayLocal()
        let weekStart = calculationService.weekStartDate(for: dayStart)
        return DateInterval(start: weekStart, end: dayStart.addingDays(35))
    }

    private func watchSnapshotSyncInterval(reference: Date = .now) -> DateInterval {
        let dayStart = reference.startOfDayLocal()
        return DateInterval(start: dayStart.addingDays(-84), end: dayStart.addingDays(84))
    }

    @MainActor
    private func syncLiveActivity() async {
        guard !isSyncingLiveActivity else { return }
        guard let settings = settingsList.first else { return }

        isSyncingLiveActivity = true
        defer { isSyncingLiveActivity = false }

        let scheduleEntries = mergedEntriesForLiveActivity()
        await PayScopeLiveActivityManager.syncAtAppLaunch(settings: settings, entries: scheduleEntries)
    }

    private func mergedEntriesForLiveActivity() -> [DayEntry] {
        let interval = liveActivitySyncInterval()
        let localEntries = localStore.loadAll(in: interval)
        let merged = Dictionary(
            (localEntries + entries).map { ($0.date.startOfDayLocal(), $0) },
            uniquingKeysWith: { existing, candidate in
                preferredEntryForSameDay(existing: existing, candidate: candidate)
            }
        )
        return merged.values.filter(\.isRealTrackedDay).sorted { $0.date < $1.date }
    }

    private func mergedEntriesForWatchSnapshot() -> [DayEntry] {
        let interval = watchSnapshotSyncInterval()
        let localEntries = localStore.loadAll(in: interval)
        let merged = Dictionary(
            (localEntries + entries).map { ($0.date.startOfDayLocal(), $0) },
            uniquingKeysWith: { existing, candidate in
                preferredEntryForSameDay(existing: existing, candidate: candidate)
            }
        )
        return merged.values.filter(\.isRealTrackedDay).sorted { $0.date < $1.date }
    }

    private func preferredEntryForSameDay(existing: DayEntry, candidate: DayEntry) -> DayEntry {
        if existing.isRealTrackedDay != candidate.isRealTrackedDay {
            return candidate.isRealTrackedDay ? candidate : existing
        }
        return candidate.updatedAt > existing.updatedAt ? candidate : existing
    }

    @MainActor
    private func syncWatchSnapshotIfPossible() {
        guard let settings = settingsList.first else { return }

        let mergedEntries = mergedEntriesForWatchSnapshot()
        let entriesByDate = calculationService.makeEntriesByDateLookup(from: mergedEntries)
        let now = Date()
        let days = mergedEntries.map { day in
            let result = calculationService.dayComputation(
                for: day,
                entriesByDate: entriesByDate,
                settings: settings
            )
            let earnedSoFarSeconds = calculationService.earnedSecondsSoFar(
                for: day,
                asOf: now,
                entriesByDate: entriesByDate,
                settings: settings
            )
            return WatchSnapshotDayPayload(
                date: day.date.startOfDayLocal(),
                dayTypeRawValue: day.type.rawValue,
                dayTypeLabel: day.type.label,
                iconName: day.type.icon,
                categoryColorRawValue: settings.categoryColorSelection(for: day.type)?.rawValue ?? ShiftCategoryColor.monochrome.rawValue,
                workedSeconds: result.valueSecondsOrZero,
                payCents: result.valueCentsOrZero,
                earnedSoFarSeconds: earnedSoFarSeconds,
                earnedSoFarPayCents: calculationService.payCents(for: earnedSoFarSeconds, settings: settings),
                shiftStart: day.shiftStart,
                shiftEnd: day.shiftEnd,
                breakSeconds: max(0, day.breakSeconds ?? 0),
                tipAmountCents: max(0, day.tipAmountCents ?? 0),
                updatedAt: day.updatedAt
            )
        }

        watchSnapshotBridge.push(
            snapshot: WatchSnapshotPayload(
                generatedAt: now,
                themeAccentRawValue: settings.themeAccent.rawValue,
                calendarSummaryDisplayModeRawValue: settings.effectiveCalendarSummaryDisplayMode.rawValue,
                calendarHoursBreakModeRawValue: settings.effectiveCalendarHoursBreakMode.rawValue,
                showTipsAmount: settings.effectiveShowTipsButtonAmount,
                days: days
            )
        )
    }

    @MainActor
    private func refreshEntriesFromLocalStore() {
        entries = localStore.loadAll(in: watchSnapshotSyncInterval()).sorted { $0.date < $1.date }
        scheduleWatchSnapshotSync(delayNanoseconds: 300_000_000)
    }

    @MainActor
    private func loadDataAfterCurrentLoad() async {
        while isLoadingData {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        await loadData()
    }

    @MainActor
    @discardableResult
    private func loadData() async -> Bool {
        guard !isLoadingData else { return false }
        isLoadingData = true
        defer { isLoadingData = false }

        let interval = watchSnapshotSyncInterval()
        let localEntries = localStore.loadAll(in: interval)
        if entries.isEmpty {
            entries = localEntries.sorted { $0.date < $1.date }
            scheduleWatchSnapshotSync()
        }

        do {
            let tombstonesByDay = Dictionary(
                localStore.loadDeletionTombstones().map { (dayKey($0.date), $0.lastModified) },
                uniquingKeysWith: { current, incoming in
                    incoming > current ? incoming : current
                }
            )
            let cloudEntries = try await cloudKitService.fetchDayEntries(in: interval).filter { cloudEntry in
                guard let deletedAt = tombstonesByDay[dayKey(cloudEntry.date)] else { return true }
                return deletedAt < cloudEntry.updatedAt
            }
            let merged = Dictionary(
                (localEntries + cloudEntries).map { ($0.date.startOfDayLocal(), $0) },
                uniquingKeysWith: { existing, candidate in
                    preferredEntryForSameDay(existing: existing, candidate: candidate)
                }
            )
            entries = merged.values.sorted { $0.date < $1.date }
            localStore.upsertMany(cloudEntries, notify: false)
            scheduleWatchSnapshotSync()
            return true
        } catch {
            #if DEBUG
            print("Failed to load data from CloudKit: \(error)")
            #endif
            scheduleWatchSnapshotSync()
            return false
        }
    }

    private func dayKey(_ date: Date) -> String {
        let day = date.startOfDayLocal()
        let year = Calendar.current.component(.year, from: day)
        let month = Calendar.current.component(.month, from: day)
        let dayOfMonth = Calendar.current.component(.day, from: day)
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }

    @MainActor
    private func refreshSettingsFromCloud(
        pushLocalIfMissing: Bool,
        preferRemote: Bool = false
    ) async {
        defer { scheduleWatchSnapshotSync() }
        guard let local = settingsList.first else { return }
        cloudKitService.applyPendingCategoryColors(to: local)
        cloudKitService.applyPendingPreferences(to: local)
        guard cloudKitService.pendingSettingsWrites == 0 else { return }
        let writeGeneration = cloudKitService.settingsWriteGeneration

        do {
            if let remote = try await cloudKitService.fetchSettingsSingleton() {
                // Ignore a fetch started before an explicit settings edit.
                guard cloudKitService.pendingSettingsWrites == 0,
                      cloudKitService.settingsWriteGeneration == writeGeneration else { return }
                local.applyValues(from: remote)
                cloudKitService.applyPendingCategoryColors(to: local)
                cloudKitService.applyPendingPreferences(to: local)
                try? modelContext.save()
                settingsList = [local]
                if cloudKitService.hasPendingCategoryColors || cloudKitService.hasPendingPreferences {
                    try await cloudKitService.saveSettings(local)
                }
                cloudKitService.publishAppearanceSettings(local)
                return
            }

            guard cloudKitService.pendingSettingsWrites == 0,
                  cloudKitService.settingsWriteGeneration == writeGeneration else { return }
            if pushLocalIfMissing {
                try? modelContext.save()
                try await cloudKitService.saveSettings(local)
            }
        } catch {
            // Offline or CloudKit error: keep local settings.
        }
    }
}

private final class ConnectivityMonitor: ObservableObject {
    @Published private(set) var isOnline = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "PayScope.ConnectivityMonitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isOnline = path.status == .satisfied
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}

private enum MainAppTab: Hashable {
    case calendar
    case stats
    case hoursAccount
    case settings
    case addShift
}

private struct MainTabNavigationView: View {
    @Bindable var settings: Settings
    let isOffline: Bool

    @State private var selection: MainAppTab = .calendar
    @State private var previousContentSelection: MainAppTab = .calendar
    @State private var displayedMonth = Date().startOfMonthLocal()
    // Hidden tabs keep their own month, so calendar swipes do not recalculate them.
    @State private var statsMonth = Date().startOfMonthLocal()
    @State private var hoursAccountMonth = Date().startOfMonthLocal()
    @State private var tabSelectionFeedbackTrigger = 0
    @State private var isShiftEditorPresented = false
    @AppStorage(FeatureSplashNotes.storageKey) private var hasSeenFeatureSplash = false


    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Kalender", systemImage: "calendar", value: MainAppTab.calendar) {
                CalendarTabView(displayedMonth: $displayedMonth, settings: settings, isOffline: isOffline)
            }

            Tab("Statistik", systemImage: "chart.bar.xaxis", value: MainAppTab.stats) {
                StatsTabView(
                    settings: settings,
                    referenceMonth: $statsMonth,
                    includesTimeAccount: false,
                    isActive: selection == .stats
                )
            }

            if !settings.effectiveAushilfeModeEnabled {
                Tab("Stundenkonto", systemImage: "plusminus.circle", value: MainAppTab.hoursAccount) {
                    HoursAccountTabView(settings: settings, referenceMonth: $hoursAccountMonth)
                }
            }

            Tab("Einstellungen", systemImage: "gearshape", value: MainAppTab.settings) {
                SettingsTabView(settings: settings)
                    .payScopeBackground(accent: settings.themeAccent.color)
            }

            Tab(
                "Schicht hinzufügen",
                systemImage: "plus",
                value: MainAppTab.addShift,
                role: {
                    if #available(iOS 27, *) {
                        return .prominent
                    } else {
                        return .search
                    }
                }()
            ) {
                Color.clear
            }
        }
            .tint(settings.themeAccent.color)
            .sensoryFeedback(.selection, trigger: tabSelectionFeedbackTrigger)
            .onChange(of: selection) { oldSelection, newSelection in
                tabSelectionFeedbackTrigger += 1
                if newSelection == .addShift {
                    isShiftEditorPresented = true
                    selection = oldSelection == .addShift ? previousContentSelection : oldSelection
                } else {
                    previousContentSelection = newSelection
                }
            }
            .onChange(of: statsMonth) { _, month in
                guard selection == .stats else { return }
                displayedMonth = month.startOfMonthLocal()
            }
            .onChange(of: hoursAccountMonth) { _, month in
                guard selection == .hoursAccount else { return }
                displayedMonth = month.startOfMonthLocal()
            }
            .onChange(of: displayedMonth) { _, _ in
                // A shift added from another tab can move the shared month.
                updateMonth(for: selection)
            }
            .onChange(of: settings.effectiveAushilfeModeEnabled) { _, isEnabled in
                guard isEnabled, selection == .hoursAccount else { return }
                selection = .calendar
            }
            .sheet(isPresented: $isShiftEditorPresented) {
                DayEditorView(
                    date: Date(),
                    settings: settings,
                    onDaySaved: { date, _ in
                        displayedMonth = date.startOfMonthLocal()
                    }
                )
            }
            .sheet(isPresented: featureSplashSheetBinding) {
                FeatureSplashSheetView(
                    items: FeatureSplashNotes.items,
                    settings: settings,
                    onDone: {
                        hasSeenFeatureSplash = true
                    }
                )
            }
    }

    /// Hands the shared month over together with the tab change, before the tab renders.
    private var tabSelection: Binding<MainAppTab> {
        Binding(
            get: { selection },
            set: { newSelection in
                updateMonth(for: newSelection)
                selection = newSelection
            }
        )
    }

    private func updateMonth(for tab: MainAppTab) {
        switch tab {
        case .stats where statsMonth != displayedMonth:
            statsMonth = displayedMonth
        case .hoursAccount where hoursAccountMonth != displayedMonth:
            hoursAccountMonth = displayedMonth
        default:
            break
        }
    }

    private var featureSplashSheetBinding: Binding<Bool> {
        Binding(
            get: {
                // PayScope Classic keeps the old calendar and settings.
                !hasSeenFeatureSplash && !PayScopeEdition.isClassic
            },
            set: { isPresented in
                guard !isPresented else { return }
                hasSeenFeatureSplash = true
            }
        )
    }
}

struct HoursAccountTabView: View {
    enum Presentation {
        case standalone
        case embedded
    }

    private enum DataLoadMode {
        case localOnly
        case fullSync
    }

    private enum MonthSelectorStyle {
        case largeTitle
        case subtitle
    }

    @EnvironmentObject private var cloudKitService: CloudKitService
    @Bindable var settings: Settings
    @Binding var referenceMonth: Date
    var presentation: Presentation = .standalone

    @State private var entries: [DayEntry] = []
    @State private var isLoadingData = false
    @State private var showMonthYearPicker = false

    private let localStore = LocalDayEntryStore.shared
    private let service = CalculationService()
    private static let accountStartDate = Date(timeIntervalSince1970: 0)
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
        Group {
            switch presentation {
            case .standalone:
                NavigationStack {
                    ScrollView {
                        accountContent
                            .padding(.horizontal, 16)
                            .padding(.vertical, 18)
                    }
                    .navigationTitle("Stundenkonto")
                    .toolbarTitleDisplayMode(.large)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Text("PayScope")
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
            case .embedded:
                accountContent
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .payScopeCloudDidReload)) { _ in
            Task {
                while isLoadingData { try? await Task.sleep(nanoseconds: 50_000_000) }
                await loadData()
            }
        }
        .task(id: referenceMonth) {
            await loadData()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .dayEntriesDidChange)
                .debounce(for: .seconds(1), scheduler: RunLoop.main)
        ) { _ in
            Task { await loadData(mode: .localOnly) }
        }
    }

    private var accountContent: some View {
        VStack(spacing: 18) {
            balanceCard
            monthCard
        }
    }

    private var monthRange: DateInterval {
        Calendar.current.dateInterval(of: .month, for: referenceMonth) ?? DateInterval(start: referenceMonth, end: referenceMonth)
    }

    private var accountLoadInterval: DateInterval {
        DateInterval(
            start: Self.accountStartDate,
            end: monthRange.end.addingTimeInterval(-1)
        )
    }

    /// Days after this do not count yet, neither as worked nor as target.
    private var balanceEnd: Date {
        PeriodMath.balanceEnd(for: monthRange)
    }

    private var isRunningMonth: Bool {
        Calendar.current.isDate(referenceMonth, equalTo: Date(), toGranularity: .month)
    }

    private var monthEntries: [DayEntry] {
        entries.filter { $0.date >= monthRange.start && $0.date < balanceEnd }
    }

    private var entriesBeforeMonth: [DayEntry] {
        entries.filter { $0.date < monthRange.start }
    }

    private var accountStart: Date? {
        entries
            .filter { $0.date < balanceEnd }
            .map { $0.date.startOfDayLocal() }
            .min()
    }

    /// The account opens with the first entry, so earlier days carry no target.
    private var monthTargetStart: Date {
        max(monthRange.start, accountStart ?? monthRange.start)
    }

    private var monthTotals: HoursAccountTotals {
        totals(for: monthEntries)
    }

    private var beforeMonthTotals: HoursAccountTotals {
        totals(for: entriesBeforeMonth)
    }

    private var monthTargetSeconds: Int? {
        targetSeconds(from: monthTargetStart, to: balanceEnd)
    }

    private var fullMonthTargetSeconds: Int? {
        targetSeconds(from: monthTargetStart, to: monthRange.end)
    }

    private var beforeMonthTargetSeconds: Int? {
        guard let accountStart, accountStart < monthRange.start else { return 0 }
        return targetSeconds(from: accountStart, to: monthRange.start)
    }

    private var monthBalanceSeconds: Int? {
        guard accountStart != nil else { return nil }
        return monthTargetSeconds.map { monthTotals.seconds - $0 }
    }

    private var beforeMonthBalanceSeconds: Int? {
        beforeMonthTargetSeconds.map { beforeMonthTotals.seconds - $0 }
    }

    /// Always the sum of the two rows shown below it.
    private var overallBalanceSeconds: Int? {
        guard let monthBalanceSeconds, let beforeMonthBalanceSeconds else { return nil }
        return beforeMonthBalanceSeconds + monthBalanceSeconds
    }

    private var monthTargetProgress: Double? {
        guard let target = fullMonthTargetSeconds, target > 0 else { return nil }
        return min(1, max(0, Double(monthTotals.seconds) / Double(target)))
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

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(balanceTitle)
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                    .foregroundStyle(.secondary)
                Text(balanceValue)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(overallBalanceSeconds.map(balanceColor) ?? .primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)
                    .payScopeNumericTransition(value: balanceValue)
                Text(balanceSubtitle)
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if let beforeMonthBalanceSeconds, let monthBalanceSeconds {
                Divider()
                VStack(spacing: 12) {
                    valueRow(title: "Übertrag", value: signedHoursString(seconds: beforeMonthBalanceSeconds))
                    valueRow(title: monthTitle, value: signedHoursString(seconds: monthBalanceSeconds))
                }
            }

            if totalErroredDaysCount > 0 {
                Label(
                    "\(totalErroredDaysCount) \(totalErroredDaysCount == 1 ? "Tag" : "Tage") nicht berechnet",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .payScopeCard(accent: settings.themeAccent.color)
    }

    private var monthCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(monthTitle)
                .font(.system(.headline, design: .rounded))

            VStack(spacing: 12) {
                valueRow(title: "Ist", value: PayScopeFormatters.hoursString(seconds: monthTotals.seconds))
                valueRow(
                    title: isRunningMonth ? "Soll bis heute" : "Soll",
                    value: monthTargetSeconds.map { PayScopeFormatters.hoursString(seconds: $0) } ?? "Nicht festgelegt"
                )
            }

            if let monthTargetProgress, let fullMonthTargetSeconds {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Monatsziel")
                        Spacer()
                        Text("\(Int((monthTargetProgress * 100).rounded())) % von \(PayScopeFormatters.hoursString(seconds: fullMonthTargetSeconds))")
                            .monospacedDigit()
                            .payScopeNumericTransition(value: Int((monthTargetProgress * 100).rounded()))
                    }
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(.secondary)

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(settings.themeAccent.color.opacity(0.13))
                            Capsule()
                                .fill(settings.themeAccent.color)
                                .frame(width: max(8, proxy.size.width * monthTargetProgress))
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .payScopeCard(accent: settings.themeAccent.color)
    }

    private var balanceTitle: String {
        guard let overallBalanceSeconds else { return "Ist-Stunden" }
        if overallBalanceSeconds > 0 { return "Überstunden" }
        if overallBalanceSeconds < 0 { return "Minusstunden" }
        return "Ausgeglichen"
    }

    private var balanceValue: String {
        overallBalanceSeconds.map(signedHoursString) ?? PayScopeFormatters.hoursString(seconds: monthTotals.seconds)
    }

    private var balanceSubtitle: String {
        guard let accountStart else { return "Noch keine Einträge bis zu diesem Monat" }
        guard overallBalanceSeconds != nil else { return "Kein Wochenziel gesetzt" }
        let start = PayScopeFormatters.day.string(from: accountStart)
        return isRunningMonth ? "Stand heute, seit \(start)" : "Stand Ende \(monthTitle), seit \(start)"
    }

    private var totalErroredDaysCount: Int {
        monthTotals.erroredDaysCount + beforeMonthTotals.erroredDaysCount
    }

    private func valueRow(title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .payScopeNumericTransition(value: value)
        }
        .font(.system(.subheadline, design: .rounded))
        .accessibilityElement(children: .combine)
    }

    private var hoursAccountLargeTitle: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Stundenkonto")
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.76)
                .layoutPriority(1)
            Spacer()
            VStack {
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
            return .system(.subheadline, design: .rounded).weight(.bold)
        case .subtitle:
            return .system(.caption, design: .rounded).weight(.semibold)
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

    private func totals(for source: [DayEntry]) -> HoursAccountTotals {
        let entriesByDate = service.makeEntriesByDateLookup(from: entries)
        return source.reduce(into: HoursAccountTotals()) { totals, entry in
            let result = service.dayComputation(for: entry, entriesByDate: entriesByDate, settings: settings)
            switch result {
            case let .ok(seconds, _), let .warning(seconds, _, _):
                totals.seconds += max(0, seconds)
            case .error:
                totals.erroredDaysCount += 1
            }
        }
    }

    private func targetSeconds(from start: Date, to end: Date) -> Int? {
        guard let weeklyTarget = settings.weeklyTargetSeconds, weeklyTarget > 0 else { return nil }
        let calendar = Calendar.current
        let startDay = start.startOfDayLocal(calendar: calendar)
        let endDay = end.startOfDayLocal(calendar: calendar)
        guard endDay > startDay else { return 0 }
        let days = max(0, calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0)
        return Int((Double(weeklyTarget) / 7.0 * Double(days)).rounded())
    }

    private func signedHoursString(seconds: Int) -> String {
        let sign: String
        if seconds > 0 {
            sign = "+"
        } else if seconds < 0 {
            sign = "-"
        } else {
            sign = ""
        }
        return "\(sign)\(PayScopeFormatters.hoursString(seconds: abs(seconds)))"
    }

    private func balanceColor(for seconds: Int) -> Color {
        if seconds > 0 { return .green }
        if seconds < 0 { return .red }
        return settings.themeAccent.color
    }

    @MainActor
    private func loadData(mode: DataLoadMode = .fullSync) async {
        guard !isLoadingData else { return }
        isLoadingData = true
        defer { isLoadingData = false }

        let localEntries = mode == .localOnly
            ? localStore.loadAll()
            : await localStore.loadAllInBackground()
        let localSnapshot = deduplicateEntriesByLocalDayKeepingNewest(localEntries)
            .filter { $0.date < monthRange.end }
        if mode == .localOnly || entries.isEmpty {
            applyEntriesIfChanged(localSnapshot)
        }
        guard mode == .fullSync else { return }

        let tombstonesByDay = Dictionary(
            localStore.loadDeletionTombstones().map { (dayKey($0.date), $0.lastModified) },
            uniquingKeysWith: { current, incoming in
                incoming > current ? incoming : current
            }
        )

        do {
            let cloudEntries = deduplicateEntriesByLocalDayKeepingNewest(
                try await cloudKitService.fetchDayEntries(in: accountLoadInterval)
            )
            let cloudEntriesWithoutLocallyDeleted = cloudEntries.filter { cloudEntry in
                guard let deletedAt = tombstonesByDay[dayKey(cloudEntry.date)] else { return true }
                return deletedAt < cloudEntry.updatedAt
            }
            .filter(\.isRealTrackedDay)
            let mergedEntries = deduplicateEntriesByLocalDayKeepingNewest(localSnapshot + cloudEntriesWithoutLocallyDeleted)
                .filter { $0.date < monthRange.end }

            applyEntriesIfChanged(mergedEntries)
            localStore.upsertManyInBackground(cloudEntriesWithoutLocallyDeleted)
        } catch {
            applyEntriesIfChanged(localSnapshot)
        }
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
            hasher.combine(value.type.rawValue)
            hasher.combine(value.manualWorkedSeconds ?? -1)
            hasher.combine(value.creditedOverrideSeconds ?? -1)
            hasher.combine(value.shiftStart?.timeIntervalSinceReferenceDate ?? -1)
            hasher.combine(value.shiftEnd?.timeIntervalSinceReferenceDate ?? -1)
            hasher.combine(value.breakSeconds ?? -1)
            hasher.combine(value.updatedAt.timeIntervalSinceReferenceDate)
        }
        return hasher.finalize()
    }

    private func deduplicateEntriesByLocalDayKeepingNewest(_ source: [DayEntry]) -> [DayEntry] {
        let byDay = Dictionary(
            source.map { (dayKey($0.date), $0) },
            uniquingKeysWith: { existing, candidate in
                preferredEntryForSameDay(existing: existing, candidate: candidate)
            }
        )
        return byDay.values.filter(\.isRealTrackedDay).sorted { $0.date < $1.date }
    }

    private func preferredEntryForSameDay(existing: DayEntry, candidate: DayEntry) -> DayEntry {
        if existing.isRealTrackedDay != candidate.isRealTrackedDay {
            return candidate.isRealTrackedDay ? candidate : existing
        }
        return candidate.updatedAt > existing.updatedAt ? candidate : existing
    }

    private func dayKey(_ date: Date) -> String {
        let day = date.startOfDayLocal()
        let year = Calendar.current.component(.year, from: day)
        let month = Calendar.current.component(.month, from: day)
        let dayOfMonth = Calendar.current.component(.day, from: day)
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }
}

private struct HoursAccountTotals {
    var seconds: Int = 0
    var erroredDaysCount: Int = 0
}

private enum WatchSnapshotBridgeKeys {
    static let payloadData = "payscope.watch.snapshot.data.v1"
    static let generatedAt = "payscope.watch.snapshot.generatedAt.v1"
    static let requestSnapshot = "requestSnapshot"
    static let userInitiated = "userInitiated"
    static let reloadComplications = "reloadComplications"
    static let reloadIOSWidgets = "reloadIOSWidgets"
}

private extension Notification.Name {
    static let watchSnapshotRefreshRequested = Notification.Name("PayScope.watchSnapshotRefreshRequested")
}

private final class WatchSnapshotRefreshRequest {
    let userInitiated: Bool
    private let completion: () -> Void
    private var hasFinished = false
    private let lock = NSLock()

    init(userInitiated: Bool, completion: @escaping () -> Void = {}) {
        self.userInitiated = userInitiated
        self.completion = completion
    }

    func finish() {
        lock.lock()
        guard !hasFinished else {
            lock.unlock()
            return
        }
        hasFinished = true
        lock.unlock()
        completion()
    }
}

private struct WatchSnapshotDayPayload: Codable {
    let date: Date
    let dayTypeRawValue: String
    let dayTypeLabel: String
    let iconName: String
    let categoryColorRawValue: String
    let workedSeconds: Int
    let payCents: Int
    let earnedSoFarSeconds: Int
    let earnedSoFarPayCents: Int
    let shiftStart: Date?
    let shiftEnd: Date?
    let breakSeconds: Int
    let tipAmountCents: Int
    let updatedAt: Date
}

private struct WatchSnapshotPayload: Codable {
    let generatedAt: Date
    let themeAccentRawValue: String
    let calendarSummaryDisplayModeRawValue: String
    let calendarHoursBreakModeRawValue: String
    let showTipsAmount: Bool
    let days: [WatchSnapshotDayPayload]
}

private final class WatchSnapshotBridge: NSObject, ObservableObject {
    private let contextQueue = DispatchQueue(label: "PayScope.WatchSnapshotBridge.ContextQueue")
    private let encoder = JSONEncoder()
    private let session: WCSession?

    private var latestContext: [String: Any] = [:]

    override init() {
        if WCSession.isSupported() {
            session = WCSession.default
        } else {
            session = nil
        }

        super.init()
        session?.delegate = self
        session?.activate()
    }

    func push(snapshot: WatchSnapshotPayload) {
        guard let session else { return }
        guard let encoded = try? encoder.encode(snapshot) else { return }

        let context: [String: Any] = [
            WatchSnapshotBridgeKeys.payloadData: encoded,
            WatchSnapshotBridgeKeys.generatedAt: snapshot.generatedAt.timeIntervalSince1970
        ]

        contextQueue.sync {
            latestContext = context
        }

        do {
            try session.updateApplicationContext(context)
        } catch {
            #if DEBUG
            print("Failed to push watch snapshot context: \(error)")
            #endif
        }

        notifyWatchComplicationsReload(from: session, context: context)
    }

    private func notifyWatchComplicationsReload(from session: WCSession, context: [String: Any]) {
        var payload = context
        payload[WatchSnapshotBridgeKeys.reloadComplications] = true

        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }

        guard session.isPaired, session.isWatchAppInstalled else { return }

        if session.remainingComplicationUserInfoTransfers > 0 {
            session.transferCurrentComplicationUserInfo(payload)
        } else {
            _ = session.transferUserInfo(payload)
        }
    }

    private func currentContextForReply(from session: WCSession) -> [String: Any]? {
        let cached = contextQueue.sync { latestContext }
        if !cached.isEmpty {
            return cached
        }

        let received = session.receivedApplicationContext
        if received[WatchSnapshotBridgeKeys.payloadData] != nil {
            return received
        }

        return nil
    }
}

#Preview("Root") {
    let container = try! ModelContainer(
        for: Settings.self,
            DayEntry.self,
            HolidayCalendarDay.self,
            NetWageMonthConfig.self,
            TimeSegment.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )

    let settings = Settings(
        hasCompletedOnboarding: true,
        payMode: .hourly,
        hourlyRateCents: 1450,
        weeklyTargetSeconds: 20 * 3600,
        holidayFixedSeconds: 8 * 3600,
        scheduledWorkdaysCount: 5,
        themeAccent: .teal,
        showCalendarWeekNumbers: true,
        showLiveActivity: false,
        shiftShortcut1: "540-1020",
        shiftShortcut2: "720-1080",
        shiftShortcut3: "1080-1440",
        shiftShortcutName1: "Früh",
        shiftShortcutName2: "Mitte",
        shiftShortcutName3: "Spät"
    )
    container.mainContext.insert(settings)

    return RootView()
        .environment(\.locale, Locale(identifier: "de_DE"))
        .environmentObject(CloudKitService.shared)
        .modelContainer(container)
}

extension WatchSnapshotBridge: WCSessionDelegate {
    func session(
        _: WCSession,
        activationDidCompleteWith _: WCSessionActivationState,
        error _: Error?
    ) {}

    func sessionDidBecomeInactive(_: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        if (message[WatchSnapshotBridgeKeys.reloadIOSWidgets] as? Bool) == true {
            DispatchQueue.main.async {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }

        guard (message[WatchSnapshotBridgeKeys.requestSnapshot] as? Bool) == true else {
            replyHandler([:])
            return
        }

        let request = WatchSnapshotRefreshRequest(
            userInitiated: (message[WatchSnapshotBridgeKeys.userInitiated] as? Bool) == true
        ) { [weak self] in
            replyHandler(self?.currentContextForReply(from: session) ?? [:])
        }
        requestFreshSnapshotFromRootView(request)
    }

    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if (userInfo[WatchSnapshotBridgeKeys.reloadIOSWidgets] as? Bool) == true {
            DispatchQueue.main.async {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }

        guard (userInfo[WatchSnapshotBridgeKeys.requestSnapshot] as? Bool) == true else { return }
        let request = WatchSnapshotRefreshRequest(
            userInitiated: (userInfo[WatchSnapshotBridgeKeys.userInitiated] as? Bool) == true
        )
        requestFreshSnapshotFromRootView(request)
    }

    private func requestFreshSnapshotFromRootView(_ request: WatchSnapshotRefreshRequest) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .watchSnapshotRefreshRequested, object: request)
        }
    }
}

/// Uses the native tab as the popover source so UIKit tracks its actual position.
private struct TodayTabPopoverBridge: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let settings: Settings
    let entries: [DayEntry]
    let icon: String
    let color: Color
    let progress: Double?

    func makeUIViewController(context: Context) -> Presenter {
        Presenter()
    }

    func updateUIViewController(_ controller: Presenter, context: Context) {
        controller.update = { [weak controller] in
            guard let controller else { return }
            controller.synchronize(self)
        }
        DispatchQueue.main.async { controller.update?() }
    }

    final class Presenter: UIViewController, UIPopoverPresentationControllerDelegate {
        var update: (() -> Void)?
        private var presentedFocus: UIViewController?
        private var onDismiss: (() -> Void)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            update?()
        }

        private func tabController(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let tabs = tabController(in: child) { return tabs }
            }
            return nil
        }

        func synchronize(_ configuration: TodayTabPopoverBridge) {
            guard let root = view.window?.rootViewController,
                  let tabs = tabController(in: root), let today = tabs.tabs.last else { return }
            let tint = UIColor(configuration.color).resolvedColor(with: tabs.traitCollection)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { context in
                if let progress = configuration.progress {
                    let circle = UIBezierPath(ovalIn: CGRect(x: 1.5, y: 1.5, width: 27, height: 27))
                    circle.lineWidth = 2
                    tint.withAlphaComponent(0.18).setStroke()
                    circle.stroke()
                    let arc = UIBezierPath(arcCenter: CGPoint(x: 15, y: 15), radius: 13.5,
                                           startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * progress,
                                           clockwise: true)
                    arc.lineWidth = 2
                    arc.lineCapStyle = .round
                    tint.setStroke()
                    arc.stroke()
                }
                let size: CGFloat = configuration.progress == nil ? 23 : 16
                let symbol = UIImage(systemName: configuration.icon,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold))?
                    .withTintColor(tint, renderingMode: .alwaysOriginal)
                if let symbol {
                    symbol.draw(at: CGPoint(x: (30 - symbol.size.width) / 2, y: (30 - symbol.size.height) / 2))
                }
            }.withRenderingMode(.alwaysOriginal)
            today.image = image
            onDismiss = { configuration.isPresented = false }
            guard configuration.isPresented else { return }
            guard presentedFocus == nil, tabs.presentedViewController == nil else { return }
            let content = TodayFocusView(settings: configuration.settings, entriesOverride: configuration.entries)
                .frame(width: 340)
                .payScopePopoverSurface(accent: configuration.color)
            let host = UIHostingController(rootView: content)
            host.modalPresentationStyle = .popover
            host.sizingOptions = .preferredContentSize
            host.preferredContentSize = host.sizeThatFits(in: CGSize(width: 340, height: 800))
            guard let popover = host.popoverPresentationController else { return }
            popover.sourceItem = today
            popover.permittedArrowDirections = [.up, .down]
            popover.delegate = self
            presentedFocus = host
            tabs.present(host, animated: true)
        }

        func adaptivePresentationStyle(for controller: UIPresentationController,
                                       traitCollection: UITraitCollection) -> UIModalPresentationStyle {
            .none
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            presentedFocus = nil
            onDismiss?()
        }
    }
}
