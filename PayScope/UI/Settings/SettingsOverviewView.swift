import SwiftUI

/// Entry page of the settings: tiles for the two core values, then grouped
/// rows that show what is currently set.
struct SettingsOverviewView: View {
    @EnvironmentObject private var cloudKitService: CloudKitService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var appleCalendarSync = AppleCalendarSyncService.shared
    @Binding var settings: Settings
    @AppStorage("push.enabled") private var pushEnabled = false
    @AppStorage("push.reminders") private var reminders = false

    var body: some View {
        let palette = CalendarPalette(settings: settings, colorScheme: colorScheme, contrast: contrast)

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 10) {
                    payTile
                    workweekTile(palette)
                }
                .fixedSize(horizontal: false, vertical: true)

                SettingsCard {
                    row("Schichtvorlagen", value: shortcutCount, icon: "square.3.layers.3d", color: .blue, route: .shiftShortcuts, isFirst: true)
                    row("Berechnungsregeln", value: settings.effectiveCalculateBreaks ? "" : "ohne Pausen", icon: "slider.horizontal.3", color: .gray, route: .rules)
                }

                SettingsCard("Kalender") {
                    CalendarLayoutPicker(palette: palette)
                        .padding(.vertical, 6)
                    row("Monatswert und Trinkgeld", value: "", icon: "eurosign", color: .green, route: .monthValue)
                    row("Feiertage", value: holidayRegion, icon: "flag.fill", color: .orange, route: .holidays)
                    row("Apple Kalender", value: appleCalendarSync.isEnabled ? "Ein" : "Aus", icon: "calendar", color: .red, route: .appleCalendar)
                }

                SettingsCard("App") {
                    AccentPicker(settings: $settings)
                    row("Schichtfarben", value: "", icon: "paintpalette.fill", color: .purple, route: .categoryColors)
                    row("Mitteilungen und Live", value: isAutomationActive ? "Ein" : "Aus", icon: "bell.fill", color: .red, route: .notifications)
                    row("Export und Import", value: "", icon: "square.and.arrow.up", color: .teal, route: .export)
                    row("Info und Daten", value: AppInfoSnapshot.current.version, icon: "info", color: .gray, route: .infoAndData)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color.payScopePage)
    }

    // MARK: Tiles

    private var payTile: some View {
        tile("Vergütung", value: payValue, detail: settings.payMode == .hourly ? "pro Stunde" : "pro Monat", route: .pay)
    }

    private func workweekTile(_ palette: CalendarPalette) -> some View {
        let days = settings.scheduledWorkdaysCount

        return tile("Arbeitszeit", value: weeklyTarget, detail: days == 1 ? "1 Tag pro Woche" : "\(days) Tage pro Woche", route: .workweek) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Capsule()
                        .fill(index < days ? AnyShapeStyle(palette.accent.fill) : AnyShapeStyle(.quaternary))
                        .frame(height: 7)
                }
            }
            .padding(.top, 10)
            .accessibilityHidden(true)
        }
    }

    private func tile(
        _ title: String,
        value: String,
        detail: String,
        route: SettingsRoute,
        @ViewBuilder extra: () -> some View = { EmptyView() }
    ) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(title)
                        .payScopeText(15, .semibold, relativeTo: .subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    SettingsChevron()
                }
                extra()
                Spacer(minLength: 14)
                Text(value)
                    .payScopeText(28, .bold, relativeTo: .title)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text(detail)
                    .payScopeText(15, relativeTo: .subheadline)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
            .foregroundStyle(Color.primary)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 136, maxHeight: .infinity, alignment: .leading)
            .background(Color.payScopeCard, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.97))
    }

    private func row(
        _ title: String,
        value: String,
        icon: String,
        color: Color,
        route: SettingsRoute,
        isFirst: Bool = false
    ) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                Text(title)
                    .payScopeText(17)
                    .foregroundStyle(Color.primary)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value)
                    .payScopeText(17)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                SettingsChevron()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if !isFirst {
                    Divider().padding(.leading, 58)
                }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
    }

    // MARK: Values

    private var payValue: String {
        guard let cents = settings.payMode == .hourly ? settings.hourlyRateCents : settings.monthlySalaryCents else {
            return "Festlegen"
        }
        return PayScopeFormatters.currencyString(cents: cents)
    }

    private var weeklyTarget: String {
        guard let seconds = settings.weeklyTargetSeconds else { return "Festlegen" }
        return CalendarText.compactHours(seconds) + " h"
    }

    private var shortcutCount: String {
        let count = [settings.shiftShortcut1, settings.shiftShortcut2, settings.shiftShortcut3]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .count
        return count == 0 ? "" : "\(count)"
    }

    private var holidayRegion: String {
        let codes = [settings.holidayCountryCode ?? "DE", settings.holidaySubdivisionCode ?? ""]
        let region = codes.filter { !$0.isEmpty }.joined(separator: "-")
        return region.isEmpty ? "DE" : region
    }

    private var isAutomationActive: Bool {
        (pushEnabled && reminders) || settings.effectiveShowLiveActivity
    }
}

private struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

/// Marks the pressed row like a system list does.
private struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.payScopeField : Color.clear)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .payScopeText(15, .semibold, relativeTo: .subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .background(Color.payScopeCard)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }
}

/// Three small previews with a check mark below the chosen layout.
private struct CalendarLayoutPicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CalendarLayout.storageKey) private var layout = CalendarLayout.month
    let palette: CalendarPalette

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CalendarLayout.allCases) { item in
                Button {
                    withAnimation(PayScopeMotion.standard(reduceMotion: reduceMotion)) {
                        layout = item
                    }
                } label: {
                    VStack(spacing: 8) {
                        preview(item)
                            .frame(width: 62, height: 78)
                            .background(Color.payScopeCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                            )
                        Text(item.label)
                            .payScopeText(15, layout == item ? .semibold : .regular, relativeTo: .subheadline)
                        Image(systemName: layout == item ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundStyle(layout == item ? AnyShapeStyle(palette.accent.fill) : AnyShapeStyle(.tertiary))
                            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PayScopePressButtonStyle())
                .accessibilityLabel("Kalenderlayout \(item.label)")
                .accessibilityAddTraits(layout == item ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: layout)
    }

    private func preview(_ item: CalendarLayout) -> some View {
        let strong = palette.accent.fill
        let soft = palette.accent.fill.opacity(0.42)
        let neutral = Color.primary.opacity(0.14)

        return Canvas { context, _ in
            func bar(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: Color) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 3), with: .color(color))
            }
            switch item {
            case .month:
                // Day numbers with small capsules, one selected day, its card below.
                for index in 0..<15 {
                    let x = 7 + Double(index % 5) * 10
                    let y = 8 + Double(index / 5) * 15
                    let size = index == 7 ? 7.0 : 4.0
                    let dot = CGRect(x: x + 4 - size / 2, y: y + 2 - size / 2, width: size, height: size)
                    context.fill(Path(ellipseIn: dot), with: .color(index == 7 ? strong : neutral))
                    if [1, 2, 5, 7, 8, 11, 14].contains(index) {
                        bar(x, y + 7, 8, 4, soft)
                    }
                }
                bar(7, 54, 48, 16, soft)
                bar(11, 60, 22, 4, strong)
            case .agenda:
                for row in 0..<4 {
                    let y = 9 + Double(row) * 16
                    bar(7, y, 7, 12, neutral)
                    bar(18, y, 37, 12, row == 2 ? strong : soft)
                }
            case .classic:
                for index in 0..<20 {
                    bar(7 + Double(index % 4) * 12.6, 9 + Double(index / 4) * 12.4, 10, 10, index % 3 == 0 ? neutral : soft)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct AccentPicker: View {
    @EnvironmentObject private var cloudKitService: CloudKitService
    @Binding var settings: Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Akzentfarbe")
                    .payScopeText(17)
                Spacer()
                Text(settings.themeAccent.label)
                    .payScopeText(17)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 13)

            HStack(spacing: 0) {
                ForEach(ThemeAccent.allCases) { accent in
                    let isSelected = settings.themeAccent == accent
                    Button {
                        guard !isSelected else { return }
                        settings.themeAccent = accent
                        Task { try? await cloudKitService.saveSettings(settings) }
                    } label: {
                        Circle()
                            .fill(accent.color)
                            .frame(width: 24, height: 24)
                            .overlay {
                                Circle()
                                    .stroke(accent.color, lineWidth: 2)
                                    .padding(isSelected ? -4 : 0)
                                    .opacity(isSelected ? 1 : 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.88))
                    .accessibilityLabel(accent.label)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, -6)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .sensoryFeedback(.selection, trigger: settings.themeAccent)
    }
}
