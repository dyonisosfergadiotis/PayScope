import Combine
import Foundation

@MainActor
final class TVWeeklyScheduleViewModel: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded(TVWeekSchedule, notice: String?)
        case failed(String)
    }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var selectedWeekStart: Date

    private let calendar: Calendar
    private let cloudStore: TVShiftScheduleStore
    private let localStore: TVShiftScheduleStore
    private let cacheStore: TVWeekScheduleCacheStore
    private let allowsLocalFallback: Bool
    private let cacheFreshnessInterval: TimeInterval = 10 * 60

    convenience init(referenceDate: Date = Date()) {
        self.init(
            calendar: .current,
            cloudStore: TVCloudKitShiftStore.shared,
            localStore: TVLocalShiftStore(),
            cacheStore: TVWeekScheduleCacheStore(),
            allowsLocalFallback: Self.defaultAllowsLocalFallback,
            referenceDate: referenceDate
        )
    }

    init(
        calendar: Calendar,
        cloudStore: TVShiftScheduleStore,
        localStore: TVShiftScheduleStore,
        cacheStore: TVWeekScheduleCacheStore,
        allowsLocalFallback: Bool,
        referenceDate: Date = Date()
    ) {
        self.calendar = calendar
        self.cloudStore = cloudStore
        self.localStore = localStore
        self.cacheStore = cacheStore
        self.allowsLocalFallback = allowsLocalFallback
        selectedWeekStart = Self.startOfWeek(containing: referenceDate, calendar: calendar)
    }

    private var loadGeneration = 0

    @discardableResult
    func reload(force: Bool = false) async -> Bool {
        loadGeneration += 1
        let generation = loadGeneration
        let weekStart = selectedWeekStart
        let cachedSchedule = cacheStore.cachedWeek(startingAt: selectedWeekStart, calendar: calendar)
        if let cachedSchedule {
            if !force, cacheStore.isFresh(cachedSchedule, maxAge: cacheFreshnessInterval) {
                state = .loaded(cachedSchedule, notice: nil)
                return true
            }
            state = .loaded(cachedSchedule, notice: "Cache angezeigt. Aktualisierung läuft im Hintergrund.")
        } else {
            state = .loading
        }

        do {
            let schedule = try await cloudStore.fetchWeek(startingAt: weekStart, calendar: calendar)
            guard generation == loadGeneration else { return false }
            cacheStore.save(schedule, calendar: calendar)
            state = .loaded(schedule, notice: nil)
            return true
        } catch let cloudError {
            guard generation == loadGeneration else { return false }
            if let cachedSchedule {
                state = .loaded(
                    cachedSchedule,
                    notice: "Cache angezeigt, iCloud gerade nicht aktualisiert: \(cloudError.localizedDescription)"
                )
                return false
            }

            guard allowsLocalFallback else {
                state = .failed(cloudError.localizedDescription)
                return false
            }

            do {
                let schedule = try await localStore.fetchWeek(startingAt: weekStart, calendar: calendar)
                guard generation == loadGeneration else { return false }
                cacheStore.save(schedule, calendar: calendar)
                state = .loaded(schedule, notice: "Lokale Demo-Schichten, weil iCloud nicht verfügbar ist: \(cloudError.localizedDescription)")
            } catch {
                guard generation == loadGeneration else { return false }
                state = .failed(error.localizedDescription)
            }
        }
        return false
    }

    func moveWeek(by value: Int) {
        selectedWeekStart = calendar.date(byAdding: .day, value: value * 7, to: selectedWeekStart) ?? selectedWeekStart
        Task {
            await reload()
        }
    }

    func jumpToCurrentWeek() {
        selectedWeekStart = Self.startOfWeek(containing: Date(), calendar: calendar)
        Task {
            await reload()
        }
    }

    static func startOfWeek(containing date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static var defaultAllowsLocalFallback: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
}
