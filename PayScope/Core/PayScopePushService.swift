import ActivityKit
import Combine
import Foundation
import DeviceCheck
import CryptoKit
import UIKit
import UserNotifications
import WidgetKit

@MainActor
final class PayScopePushService: ObservableObject {
    static let shared = PayScopePushService()
    @Published private(set) var status = "Noch nicht verbunden"
    // Only preferences travel between devices; tokens and App Attest keys stay local.
    private static let preferenceKeys = ["push.enabled", "push.reminders", "push.minutes", "push.live"]
    private let cloudPreferences = NSUbiquitousKeyValueStore.default
    private var preferenceObservers: [NSObjectProtocol] = []
    private var started = false
    private var observers: [String: Task<Void, Never>] = [:]
    private var pendingPlan: Data?
    private var sending = false
    private let defaults = UserDefaults.standard
    var enabled: Bool { defaults.bool(forKey: "push.enabled") }
    private var lastRequest: Task<Void, Error>?
    private var lastEnrollmentAttempt = Date.distantPast
    var supported: Bool { DCAppAttestService.shared.isSupported }
    var configured: Bool { defaults.bool(forKey: "push.attest.registered") }
    private let endpoint = URL(string: "https://payscope-push.ghh2mx24ps.workers.dev")!
    private var keyID: String? { defaults.string(forKey: "push.attest.key") }

    private func challenge(key: String) async throws -> String {
        var request = URLRequest(url: endpoint.appendingPathComponent("v2/challenge"))
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-App-Attest-Key")
        let data = try await perform(request)
        struct Challenge: Decodable { let challenge: String }
        return try JSONDecoder().decode(Challenge.self, from: data).challenge
    }
    private func enrollIfNeeded() async throws -> String {
        if configured, let keyID { return keyID }
        guard supported else { throw PushError.unsupported }
        guard Date().timeIntervalSince(lastEnrollmentAttempt) > 60 else { throw PushError.retryLater }
        lastEnrollmentAttempt = .now
        status = "Dieses iPhone wird sicher registriert …"
        let service = DCAppAttestService.shared
        let key = try await service.generateKey()
        let nonce = try await challenge(key: key)
        let evidence = try await service.attestKey(key, clientDataHash: Data(SHA256.hash(data: Data(nonce.utf8))))
        var request = URLRequest(url: endpoint.appendingPathComponent("v2/register"))
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-App-Attest-Key")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["challenge": nonce, "attestation": evidence.base64EncodedString()])
        _ = try await perform(request)
        defaults.set(key, forKey: "push.attest.key")
        defaults.set(true, forKey: "push.attest.registered")
        return key
    }
    private enum PushError: LocalizedError {
        case unsupported, retryLater, rejected
        var errorDescription: String? {
            switch self {
            case .unsupported: "Automatische Pushs benötigen ein iPhone mit App Attest. Im Simulator sind sie nicht verfügbar."
            case .retryLater: "Registrierung noch nicht möglich. Bitte in einer Minute erneut versuchen."
            case .rejected: "Die Geräteprüfung wurde abgelehnt. Bitte die aktuelle PayScope-Version verwenden."
            }
        }
    }
    private func perform(_ input: URLRequest) async throws -> Data {
        var request = input
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 401 { throw PushError.rejected }
        guard (200..<300).contains(response.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }
    func start() {
        guard !started else { return }; started = true
        startPreferenceSync()
        UIApplication.shared.registerForRemoteNotifications()
        observers["starts"] = Task {
            for await token in Activity<PayScope_WidgetsAttributes>.pushToStartTokenUpdates {
                defaults.set(token.hex, forKey: "push.startToken")
                changed()
            }
        }
        for activity in Activity<PayScope_WidgetsAttributes>.activities { observe(activity) }
        observers["activities"] = Task {
            for await activity in Activity<PayScope_WidgetsAttributes>.activityUpdates { observe(activity) }
        }
    }
    private func startPreferenceSync() {
        preferenceObservers.append(NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloudPreferences, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.fetchPreferences() }
        })
        preferenceObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.fetchPreferences() }
        })
        fetchPreferences()
        // Migrate explicitly stored preferences, never upload UI defaults on a fresh install.
        for key in Self.preferenceKeys where cloudPreferences.object(forKey: key) == nil {
            if let value = defaults.object(forKey: key) {
                cloudPreferences.set(value, forKey: key)
            }
        }
        cloudPreferences.synchronize()
    }

    func fetchPreferences() {
        cloudPreferences.synchronize()
        var didChange = false
        for key in Self.preferenceKeys {
            guard let value = cloudPreferences.object(forKey: key) as? NSObject else { continue }
            if let local = defaults.object(forKey: key) as? NSObject, local.isEqual(value) { continue }
            defaults.set(value, forKey: key)
            didChange = true
        }
        if didChange { changed() }
    }

    func savePreference(_ key: String) {
        guard Self.preferenceKeys.contains(key), let value = defaults.object(forKey: key) else { return }
        cloudPreferences.set(value, forKey: key)
        cloudPreferences.synchronize()
        changed()
    }

    private func observe(_ activity: Activity<PayScope_WidgetsAttributes>) {
        guard observers[activity.id] == nil else { return }
        if let token = activity.pushToken, configured {
            Task {
                let id = String(Int(activity.attributes.timelineStart.timeIntervalSince1970))
                try? await send(path: "v1/activity", data: JSONSerialization.data(withJSONObject: ["id": id, "token": token.hex]))
            }
        }
        observers[activity.id] = Task {
            for await token in activity.pushTokenUpdates {
                guard configured else { continue }
                let id = String(Int(activity.attributes.timelineStart.timeIntervalSince1970))
                do { try await send(path: "v1/activity", data: JSONSerialization.data(withJSONObject: ["id": id, "token": token.hex])) }
                catch { status = "Live Activity konnte noch nicht verbunden werden" }
            }
        }
    }
    func register(token: Data) {
        defaults.set(token.hex, forKey: "push.token"); changed()
    }
    func requestPermission() async {
        do {
            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            status = allowed ? "Mitteilungen erlaubt" : "Mitteilungen in iOS deaktiviert"
            UIApplication.shared.registerForRemoteNotifications()
        } catch { status = "Mitteilungsberechtigung konnte nicht abgefragt werden" }
    }
    /// Explicit diagnostic only; never called by startup or synchronization.
    func testServerConnection() async -> Bool {
        do {
            var request = URLRequest(url: endpoint.appendingPathComponent("health"))
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let data = try await perform(request)
            struct Health: Decodable {
                let service: String
                let version: Int
            }
            let health = try JSONDecoder().decode(Health.self, from: data)
            return health.service == "payscope-push" && health.version == 2
        } catch {
            return false
        }
    }

    func changed() { NotificationCenter.default.post(name: .payScopePushChanged, object: nil) }
    func synchronize(shifts: [[String: Any]], allowsLiveActivity: Bool) async {
        guard enabled || configured else { return }
        guard supported else { status = PushError.unsupported.localizedDescription; return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        var plan: [String: Any] = ["revision": Date().timeIntervalSince1970 * 1000,
            "environment": environment, "foregroundUntil": UIApplication.shared.applicationState == .active ? Date().timeIntervalSince1970 + 30 : 0, "reminderMinutes": defaults.object(forKey: "push.minutes") as? Int ?? 15,
            "reminders": enabled && defaults.bool(forKey: "push.reminders"),
            "live": enabled && allowsLiveActivity ? (defaults.string(forKey: "push.live") ?? "off") : "off",
            "shifts": enabled ? shifts : []]
        if let token = defaults.string(forKey: "push.token") { plan["token"] = token }
        if let token = defaults.string(forKey: "push.startToken") { plan["startToken"] = token }
        // The extension stores its token as soon as a widget is placed; ask WidgetKit otherwise.
        let currentWidgetToken = await WidgetCenter.shared.currentPushInfo?.token.hex
        if let token = currentWidgetToken ?? PayScopeWidgetStore.pushToken { plan["widgetToken"] = token }
        let activities = Activity<PayScope_WidgetsAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        plan["activeIDs"] = activities.map { String(Int($0.attributes.timelineStart.timeIntervalSince1970)) }
        plan["activityTokens"] = Dictionary(activities.compactMap { activity -> (String, String)? in
            guard let token = activity.pushToken else { return nil }
            return (String(Int(activity.attributes.timelineStart.timeIntervalSince1970)), token.hex)
        }, uniquingKeysWith: { _, latest in latest })
        pendingPlan = try? JSONSerialization.data(withJSONObject: plan)
        guard !sending else { return }; sending = true
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Schichtplan übertragen", expirationHandler: nil)
        defer {
            sending = false
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        }
        while let data = pendingPlan {
            pendingPlan = nil
            do {
                try await send(path: "v1/plan", data: data)
                defaults.set(Date().timeIntervalSince1970, forKey: "push.lastSync")
                status = enabled ? "Schichtplan übertragen" : "Automatische Pushs deaktiviert"
            } catch { status = error.localizedDescription }
        }
    }
    private func send(path: String, data: Data) async throws {
        // Serialize registration and assertion counters across plan and ActivityKit token updates.
        let previous = lastRequest
        let requestTask = Task { @MainActor in
            _ = try? await previous?.value
            let key = try await enrollIfNeeded()
            let nonce = try await challenge(key: key)
            let message = Data(("PUT\n/" + path + "\n" + nonce + "\n").utf8) + data
            let evidence = try await DCAppAttestService.shared.generateAssertion(key, clientDataHash: Data(SHA256.hash(data: message)))
            var request = URLRequest(url: endpoint.appendingPathComponent(path))
            request.httpMethod = "PUT"
            request.httpBody = data
            request.setValue(key, forHTTPHeaderField: "X-App-Attest-Key")
            request.setValue(nonce, forHTTPHeaderField: "X-App-Attest-Challenge")
            request.setValue(evidence.base64EncodedString(), forHTTPHeaderField: "X-App-Attest-Assertion")
            _ = try await perform(request)
        }
        lastRequest = requestTask
        try await requestTask.value
    }

}

final class PayScopePushAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Task { @MainActor in PayScopePushService.shared.start() }
        Task { try? await PayScopeChangeSync.shared.ensureSubscriptions() }
        return true
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard PayScopeChangeSync.recognizes(userInfo) else { completionHandler(.noData); return }
        Task { @MainActor in
            await CloudKitService.shared.applyRemoteDeletion(userInfo)
            let success = PayScopeChangeSync.shared.hasReloadConsumer
                ? await PayScopeChangeSync.shared.requestReload()
                : await PayScopeIntentActionService.refreshWidgetsFromCloud()
            completionHandler(success ? .newData : .failed)
        }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("PayScope APNs registration failed: %@", error.localizedDescription)
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            PayScopePushService.shared.register(token: deviceToken)
            try? await PayScopeChangeSync.shared.ensureSubscriptions()
        }
    }
}
extension Notification.Name { static let payScopePushChanged = Notification.Name("PayScope.PushChanged") }
private extension Data { var hex: String { map { String(format: "%02x", $0) }.joined() } }
