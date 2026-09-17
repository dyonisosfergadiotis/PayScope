import AppKit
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
    private var cloudRefreshTimer: Timer?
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
        reloadCachedSnapshot()
    }

    func applicationWillTerminate(_ notification: Notification) {
        clockTimer?.invalidate()
        cloudRefreshTimer?.invalidate()
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        NotificationCenter.default.removeObserver(self)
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
            rootView: ContentView { [weak self] height in
                self?.resizePanel(to: height)
            }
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

        let cloudRefreshTimer = Timer(
            timeInterval: 15,
            repeats: true
        ) { _ in
            NotificationCenter.default.post(
                name: .menuBarSnapshotReloadRequested,
                object: nil
            )
        }
        RunLoop.main.add(cloudRefreshTimer, forMode: .common)
        self.cloudRefreshTimer = cloudRefreshTimer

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
        NotificationCenter.default.post(
            name: .menuBarSnapshotReloadRequested,
            object: nil
        )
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

        if let active = activeShift(at: now) {
            applyStatusItem(
                icon: active.type.icon,
                text: countdownText(until: active.shiftEnd ?? now, referenceDate: now)
            )
            return
        }

        if let next = nextShift(after: now), let start = next.shiftStart {
            applyStatusItem(
                icon: next.type.icon,
                text: nextShiftText(start, referenceDate: now)
            )
            return
        }

        applyStatusItem(icon: "clock.badge.checkmark", text: nil)
    }

    private func activeShift(at referenceDate: Date) -> CloudSnapshot.DayEntryPayload? {
        latestSnapshot?.dayEntries
            .filter { entry in
                guard entry.type == .work || entry.type == .manual else { return false }
                guard let start = entry.shiftStart, let end = entry.shiftEnd, end > start else { return false }
                return referenceDate >= start && referenceDate < end
            }
            .max { ($0.shiftStart ?? .distantPast) < ($1.shiftStart ?? .distantPast) }
    }

    private func nextShift(after referenceDate: Date) -> CloudSnapshot.DayEntryPayload? {
        latestSnapshot?.dayEntries
            .filter { entry in
                guard entry.type == .work || entry.type == .manual else { return false }
                guard let start = entry.shiftStart, let end = entry.shiftEnd, end > start else { return false }
                return start > referenceDate
            }
            .min { ($0.shiftStart ?? .distantFuture) < ($1.shiftStart ?? .distantFuture) }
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
        let today = calendar.startOfDay(for: referenceDate)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           calendar.isDate(start, inSameDayAs: tomorrow) {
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
