import AppKit
import CloudKit
import SwiftUI

private final class PayScopeFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let panelWidth: CGFloat = 328
    private let initialPanelHeight: CGFloat = 300
    private let panel = PayScopeFloatingPanel(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )

    private var statusItem: NSStatusItem?
    private var clockTimer: Timer?
    private var outsideClickMonitor: Any?
    private var latestSnapshot: CloudSnapshot?

    private static let nextShiftFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "dd.MM - HH:mm"
        return formatter
    }()

    private static let nextShiftTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        configurePanel()
        configureStatusItem()
        configureUpdates()
        DynamicLakeExportService.shared.start()
        reloadCachedSnapshot()
        PayScopeChangeSync.shared.installReload {
            do {
                let snapshot = try await CloudKitReadService.shared.fetchMenuBarSnapshot()
                await LocalCloudSnapshotStore.shared.save(snapshot: snapshot)
                NotificationCenter.default.post(name: .menuBarSnapshotDidReload, object: snapshot)
                return true
            } catch {
                NotificationCenter.default.post(name: .menuBarSnapshotReloadFailed, object: error)
                return false
            }
        }
        Task {
            do { try await PayScopeChangeSync.shared.ensureSubscriptions() }
            catch { NotificationCenter.default.post(name: .menuBarSnapshotReloadFailed, object: error) }
            await PayScopeChangeSync.shared.requestReload()
        }
        NSApplication.shared.registerForRemoteNotifications()
    }

    func applicationWillTerminate(_ notification: Notification) {
        clockTimer?.invalidate()
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.isVisible = true
        updateStatusItem()
        return false
    }

    private func hideMenuBarItem() {
        guard UserDefaults.standard.bool(forKey: "dynamicLakeSharingEnabled") else { return }
        panel.orderOut(nil)
        statusItem?.isVisible = false
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task {
            do {
                try await CloudKitReadService.shared.ensurePushSubscriptions()
            } catch {
                NotificationCenter.default.post(name: .menuBarSnapshotReloadFailed, object: error)
            }
        }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationCenter.default.post(name: .menuBarSnapshotReloadFailed, object: error)
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard PayScopeChangeSync.recognizes(userInfo) else { return }
        Task { await PayScopeChangeSync.shared.requestReload() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task {
            try? await PayScopeChangeSync.shared.ensureSubscriptions()
            await PayScopeChangeSync.shared.requestReload()
        }
    }

    private func configurePanel() {
        panel.setContentSize(NSSize(width: panelWidth, height: initialPanelHeight))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(
            rootView: ContentView(
                onPreferredHeightChange: { [weak self] height in
                    self?.resizePanel(to: height)
                },
                onHideMenuBarItem: { [weak self] in
                    self?.hideMenuBarItem()
                }
            )
                .environment(\.locale, Locale(identifier: "de_DE"))
        )
    }

    private func resizePanel(to preferredHeight: CGFloat) {
        let height = min(max(preferredHeight, 180), 420)
        guard abs(panel.frame.height - height) >= 0.5 else { return }

        let topEdge = panel.frame.maxY
        panel.setContentSize(NSSize(width: panelWidth, height: height))
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: topEdge - height))
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }

        button.target = self
        button.action = #selector(togglePanel(_:))
        button.sendAction(on: .leftMouseUp)
        button.imagePosition = .imageLeft
        button.alignment = .center
        button.toolTip = "PayScope"

        statusItem = item
        applyStatusItem(icon: "clock.badge.checkmark", text: nil)
    }

    private func configureUpdates() {
        let clockTimer = Timer(
            timeInterval: 1,
            repeats: true
        ) { [weak self] _ in
            self?.updateStatusItem()
        }
        RunLoop.main.add(clockTimer, forMode: .common)
        self.clockTimer = clockTimer

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSnapshotReload(_:)),
            name: .menuBarSnapshotDidReload,
            object: nil
        )

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.panel.orderOut(nil)
            }
        }
    }

    @objc
    private func togglePanel(_ sender: NSStatusBarButton) {
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }

        positionPanel(relativeTo: sender)
        panel.orderFrontRegardless()
    }

    private func positionPanel(relativeTo button: NSStatusBarButton) {
        guard let window = button.window else { return }

        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let anchor = window.convertToScreen(buttonRectInWindow)
        let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let margin: CGFloat = 8

        let panelSize = panel.frame.size
        let preferredX = anchor.midX - panelSize.width / 2
        let minimumX = visibleFrame.minX + margin
        let maximumX = visibleFrame.maxX - panelSize.width - margin
        let x = min(max(preferredX, minimumX), maximumX)
        let y = anchor.minY - panelSize.height - 6

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func reloadCachedSnapshot() {
        Task {
            let envelope = await LocalCloudSnapshotStore.shared.load()
            await MainActor.run {
                latestSnapshot = envelope?.snapshot
                updateStatusItem()
            }
        }
    }

    @objc
    private func handleSnapshotReload(_ notification: Notification) {
        if let snapshot = notification.object as? CloudSnapshot {
            latestSnapshot = snapshot
            updateStatusItem()
        } else {
            reloadCachedSnapshot()
        }
    }

    private func updateStatusItem() {
        let now = Date()
        let calendar = Calendar.current

        if let active = activeShift(at: now) {
            applyStatusItem(
                icon: active.type.icon,
                text: countdownText(until: active.shiftEnd ?? now, referenceDate: now)
            )
            return
        }

        if let specialDay = specialDay(on: now, calendar: calendar) {
            applyStatusItem(icon: specialDay.type.icon, text: specialDay.type.label)
            return
        }

        if let next = nextEntry(after: now, calendar: calendar) {
            let text: String
            if next.entry.type == .work {
                text = nextShiftText(next.date, referenceDate: now)
            } else {
                text = next.entry.type.label
            }
            applyStatusItem(
                icon: next.entry.type.icon,
                text: text
            )
            return
        }

        applyStatusItem(icon: "clock.badge.checkmark", text: nil)
    }

    private func activeShift(at referenceDate: Date) -> CloudSnapshot.DayEntryPayload? {
        latestSnapshot?.dayEntries
            .filter { entry in
                guard entry.type == .work else { return false }
                guard let start = entry.shiftStart, let end = entry.shiftEnd, end > start else { return false }
                return referenceDate >= start && referenceDate < end
            }
            .max { ($0.shiftStart ?? .distantPast) < ($1.shiftStart ?? .distantPast) }
    }

    private func specialDay(
        on referenceDate: Date,
        calendar: Calendar
    ) -> CloudSnapshot.DayEntryPayload? {
        latestSnapshot?.dayEntries.first { entry in
            guard entry.type == .vacation || entry.type == .holiday || entry.type == .sick else {
                return false
            }
            return calendar.isDate(entry.date, inSameDayAs: referenceDate)
        }
    }

    private func nextEntry(
        after referenceDate: Date,
        calendar: Calendar
    ) -> (entry: CloudSnapshot.DayEntryPayload, date: Date)? {
        latestSnapshot?.dayEntries.compactMap { entry -> (entry: CloudSnapshot.DayEntryPayload, date: Date)? in
            switch entry.type {
            case .work:
                guard let start = entry.shiftStart,
                      let end = entry.shiftEnd,
                      end > start,
                      start > referenceDate else {
                    return nil
                }
                return (entry, start)
            case .vacation, .holiday, .sick:
                let dayStart = calendar.startOfDay(for: entry.date)
                guard dayStart > referenceDate else { return nil }
                return (entry, dayStart)
            case .manual:
                return nil
            }
        }
        .min { $0.date < $1.date }
    }

    private func applyStatusItem(icon: String, text: String?) {
        guard let button = statusItem?.button else { return }

        let image = NSImage(systemSymbolName: icon, accessibilityDescription: "PayScope")
            ?? NSImage(systemSymbolName: "clock.badge.checkmark", accessibilityDescription: "PayScope")
        image?.isTemplate = true

        button.image = image
        button.title = text.map { " \($0)" } ?? ""
        button.font = .systemFont(ofSize: 10.5, weight: .medium)
        button.contentTintColor = nil
        button.sizeToFit()

        let width = ceil(button.intrinsicContentSize.width) + 6
        statusItem?.length = min(max(width, 28), 145)
    }

    private func countdownText(until end: Date, referenceDate: Date) -> String {
        let remaining = max(0, Int(end.timeIntervalSince(referenceDate)))
        let hours = remaining / 3_600
        let minutes = (remaining % 3_600) / 60
        let seconds = remaining % 60

        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func nextShiftText(_ start: Date, referenceDate: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(start, inSameDayAs: referenceDate) {
            return Self.nextShiftTimeFormatter.string(from: start)
        }

        let today = calendar.startOfDay(for: referenceDate)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(start, inSameDayAs: tomorrow) {
            let startTime = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
            let currentTime = calendar.component(.hour, from: referenceDate) * 60 + calendar.component(.minute, from: referenceDate)
            if startTime < currentTime {
                return Self.nextShiftTimeFormatter.string(from: start)
            }
            return "Morgen - \(Self.nextShiftTimeFormatter.string(from: start))"
        }
        return Self.nextShiftFormatter.string(from: start)
    }
}

@main
struct PayScope_for_MacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        SwiftUI.Settings {
            EmptyView()
        }
    }
}
