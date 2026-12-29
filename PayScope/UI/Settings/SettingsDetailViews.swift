import ActivityKit
import SwiftUI
import SwiftData
import WidgetKit

/// How the month is valued and whether tips are part of the calendar.
struct MonthValueSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var cloudKitService: CloudKitService
    @Binding var settings: Settings

    var body: some View {
        Form {
            Section {
                Picker("Anzeigen als", selection: valueMode) {
                    ForEach(CalendarSummaryDisplayMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Verdienst")
            } footer: {
                Text(valueFooter)
            }

            Section("Trinkgeld") {
                Toggle("Trinkgeld anzeigen", isOn: tips(amount: false))
                if settings.effectiveShowTipsButton {
                    Toggle("Monatsbetrag im Button", isOn: tips(amount: true))
                }
            }
        }
        .navigationTitle("Monatswert und Trinkgeld")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var valueFooter: String {
        switch settings.effectiveCalendarSummaryDisplayMode {
        case .net: "Schichtlohn plus Zuschläge, abzüglich Lohnsteuer und Rentenversicherung."
        case .gross: "Schichtlohn plus Zuschläge, vor Abzügen."
        case .shiftPay: "Nur der Lohn aus deinen Schichten."
        }
    }

    private var valueMode: Binding<CalendarSummaryDisplayMode> {
        Binding(
            get: { settings.effectiveCalendarSummaryDisplayMode },
            set: {
                settings.calendarSummaryDisplayMode = $0
                Task { try? await cloudKitService.saveSettings(settings) }
            }
        )
    }

    private func tips(amount: Bool) -> Binding<Bool> {
        Binding(
            get: { amount ? settings.effectiveShowTipsButtonAmount : settings.effectiveShowTipsButton },
            set: {
                cloudKitService.selectTipsPreference($0, amount: amount, settings: settings)
                try? modelContext.save()
                Task { try? await cloudKitService.saveSettings(settings) }
            }
        )
    }
}

/// Reminders, Live Activity and widgets on one page.
struct NotificationSettingsView: View {
    private enum LiveStart: String {
        case off
        case shift
        case upcoming
        /// Live Activity on, but without a server start: it begins when the app opens.
        case onOpen
    }

    @EnvironmentObject private var cloudKitService: CloudKitService
    @ObservedObject private var service = PayScopePushService.shared
    @Binding var settings: Settings
    @AppStorage("push.enabled") private var pushEnabled = false
    @AppStorage("push.reminders") private var reminders = false
    @AppStorage("push.minutes") private var minutes = 15
    @AppStorage("push.live") private var live = "off"

    var body: some View {
        Form {
            Section {
                Toggle("Vor Schichtbeginn erinnern", isOn: remindersBinding)
                    .disabled(!service.supported)
                if pushEnabled && reminders {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Vorlauf in Minuten")
                        Picker("Vorlauf in Minuten", selection: minutesBinding) {
                            ForEach([5, 15, 30, 60], id: \.self) { Text("\($0)").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            } header: {
                Text("Mitteilungen")
            } footer: {
                if !service.supported {
                    Text("Erinnerungen brauchen ein iPhone mit App Attest.")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Automatisch starten")
                    Picker("Automatisch starten", selection: liveBinding) {
                        Text("Aus").tag(LiveStart.off)
                        Text("Bei Beginn").tag(LiveStart.shift)
                        Text("15 min vorher").tag(LiveStart.upcoming)
                    }
                    .pickerStyle(.segmented)
                }
                if settings.effectiveShowLiveActivity {
                    Toggle("Pausenmodus", isOn: preference(\.liveActivityPauseModeEnabled) { $0.effectiveLiveActivityPauseModeEnabled })
                }
            } header: {
                Text("Live Activity")
            } footer: {
                Text(liveFooter)
            }

            Section("Widgets und Live Activity") {
                Toggle("Nächste Schicht anzeigen", isOn: nextShiftBinding)
                Toggle("Ganztagsstatus anzeigen", isOn: preference(\.widgetShowsAllDayStatus) { $0.effectiveWidgetShowsAllDayStatus })
            }
        }
        .navigationTitle("Mitteilungen und Live")
        .navigationBarTitleDisplayMode(.inline)
        .animation(PayScopeMotion.standard, value: reminders)
        .animation(PayScopeMotion.standard, value: settings.effectiveShowLiveActivity)
    }

    // MARK: Reminders

    private var remindersBinding: Binding<Bool> {
        Binding(
            get: { pushEnabled && reminders },
            set: { isOn in
                reminders = isOn
                service.savePreference("push.reminders")
                updatePushAvailability()
            }
        )
    }

    private var minutesBinding: Binding<Int> {
        Binding(
            get: { minutes },
            set: {
                minutes = $0
                service.savePreference("push.minutes")
            }
        )
    }

    /// Pushes are on as long as one of the two features needs them.
    private func updatePushAvailability() {
        let isNeeded = service.supported && (reminders || live != "off")
        guard isNeeded != pushEnabled else { return }
        pushEnabled = isNeeded
        service.savePreference("push.enabled")
        if isNeeded {
            Task { await service.requestPermission() }
        }
    }

    // MARK: Live Activity

    private var liveStart: LiveStart {
        guard settings.effectiveShowLiveActivity else { return .off }
        guard pushEnabled else { return .onOpen }
        return LiveStart(rawValue: live).flatMap { $0 == .off ? nil : $0 } ?? .onOpen
    }

    private var liveFooter: String {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return "Live Activities sind in den iOS-Einstellungen deaktiviert."
        }
        return liveStart == .onOpen ? "Startet zurzeit, wenn du PayScope öffnest." : ""
    }

    private var liveBinding: Binding<LiveStart> {
        Binding(
            get: { liveStart },
            set: { start in
                // Starting without the app open needs a push from the server.
                live = start == .onOpen ? "off" : start.rawValue
                service.savePreference("push.live")
                updatePushAvailability()
                cloudKitService.selectPreference(start != .off, for: \.showLiveActivity, settings: settings)
                save()
            }
        )
    }

    // MARK: Widgets

    private var nextShiftBinding: Binding<Bool> {
        Binding(
            get: { settings.effectiveWidgetShowsNextShift || settings.effectiveLiveActivityShowsUpcomingShift },
            set: {
                cloudKitService.selectPreference($0, for: \.widgetShowsNextShift, settings: settings)
                cloudKitService.selectPreference($0, for: \.liveActivityShowsUpcomingShift, settings: settings)
                save()
            }
        )
    }

    private func preference(
        _ keyPath: ReferenceWritableKeyPath<Settings, Bool?>,
        value: @escaping (Settings) -> Bool
    ) -> Binding<Bool> {
        Binding(
            get: { value(settings) },
            set: {
                cloudKitService.selectPreference($0, for: keyPath, settings: settings)
                save()
            }
        )
    }

    private func save() {
        Task { try? await cloudKitService.saveSettings(settings) }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Version, connection test and local reset.
struct InfoAndDataSettingsView: View {
    @ObservedObject private var service = PayScopePushService.shared
    @State private var isTesting = false
    @State private var testResult: Bool?
    let onReset: () -> Void

    private let info = AppInfoSnapshot.current

    var body: some View {
        Form {
            Section("App") {
                LabeledContent("Version", value: "\(info.version) (\(info.build))")
                LabeledContent("Entwickler") {
                    Link(info.developerName, destination: info.developerWebsiteURL)
                }
            }

            Section("Diagnose") {
                Button {
                    test()
                } label: {
                    HStack {
                        Text("Push-Server testen")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        } else if let testResult {
                            Label(testResult ? "erreichbar" : "nicht erreichbar", systemImage: testResult ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(testResult ? .green : .red)
                        }
                    }
                }
                .disabled(isTesting)
            }

            Section {
                Button("App zurücksetzen", role: .destructive, action: onReset)
            } header: {
                Text("Lokale Daten")
            } footer: {
                Text("Löscht nur Daten auf diesem Gerät. iCloud bleibt unverändert.")
            }
        }
        .navigationTitle("Info und Daten")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        isTesting = true
        testResult = nil
        Task {
            testResult = await service.testServerConnection()
            isTesting = false
        }
    }
}
