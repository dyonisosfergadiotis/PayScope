import SwiftUI
import MapKit
import SwiftData

struct OnboardingContainerView: View {
    @Bindable var settings: Settings
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var cloud: CloudKitService
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var amount = ""
    @State private var hours = ""
    @State private var days: Set<Int> = [0, 1, 2, 3, 4]
    @State private var painting: Bool?
    @State private var visited: Set<Int> = []
    @State private var country = "DE"
    @State private var region = ""
    @State private var camera: MapCameraPosition = .automatic
    @State private var push = true
    @State private var calendar = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var editing: Bool
    private let titles = ["Deine Vergütung", "Deine Arbeitswoche", "Deine Feiertage", "Zur richtigen Zeit", "Dein Kalender"]
    private let weekdays = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]
    private var regions: [(String, String)] {
        switch country {
        case "AT": return [("1","Burgenland"),("2","Kärnten"),("3","Niederösterreich"),("4","Oberösterreich"),("5","Salzburg"),("6","Steiermark"),("7","Tirol"),("8","Vorarlberg"),("9","Wien")]
        default: return [("BW","Baden-Württemberg"),("BY","Bayern"),("BE","Berlin"),("BB","Brandenburg"),("HB","Bremen"),("HH","Hamburg"),("HE","Hessen"),("MV","Mecklenburg-Vorpommern"),("NI","Niedersachsen"),("NW","Nordrhein-Westfalen"),("RP","Rheinland-Pfalz"),("SL","Saarland"),("SN","Sachsen"),("ST","Sachsen-Anhalt"),("SH","Schleswig-Holstein"),("TH","Thüringen")]
        }
    }
    private var cents: Int? {
        guard let value = Decimal(string: amount.replacingOccurrences(of: ",", with: ".")), value > 0, value < 10000000 else { return nil }
        return NSDecimalNumber(decimal: value * 100).intValue
    }
    private var valid: Bool { step == 0 ? cents != nil : step == 1 ? !days.isEmpty && (hours.isEmpty || (0.01...168).contains(Double(hours.replacingOccurrences(of: ",", with: ".")) ?? -1)) : true }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("\(step + 1) von 5").font(.subheadline).foregroundStyle(.secondary)
                    Text(titles[step]).font(.largeTitle.bold())
                    content
                }.padding(24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Button { editing = false; step -= 1 } label: { Label("Zurück", systemImage: "chevron.left") }
                        .disabled(step == 0 || busy)
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button { advance() } label: {
                        if busy { ProgressView() } else { Label(step == 4 ? "Los geht’s" : "Weiter", systemImage: "chevron.right") }
                    }.disabled(!valid || busy).buttonStyle(.borderedProminent)
                }
            }
            .interactiveDismissDisabled()
            .alert("Das hat nicht geklappt", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .onAppear {
                amount = (settings.payMode == .hourly ? settings.hourlyRateCents : settings.monthlySalaryCents).map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".", with: ",") } ?? ""
                country = settings.holidayCountryCode == "AT" ? "AT" : "DE"
                region = settings.holidaySubdivisionCode ?? ""
                focusCountry()
            }
        }
    }
    @ViewBuilder private var content: some View {
        switch step {
        case 0:
            Text("Dein Bruttobetrag bildet die Grundlage für deine Verdienstübersicht.").foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0,00", text: $amount).keyboardType(.decimalPad).focused($editing)
                    .payScopeFont(size: 56, weight: .semibold, relativeTo: .largeTitle).minimumScaleFactor(0.5)
                    .accessibilityLabel("Bruttobetrag in Euro")
                Text("€").font(.title).foregroundStyle(.secondary)
            }.padding(.vertical, 24)
            Picker("Vergütung", selection: $settings.payMode) {
                Text("Stundenlohn").tag(PayMode.hourly)
                Text("Monatsgehalt").tag(PayMode.monthly)
            }.pickerStyle(.segmented).padding(6).glassEffect(.regular, in: .capsule)
        case 1:
            Text("Tippe auf einen Tag oder streiche über mehrere. Die erste Berührung bestimmt, ob die Tage aktiviert oder deaktiviert werden.").foregroundStyle(.secondary)
            GeometryReader { proxy in
                HStack(spacing: 4) {
                    ForEach(0..<7) { day in
                        Button { toggle(day) } label: {
                            VStack(spacing: 12) {
                                Text(weekdays[day]).font(.caption)
                                Image(systemName: days.contains(day) ? "checkmark" : "minus")
                            }.frame(maxWidth: .infinity).frame(height: 78)
                                .background(days.contains(day) ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                                .foregroundStyle(days.contains(day) ? Color.white : Color.primary)
                        }.buttonStyle(.plain).accessibilityLabel("\(weekdays[day]), \(days.contains(day) ? "Arbeitstag" : "frei")")
                    }
                }.gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard value.location.x >= 0, value.location.x < proxy.size.width else { return }
                    let day = min(6, Int(value.location.x / (proxy.size.width / 7)))
                    if painting == nil { painting = !days.contains(day) }
                    guard visited.insert(day).inserted else { return }
                    if painting == true { days.insert(day) } else { days.remove(day) }
                }.onEnded { _ in painting = nil; visited = [] })
            }.frame(height: 78)
            Text("\(days.count) Arbeitstage pro Woche").font(.headline)
            TextField("Sollstunden pro Woche (optional)", text: $hours).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
        case 2:
            Map(position: $camera, interactionModes: []).frame(height: 220).clipShape(.rect(cornerRadius: 20)).accessibilityLabel("Karte des gewählten Landes")
            Picker("Land", selection: $country) { Text("Deutschland").tag("DE"); Text("Österreich").tag("AT") }.onChange(of: country) { _, _ in region = ""; focusCountry() }
            Picker("Bundesland", selection: $region) {
                Text("Nur landesweite Feiertage").tag("")
                ForEach(regions, id: \.0) { Text($0.1).tag($0.0) }
            }
            Toggle("Feiertage automatisch eintragen", isOn: Binding(get: { settings.autoSetHolidayCategory ?? false }, set: { settings.autoSetHolidayCategory = $0 }))
            Text("Feiertage werden als Feiertagseinträge geführt. Das Bundesland bestimmt die regionalen Feiertage.").font(.footnote).foregroundStyle(.secondary)
        case 3:
            Image(systemName: "bell.badge").font(.system(size: 64)).foregroundStyle(.tint).frame(maxWidth: .infinity).padding()
            Toggle("Automatisch informiert bleiben", isOn: $push)
            Text("Erhalte 15 Minuten vor deiner Schicht eine Erinnerung. Deine Live Activity startet automatisch per Push bei Schichtbeginn.").foregroundStyle(.secondary)
            Text("iOS fragt dich im nächsten Schritt nach der Erlaubnis für Mitteilungen. Live Activities müssen ebenfalls in iOS erlaubt sein.").font(.footnote).foregroundStyle(.secondary)
        default:
            VStack(alignment: .leading, spacing: 10) {
                Text("BEISPIEL · APPLE KALENDER").font(.caption).foregroundStyle(.secondary)
                Label("Arbeit", systemImage: "calendar").font(.headline)
                Text("09:00–17:00").font(.title2)
                Text("Deine Schicht im PayScope-Kalender").foregroundStyle(.secondary)
            }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.background, in: .rect(cornerRadius: 16))
            Toggle("Schichten in Apple Kalender exportieren", isOn: $calendar)
            Text("PayScope legt einen eigenen Kalender an und hält deine Schichten aktuell. Du kannst den Export später in den Einstellungen ändern.").foregroundStyle(.secondary)
        }
    }
    private func toggle(_ day: Int) { if days.contains(day) { days.remove(day) } else { days.insert(day) } }
    private func focusCountry() {
        let center = country == "AT" ? CLLocationCoordinate2D(latitude: 47.6, longitude: 14.1) : CLLocationCoordinate2D(latitude: 51.1, longitude: 10.4)
        camera = .region(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: country == "AT" ? 4 : 8, longitudeDelta: 10)))
    }
    private func advance() {
        editing = false
        if step == 0 { if settings.payMode == .hourly { settings.hourlyRateCents = cents } else { settings.monthlySalaryCents = cents } }
        if step == 1 {
            settings.scheduledWorkdaysCount = days.count
            settings.paidHolidayWeekdayMask = days.reduce(0) { $0 | (1 << (($1 + 1) % 7)) }
            settings.weeklyTargetSeconds = Double(hours.replacingOccurrences(of: ",", with: ".")).map { Int($0 * 3600) }
        }
        if step == 2 { settings.holidayCountryCode = country; settings.holidaySubdivisionCode = region.isEmpty ? nil : region }
        guard step >= 3 else { step += 1; return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            if step == 3 {
                let service = PayScopePushService.shared
                for (key, value) in [("push.enabled", push as Any), ("push.reminders", push as Any), ("push.live", (push ? "shift" : "off") as Any), ("push.minutes", 15 as Any)] {
                    UserDefaults.standard.set(value, forKey: key); service.savePreference(key)
                }
                cloud.selectPreference(push, for: \.showLiveActivity, settings: settings)
                if push { await service.requestPermission() }
                service.changed(); step += 1
            } else {
                do {
                    if calendar { try await AppleCalendarSyncService.shared.enableAndSync(entries: LocalDayEntryStore.shared.loadAll(), settings: settings) }
                    settings.hasCompletedOnboarding = true; settings.updatedAt = .now
                    try context.save()
                    UserDefaults.standard.set(true, forKey: "payscope.onboarding.completed.sticky")
                    Task { try? await cloud.saveSettings(settings) }
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}
