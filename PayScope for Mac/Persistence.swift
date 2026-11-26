import Foundation
import CloudKit
import AppKit

struct LocalCloudSnapshotEnvelope: Codable {
    let snapshot: CloudSnapshot
    let savedAt: Date
}

actor LocalCloudSnapshotStore {
    static let shared = LocalCloudSnapshotStore()

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let fileURL: URL

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    init() {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        directoryURL = base.appendingPathComponent("PayScopeForMac", isDirectory: true)
        fileURL = directoryURL.appendingPathComponent("cloud_snapshot.json")
    }

    func load() -> LocalCloudSnapshotEnvelope? {
        ensureDirectoryExists()
        guard let data = try? Data(contentsOf: fileURL) else {
            print("PayScopeMac SnapshotStore: no cache at \(fileURL.path)")
            return nil
        }
        do {
            let envelope = try decoder.decode(LocalCloudSnapshotEnvelope.self, from: data)
            print("PayScopeMac SnapshotStore: loaded \(data.count) bytes from \(fileURL.path)")
            return envelope
        } catch {
            print("PayScopeMac SnapshotStore: decode failed at \(fileURL.path) error=\(error)")
            return nil
        }
    }

    func save(snapshot: CloudSnapshot) {
        ensureDirectoryExists()
        let envelope = LocalCloudSnapshotEnvelope(
            snapshot: snapshot,
            savedAt: Date()
        )
        guard let data = try? encoder.encode(envelope) else {
            print("PayScopeMac SnapshotStore: encode failed")
            return
        }
        do {
            try data.write(to: fileURL, options: [.atomic])
            print("PayScopeMac SnapshotStore: saved \(data.count) bytes to \(fileURL.path)")
        } catch {
            print("PayScopeMac SnapshotStore: save failed at \(fileURL.path) error=\(error)")
        }
    }

    private func ensureDirectoryExists() {
        guard !fileManager.fileExists(atPath: directoryURL.path) else { return }
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            print("PayScopeMac SnapshotStore: created directory \(directoryURL.path)")
        } catch {
            print("PayScopeMac SnapshotStore: create directory failed \(directoryURL.path) error=\(error)")
        }
    }
}


/// Owns the explicitly enabled, minimal handoff to the DynamicLake process.
/// Kept independent of the menu-bar cache, which may contain only one search window.
@MainActor
final class DynamicLakeExportService {
    static let shared = DynamicLakeExportService()
    static let enabledKey = "dynamicLakeSharingEnabled"
    private let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/PayScope/DynamicLake", isDirectory: true)
    private var fileURL: URL { directory.appendingPathComponent("shifts-v1.json") }
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var wakeObserver: NSObjectProtocol?
    private var running = false
    private var pending = false
    private var revision = 0
    private var lastAccount: String?
    private var previous: Envelope?

    struct ExportShift: Codable {
        let id: String
        let start: Date
        let end: Date
        let updatedAt: Date?
    }
    struct Envelope: Codable {
        let schemaVersion: Int
        let generation: String
        let generatedAt: Date
        let lastSuccessfulSyncAt: Date?
        let syncState: String
        let coverageStart: Date
        let coverageEnd: Date
        let shifts: [ExportShift]
    }

    func start() {
        guard timer == nil else { return }
        // Never revive a previous account's export before verifying this session.
        invalidate(state: enabled ? "signedOut" : "disabled")
        for name in [Notification.Name.menuBarSnapshotReloadRequested, .menuBarSnapshotDidReload] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in self.refresh() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in
                self.revision += 1
                self.lastAccount = nil
                self.invalidate(state: "signedOut")
                self.refresh()
            }
        })
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in Task { @MainActor in self.refresh() } }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in self.refresh() }
        }
        refresh()
    }

    var enabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func setEnabled(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        revision += 1
        invalidate(state: value ? "signedOut" : "disabled")
        if value { refresh() }
    }

    private func invalidate(state: String) {
        previous = nil
        write(Envelope(schemaVersion: 1, generation: UUID().uuidString, generatedAt: Date(),
                       lastSuccessfulSyncAt: nil, syncState: state,
                       coverageStart: Date(), coverageEnd: Date().addingTimeInterval(1), shifts: []))
    }

    func refresh() {
        guard enabled else { return }
        guard !running else { pending = true; return }
        running = true
        let expectedRevision = revision
        Task {
            defer {
                running = false
                if pending { pending = false; refresh() }
            }
            do {
                let result = try await CloudKitReadService.shared.fetchDynamicLakeSchedule()
                guard enabled, revision == expectedRevision else { return }
                if let lastAccount, lastAccount != result.account { previous = nil }
                lastAccount = result.account
                let now = Date()
                let shifts = result.entries.compactMap { entry -> ExportShift? in
                    guard let start = entry.shiftStart, let end = entry.shiftEnd,
                          end > start, end > now else { return nil }
                    // PayScope's owning model has one record per day. Its stored day
                    // is stable when times change; do not derive identity from start.
                    return ExportShift(id: "day-\(Int(entry.date.timeIntervalSince1970))",
                                       start: start, end: end, updatedAt: entry.updatedAt)
                }.sorted { $0.start < $1.start }
                let value = Envelope(schemaVersion: 1, generation: UUID().uuidString, generatedAt: now,
                                     lastSuccessfulSyncAt: now, syncState: "ready", coverageStart: now,
                                     coverageEnd: result.end, shifts: shifts)
                previous = value
                write(value)
            } catch {
                guard enabled, revision == expectedRevision else { return }
                let accountError = error as? CloudKitReadServiceError
                let ckError = error as? CKError
                if accountError == .noAccount || accountError == .accountRestricted ||
                    accountError == .accountUnavailable || ckError?.code == .notAuthenticated {
                    lastAccount = nil
                    invalidate(state: "signedOut")
                } else if let previous {
                    write(Envelope(schemaVersion: 1, generation: UUID().uuidString, generatedAt: Date(),
                                   lastSuccessfulSyncAt: previous.lastSuccessfulSyncAt, syncState: "offline",
                                   coverageStart: previous.coverageStart, coverageEnd: previous.coverageEnd,
                                   shifts: previous.shifts))
                } else {
                    invalidate(state: "error")
                }
            }
        }
    }

    private func write(_ value: Envelope) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(value)
            // Sandbox home is the app container, not the login user's home.
            // Explicit opt-in exports only shift times, readable by this macOS user.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            NSLog("PayScope DynamicLake: Export fehlgeschlagen: %@", error.localizedDescription)
        }
    }
}
