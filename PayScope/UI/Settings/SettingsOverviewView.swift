import SwiftUI

/// Entry page of the settings: tiles for the two core values, then grouped
/// rows that show what is currently set.
struct SettingsOverviewView: View {
    @EnvironmentObject private var cloudKitService: CloudKitService
    @Environment(\.self) private var environmentValues
    @ObservedObject private var appleCalendarSync = AppleCalendarSyncService.shared
    @Binding var settings: Settings
    @AppStorage("push.enabled") private var pushEnabled = false
    @AppStorage("push.reminders") private var reminders = false

    var body: some View {
        let palette = CalendarPalette(settings: settings, environment: environmentValues)

        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroupTitle("Arbeit")
                HStack(spacing: 10) {
                    payTile(palette)
                    workweekTile(palette)
                }
                .fixedSize(horizontal: false, vertical: true)
                SettingsCard(palette: palette) {
                    row("Schichtvorlagen", value: shortcutCount, icon: "square.3.layers.3d", route: .shiftShortcuts, isFirst: true)
                    row("Berechnungsregeln", value: settings.effectiveCalculateBreaks ? "Pausen aktiv" : "ohne Pausen", icon: "slider.horizontal.3", route: .rules)
                }
                .padding(.top, 2)

                SettingsGroupTitle("Kalender")
                SettingsCard(palette: palette) {
                    CalendarLayoutPicker(palette: palette)
                        .padding(6)
                    row("Monatswert und Trinkgeld", value: monthValueLabel, icon: "eurosign.circle", route: .monthValue)
                    row("Feiertage", value: holidayRegion, icon: "flag", route: .holidays)
                    row("Apple Kalender", value: appleCalendarSync.isEnabled ? "Aktiv" : "Aus", icon: "calendar.badge.plus", route: .appleCalendar)
                }

                SettingsGroupTitle("App")
                SettingsCard(palette: palette) {
                    AccentPicker(settings: $settings)
                    row("Schichtfarben", value: "", icon: "paintpalette", route: .categoryColors)
                    row("Mitteilungen und Live", value: isAutomationActive ? "Ein" : "Aus", icon: "bell", route: .notifications)
                    row("Export und Import", value: "", icon: "square.and.arrow.up", route: .export)
                    row("Info und Daten", value: AppInfoSnapshot.current.version, icon: "info.circle", route: .infoAndData)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .animation(PayScopeMotion.standard, value: settings.themeAccent)
    }

    // MARK: Tiles

    private func payTile(_ palette: CalendarPalette) -> some View {
        NavigationLink(value: SettingsRoute.pay) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Vergütung")
                    .payScopeFont(size: 14, weight: .bold, relativeTo: .subheadline)
                Spacer(minLength: 14)
                Text(payValue)
                    .payScopeFont(size: 27, weight: .heavy, relativeTo: .title)
                    .minimumScaleFactor(0.6)
                Text(settings.payMode == .hourly ? "pro Stunde" : "pro Monat")
                    .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
            }
            .settingsTile()
            .foregroundStyle(palette.accent.onFill)
            .background(palette.accent.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.97))
    }

    private func workweekTile(_ palette: CalendarPalette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        return NavigationLink(value: SettingsRoute.workweek) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Arbeitszeit")
                    .payScopeFont(size: 14, weight: .bold, relativeTo: .subheadline)
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { index in
                        Capsule()
                            .fill(index < settings.scheduledWorkdaysCount ? AnyShapeStyle(palette.accent.fill) : AnyShapeStyle(.quaternary))
                            .frame(height: 7)
                    }
                }
                .padding(.top, 10)
                .accessibilityHidden(true)
                Spacer(minLength: 14)
                Text(weeklyTarget)
                    .payScopeFont(size: 27, weight: .heavy, relativeTo: .title)
                    .minimumScaleFactor(0.6)
                Text(settings.scheduledWorkdaysCount == 1 ? "1 Tag pro Woche" : "\(settings.scheduledWorkdaysCount) Tage pro Woche")
                    .payScopeFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(.secondary)
            }
            .settingsTile()
            .foregroundStyle(.primary)
            .background(palette.card, in: shape)
            .overlay(shape.strokeBorder(palette.stroke, lineWidth: 1))
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 0.97))
    }

    private func row(
        _ title: String,
        value: String,
        icon: String,
        route: SettingsRoute,
        isFirst: Bool = false
    ) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(settings.themeAccent.color)
                    .frame(width: 26)
                    .padding(.trailing, 4)
                Text(title)
                    .payScopeFont(size: 16, weight: .bold, relativeTo: .body)
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value)
                    .payScopeFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if !isFirst {
                    Divider().padding(.leading, 54)
                }
            }
        }
        .buttonStyle(PayScopePressButtonStyle(pressedScale: 1, pressedOpacity: 0.55))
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

    private var monthValueLabel: String {
        settings.effectiveCalendarSummaryDisplayMode.label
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

struct SettingsGroupTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .payScopeFont(size: 15, weight: .heavy, relativeTo: .subheadline)
            .padding(.horizontal, 4)
            .padding(.top, 14)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SettingsCard<Content: View>: View {
    let palette: CalendarPalette
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(spacing: 0) { content }
            .background(palette.card, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(palette.stroke, lineWidth: 1).allowsHitTesting(false))
    }
}

private extension View {
    func settingsTile() -> some View {
        lineLimit(1)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, minHeight: 126, maxHeight: .infinity, alignment: .leading)
    }
}

/// Three small previews; the highlight slides to the chosen layout.
private struct CalendarLayoutPicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CalendarLayout.storageKey) private var layout = CalendarLayout.month
    @Namespace private var namespace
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
                            .background(palette.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                            )
                        Text(item.label)
                            .payScopeFont(size: 14, weight: layout == item ? .heavy : .semibold, relativeTo: .subheadline)
                            .foregroundStyle(layout == item ? palette.accent.text : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .background {
                        if layout == item {
                            RoundedRectangle(cornerRadius: 19, style: .continuous)
                                .fill(palette.accent.tint)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        }
                    }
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
                for row in 0..<5 {
                    let y = 8 + Double(row) * 13
                    bar(7, y, 32, 8, neutral)
                    bar(42, y, 13, 8, strong)
                }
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
                    .payScopeFont(size: 16, weight: .bold, relativeTo: .body)
                Spacer()
                Text(settings.themeAccent.label)
                    .payScopeFont(size: 14, weight: .semibold, relativeTo: .subheadline)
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
