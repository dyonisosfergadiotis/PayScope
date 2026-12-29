import CloudKit
import Foundation
import Combine
import os

/// CloudKit broadcasts committed writes (including writes from widgets/intents) to
/// subscribers in the same iCloud account. Never broadcast in response to a read.
@MainActor
final class PayScopeChangeSync: ObservableObject {
    static let shared = PayScopeChangeSync()
    static let containerIdentifier = "iCloud.DyonisosFergadiotis.PayScope"
    private let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
    private let logger = Logger(subsystem: "PayScope", category: "ChangeSync")
    private var registration: Task<Void, Error>?
    private var reload: (@MainActor () async -> Bool)?
    /// False while the app runs without UI, e.g. launched by a push.
    var hasReloadConsumer: Bool { reload != nil }
    private var refreshTask: Task<Bool, Never>?
    private var pending = false
    @Published private(set) var subscriptionError: String?
    private var retryTask: Task<Void, Never>?
    private var reconciliationTimer: Timer?

    func installReload(_ action: @escaping @MainActor () async -> Bool) {
        reload = action
        // Silent pushes can be coalesced or dropped. Reconcile while the app runs;
        // mobile operating systems suspend this timer in the background.
        if reconciliationTimer == nil {
            reconciliationTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
                Task { @MainActor in
                    try? await self.ensureSubscriptions()
                    await self.requestReload()
                }
            }
        }
        Task { await requestReload() }
    }

    private static var platform: String {
        #if os(macOS)
        return "macOS"
        #elseif os(watchOS)
        return "watchOS"
        #elseif os(tvOS)
        return "tvOS"
        #else
        return "iOS"
        #endif
    }

    /// The apps share a bundle ID, so include the platform as well. Always save
    /// subscriptions from this client; finding another client's subscription is
    /// not a substitute for registering this app's notification configuration.
    /// Continue after an unavailable legacy record type so it cannot disable the rest.
    func ensureSubscriptions() async throws {
        if let registration { return try await registration.value }
        let task = Task { @MainActor in
            var firstError: Error?
            for type in ["DayEntry", "Settings", "TimeSegment", "TipEntry", "NetWageMonthConfig", "HolidayCalendarDay", "timesegment"] {
                do {
                    let id = "payscope-change-v3-\(Self.platform)-\(Bundle.main.bundleIdentifier ?? "app")-\(type)"
                    let subscription: CKQuerySubscription
                    subscription = CKQuerySubscription(
                        recordType: type, predicate: NSPredicate(value: true), subscriptionID: id,
                        options: [.firesOnRecordCreation, .firesOnRecordUpdate, .firesOnRecordDeletion]
                    )
                    let info = CKSubscription.NotificationInfo()
                    info.shouldSendContentAvailable = true
                    subscription.notificationInfo = info
                    // Saving also repairs existing notification settings; a lookup alone does not.
                    _ = try await database.save(subscription)
                } catch {
                    logger.error("Subscription \(type, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    if type != "timesegment", firstError == nil { firstError = error }
                }
            }
            if let firstError { throw firstError }
        }
        registration = task
        defer { registration = nil }
        do {
            try await task.value
            subscriptionError = nil
            retryTask?.cancel()
            retryTask = nil
        } catch {
            subscriptionError = error.localizedDescription
            // Startup can race iCloud/APNs availability. Do not silently abandon sync.
            if retryTask == nil {
                retryTask = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    self.retryTask = nil
                    try? await self.ensureSubscriptions()
                }
            }
            throw error
        }
    }

    static func recognizes(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
              notification.containerIdentifier == containerIdentifier,
              let id = notification.subscriptionID else { return false }
        return id.hasPrefix("payscope-change-v3-") || id.hasPrefix("payscope-change-v2-") || id.hasPrefix("payscope-mac-sync-v1-")
    }

    /// Keep an early push until a consumer is installed. A push during a fetch
    /// requests another pass; all background completions wait for the actual work.
    @discardableResult
    func requestReload() async -> Bool {
        pending = true
        if let refreshTask { return await refreshTask.value }
        guard reload != nil else { return false }
        let task = Task { @MainActor in
            var succeeded = true
            repeat {
                pending = false
                if let reload { succeeded = await reload() && succeeded }
            } while pending
            return succeeded
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }
}

extension Notification.Name {
    static let payScopeCloudDidReload = Notification.Name("PayScope.CloudDidReload")
}
