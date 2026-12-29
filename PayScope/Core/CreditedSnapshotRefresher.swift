import Foundation

/// Keeps automatically credited days (vacation/holiday/sick with the
/// 13-week rule) in step with their reference days.
///
/// A credited day stores its 13-week average as a snapshot. The average uses
/// the same weekday of the previous `vacationLookbackCount` weeks, so whenever
/// an earlier day is added, changed or deleted, every auto-managed credited day
/// on the following weeks of that weekday has to be recalculated. A refreshed
/// credited day can itself be a reference for later ones, so the recalculation
/// cascades forward in date order.
@MainActor
enum CreditedSnapshotRefresher {
    /// How many days of history a calculation needs so that every 13-week
    /// reference of a day (including one level of credited references that
    /// have no snapshot yet) is available.
    static func historyDays(for settings: Settings) -> Int {
        max(1, settings.vacationLookbackCount) * 7 * 2 + 7
    }

    /// Recalculates every auto-managed credited day after `changedDate` whose
    /// value depends on it and persists the changed snapshots.
    /// - Returns: The entries whose snapshot changed.
    @discardableResult
    static func refreshFollowingEntries(
        changedFrom changedDate: Date,
        settings: Settings,
        store: LocalDayEntryStore = .shared,
        cloudKitService: CloudKitService = .shared,
        service: CalculationService = CalculationService()
    ) -> [DayEntry] {
        let changedDay = changedDate.startOfDayLocal()
        let lookbackDays = max(1, settings.vacationLookbackCount) * 7
        let interval = DateInterval(
            start: changedDay.addingDays(-historyDays(for: settings)),
            end: changedDay.addingDays(367)
        )

        return recalculate(
            in: interval,
            after: changedDay,
            horizon: changedDay.addingDays(lookbackDays),
            settings: settings,
            store: store,
            cloudKitService: cloudKitService,
            service: service
        )
    }

    private static let repairSignatureKey = "payscope.creditedSnapshots.repairSignature"
    private static let repairVersion = 1
    /// Uploads of consecutive recalculations run one after another, so quick
    /// rule switches cannot leave an older value in iCloud.
    private static var uploadTask: Task<Void, Never>?

    /// One-time (and after relevant settings changes) full recalculation of
    /// all auto-managed credited snapshots. Repairs values that were saved
    /// while the 13-week history was not completely loaded.
    static func repairAllSnapshotsIfNeeded(
        settings: Settings,
        store: LocalDayEntryStore = .shared,
        cloudKitService: CloudKitService = .shared
    ) async {
        let storedSignature = UserDefaults.standard.string(forKey: repairSignatureKey)
        guard storedSignature != repairSignature(for: settings) else { return }

        let interval = DateInterval(
            start: Date(timeIntervalSince1970: 0),
            end: Date().addingDays(400)
        )
        var hasCompleteHistory = true
        do {
            // Make sure the local store holds the complete history first;
            // the store keeps last-write-wins and respects local tombstones.
            let cloudEntries = try await cloudKitService.fetchDayEntries(in: interval)
            store.upsertMany(cloudEntries.filter(\.isRealTrackedDay), notify: false)
        } catch {
            #if DEBUG
            print("Credited snapshot history fetch failed: \(error)")
            #endif
            // Offline: only trust the local history if a full load succeeded
            // before. The signature stays unset, so the next launch retries.
            guard storedSignature != nil else { return }
            hasCompleteHistory = false
        }

        recalculate(
            in: interval,
            after: .distantPast,
            horizon: .distantFuture,
            keepsValueWithoutResult: true,
            settings: settings,
            store: store,
            cloudKitService: cloudKitService,
            service: CalculationService()
        )
        if hasCompleteHistory {
            // Read the settings again: they may have changed during the fetch.
            UserDefaults.standard.set(repairSignature(for: settings), forKey: repairSignatureKey)
        }
    }

    private static func repairSignature(for settings: Settings) -> String {
        [
            "v\(repairVersion)",
            "\(settings.vacationLookbackCount)",
            settings.effectiveVacationCreditingMode.rawValue,
            settings.effectiveHolidayCreditingMode.rawValue,
            "\(settings.countMissingAsZero)",
            "\(settings.strictHistoryRequired)",
            "\(settings.effectiveCalculateBreaks)"
        ].joined(separator: "|")
    }

    @discardableResult
    private static func recalculate(
        in interval: DateInterval,
        after changedDay: Date,
        horizon initialHorizon: Date,
        keepsValueWithoutResult: Bool = false,
        settings: Settings,
        store: LocalDayEntryStore,
        cloudKitService: CloudKitService,
        service: CalculationService
    ) -> [DayEntry] {
        let lookbackDays = max(1, settings.vacationLookbackCount) * 7
        let entries = store.loadAll(in: interval).filter(\.isRealTrackedDay)
        let entriesByDate = service.makeEntriesByDateLookup(from: entries)

        let candidates = entriesByDate
            .filter { date, entry in
                date > changedDay && isAutoManagedCreditedEntry(entry, settings: settings)
            }
            .sorted { $0.key < $1.key }

        var horizon = initialHorizon
        var changedEntries: [DayEntry] = []

        for (date, day) in candidates {
            guard date <= horizon else { break }

            let result = service.creditedResult(for: day, entriesByDate: entriesByDate, settings: settings)
            // A full recalculation must not wipe older days whose reference
            // weeks are not available.
            if keepsValueWithoutResult, result.isError { continue }
            let seconds = max(0, result.valueSecondsOrZero)
            guard day.manualWorkedSeconds != seconds else { continue }

            // `entriesByDate` holds the same instance, so later candidates
            // already see this refreshed snapshot as their reference value.
            day.updatedAt = Date()
            day.manualWorkedSeconds = seconds
            day.shiftStart = nil
            day.shiftEnd = nil
            day.breakSeconds = 0
            changedEntries.append(day)
            horizon = max(horizon, date.addingDays(lookbackDays))
        }

        guard !changedEntries.isEmpty else { return [] }

        store.upsertMany(changedEntries)
        let previousUpload = uploadTask
        uploadTask = Task {
            await previousUpload?.value
            for day in changedEntries {
                do {
                    try await cloudKitService.saveDayEntry(day)
                    store.save(day)
                } catch {
                    #if DEBUG
                    print("CloudKit credited refresh failed, persisted locally as fallback: \(error)")
                    #endif
                }
            }
        }
        return changedEntries
    }

    static func isAutoManagedCreditedEntry(_ day: DayEntry, settings: Settings) -> Bool {
        guard day.creditedOverrideSeconds == nil else { return false }
        guard day.shiftStart == nil, day.shiftEnd == nil else { return false }
        switch day.type {
        case .vacation:
            return settings.effectiveVacationCreditingMode == .lookback13Weeks
        case .holiday:
            return settings.effectiveHolidayCreditingMode == .lookback13Weeks
        case .sick:
            return true
        case .work, .manual:
            return false
        }
    }
}
