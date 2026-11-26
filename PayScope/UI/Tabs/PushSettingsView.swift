import SwiftUI
import UserNotifications

/// Sections embedded in the main settings form.
struct PushSettingsView: View {
    @ObservedObject private var service = PayScopePushService.shared
    @AppStorage("push.enabled") private var enabled = false
    @AppStorage("push.reminders") private var reminders = false
    @AppStorage("push.minutes") private var minutes = 15
    @AppStorage("push.live") private var live = "off"
    @State private var isTesting = false
    @State private var testApproved: Bool?

    var body: some View {
        Group {
            Section {
                Toggle("Automatische Pushs", isOn: synced($enabled, key: "push.enabled"))
                    .disabled(!service.supported)
                Toggle("Schichterinnerungen", isOn: synced($reminders, key: "push.reminders"))
                    .disabled(!enabled)
                if reminders {
                    Picker("Vorlauf", selection: synced($minutes, key: "push.minutes")) {
                        ForEach([5, 15, 30, 60], id: \.self) { Text("\($0) Minuten").tag($0) }
                    }
                    .disabled(!enabled)
                }
                Button("Mitteilungen erlauben") {
                    Task { await service.requestPermission() }
                }
            } header: {
                Text("Mitteilungen")
            } footer: {
                Text("Erinnerungen werden vor Schichtbeginn zugestellt. Die Freigabe verwaltest du in den iOS-Einstellungen.")
            }

            Section {
                Picker("Live Activity starten", selection: synced($live, key: "push.live")) {
                    Text("Aus").tag("off")
                    Text("Bei Schichtbeginn").tag("shift")
                    Text("15 Minuten vorher").tag("upcoming")
                }
                .disabled(!enabled)
                HStack {
                    Button("Server testen") {
                        guard !isTesting else { return }
                        isTesting = true
                        testApproved = nil
                        Task {
                            testApproved = await service.testServerConnection()
                            isTesting = false
                        }
                    }
                    .disabled(isTesting)
                    Spacer()
                    if isTesting {
                        ProgressView()
                            .accessibilityLabel("Server wird geprüft")
                    } else if let testApproved {
                        Text(testApproved ? "approved" : "error")
                            .foregroundStyle(testApproved ? Color.green : Color.red)
                            .accessibilityLabel("Servertest: \(testApproved ? "approved" : "error")")
                    }
                }
                .accessibilityElement(children: .contain)
            } header: {
                Text("Automatisierung")
            } footer: {
                Text("Der Test prüft die Erreichbarkeit des Push-Servers, nicht die Zustellung. Er startet nur auf Knopfdruck. Automatische Live Activities benötigen aktivierte Pushs und die Freigabe in iOS.")
            }
        }
        .onChange(of: enabled) { _, _ in service.changed() }
        .onChange(of: reminders) { _, _ in service.changed() }
        .onChange(of: minutes) { _, _ in service.changed() }
        .onChange(of: live) { _, _ in service.changed() }
    }

    private func synced<Value>(_ binding: Binding<Value>, key: String) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { value in
            binding.wrappedValue = value
            service.savePreference(key)
            if key == "push.enabled", enabled {
                Task { await service.requestPermission() }
            }
        })
    }
}
